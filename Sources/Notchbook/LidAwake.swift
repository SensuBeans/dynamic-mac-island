import AppKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Keeps the Mac running with the lid closed. Works only on the charger.
///
/// The system setting belongs to the kernel, not to this process: it would
/// outlive a crash. A small copy of this binary (`-LidGuard <pid>`) waits for
/// the app to go away, however it goes, and puts lid sleep back.
final class LidAwake {
    /// Called on the main thread when it had to turn itself off.
    var onStopped: ((String) -> Void)?

    private(set) var isOn = false
    private var guardProcess: Process?
    private var idleAssertion = IOPMAssertionID(0)
    private var timer: Timer?
    private var powerSource: CFRunLoopSource?
    private var lidPort: IONotificationPortRef?
    private var lidNotice: io_object_t = 0
    private var lidWasShut = false

    /// False on a Mac with no lid (a mini, an iMac).
    static let hasLid = lidState != nil

    /// True when shut, false when open, nil with no lid.
    private static var lidState: Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, kAppleClamshellStateKey as CFString, nil, 0)?
            .takeRetainedValue() as? Bool
    }

    static var onCharger: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return type as String == kIOPSACPowerValue
    }

    /// The kernel call takes no password. True when it was accepted.
    @discardableResult
    static func setLidSleepBlocked(_ blocked: Bool) -> Bool {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        var input: [UInt64] = [blocked ? 1 : 0]
        return IOConnectCallScalarMethod(port, UInt32(kPMSetClamshellSleepState), &input, 1, nil, nil) == kIOReturnSuccess
    }

    /// Nil when it is on, otherwise why it could not start.
    func start() -> String? {
        guard !isOn else { return nil }
        guard Self.onCharger else { return "Lid Closed needs the charger" }
        // The guard first: never block lid sleep with nothing to undo it.
        guard let exe = Bundle.main.executableURL else { return "Lid Closed could not start" }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["-LidGuard", "\(ProcessInfo.processInfo.processIdentifier)"]
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.isOn, self.guardProcess === p else { return }
                self.stop()
                self.onStopped?("Lid Closed stopped unexpectedly")
            }
        }
        do { try p.run() } catch { return "Lid Closed could not start" }
        guardProcess = p
        isOn = true
        // The lid is one reason to sleep, sitting idle is the other.
        let held = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                               IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                               "Dynamic Island: Lid Closed" as CFString, &idleAssertion)
        guard held == kIOReturnSuccess, Self.setLidSleepBlocked(true) else {
            stop()
            return "Lid Closed is unavailable on this macOS"
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSource = IOPSCreateLimitedPowerNotification({ context in
            guard let context else { return }
            Unmanaged<LidAwake>.fromOpaque(context).takeUnretainedValue().check()
        }, context)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        watchLid(context)
        // macOS's own power service writes the same setting, so say it again.
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        return nil
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        timer?.invalidate(); timer = nil
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        powerSource = nil
        if lidNotice != 0 { IOObjectRelease(lidNotice); lidNotice = 0 }
        if let lidPort { IONotificationPortDestroy(lidPort) }
        lidPort = nil
        lidWasShut = false
        if idleAssertion != 0 { IOPMAssertionRelease(idleAssertion); idleAssertion = 0 }
        // With the lid already shut, the Mac goes to sleep right here.
        Self.setLidSleepBlocked(false)
        guardProcess?.terminate()
        guardProcess = nil
    }

    private func check() {
        guard isOn else { return }
        if Self.onCharger, Self.setLidSleepBlocked(true) {
            matchScreenToLid()
            return
        }
        stop()
        onStopped?("Lid Closed turned off: the charger was unplugged")
    }

    /// macOS says so the moment the lid moves between open and shut.
    private func watchLid(_ context: UnsafeMutableRawPointer) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        lidPort = port
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, _, _ in
            guard let context else { return }
            Unmanaged<LidAwake>.fromOpaque(context).takeUnretainedValue().matchScreenToLid()
        }, context, &lidNotice)
    }

    /// Shut: the screen goes dark, and the Mac keeps working. Open: it comes back.
    private func matchScreenToLid() {
        guard isOn else { return }
        let shut = Self.lidState == true
        defer { lidWasShut = shut }
        if shut {
            // Only the Mac's own screen: with a monitor attached it is in use.
            // Asked again on the 15 s check, in case something woke the screen.
            var ids = [CGDirectDisplayID](repeating: 0, count: 8), n: UInt32 = 0
            CGGetOnlineDisplayList(8, &ids, &n)
            let screens = ids.prefix(Int(n))
            guard screens.allSatisfy({ CGDisplayIsBuiltin($0) != 0 }),
                  screens.contains(where: { CGDisplayIsAsleep($0) == 0 }) else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            try? p.run()
        } else if lidWasShut {
            var id = IOPMAssertionID(0)
            IOPMAssertionDeclareUserActivity("Dynamic Island: lid opened" as CFString, kIOPMUserActiveLocal, &id)
        }
    }

    /// The guard process: wait for the app to exit, then put lid sleep back.
    static func runGuard(watching pid: pid_t) {
        let queue = kqueue()
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: UInt32(NOTE_EXIT), data: 0, udata: nil)
        // An error here means the app is already gone.
        if queue >= 0, kevent(queue, &change, 1, nil, 0, nil) == 0 {
            var event = kevent()
            while kevent(queue, nil, 0, &event, 1, nil) < 0, errno == EINTR {}
        }
        setLidSleepBlocked(false)
    }
}
