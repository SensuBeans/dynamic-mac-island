import Darwin
import SwiftUI

/// A browser running on this Mac with no window: an agent looking at a page.
struct BackgroundBrowser: Identifiable, Equatable {
    let id: Int32          // pid
    let project: String    // the folder it was started in
    let since: Date
    /// What started it has ended, and it was left running.
    let leftOver: Bool
}

/// Which browsers run with no window. Nothing else on screen shows that they are there.
///
/// Reads the process list every 3 seconds, off the main thread, and publishes only when
/// the list changes, so a quiet Mac redraws nothing.
final class BackgroundBrowsers: ObservableObject {
    @Published private(set) var list: [BackgroundBrowser] = []
    /// How many the closed island counts. Off until the owner says yes to that part:
    /// `defaults write com.sensubeans.notchbook BackgroundBrowserCount -bool true`
    var closedCount: Int { UserDefaults.standard.bool(forKey: "BackgroundBrowserCount") ? list.count : 0 }

    private let queue = DispatchQueue(label: "com.sensubeans.notchbook.browsers", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// Asked once per process: a pid with its start time never changes what it is.
    private var known: [String: Bool] = [:]

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 3, leeway: .milliseconds(500))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let found = self.scan()
            DispatchQueue.main.async { if self.list != found { self.list = found } }
        }
        timer = t
        t.resume()
    }

    /// For pictures with made-up data.
    func show(_ made: [BackgroundBrowser]) { list = made }

    /// Close one. Asks it to quit, and ends it if it is still there 3 seconds later.
    /// Looks again first: the number could belong to another program by now.
    func close(_ b: BackgroundBrowser) {
        queue.async { [weak self] in
            guard let self else { return }
            func still() -> Bool { self.scan().contains { $0.id == b.id && $0.since == b.since } }
            if still() { kill(b.id, SIGTERM) }
            for _ in 0..<15 where still() { usleep(200_000) }
            if still() { kill(b.id, SIGKILL); usleep(200_000) }
            let left = self.scan()
            DispatchQueue.main.async { if self.list != left { self.list = left } }
        }
    }

    func scan() -> [BackgroundBrowser] {
        guard let all = Self.processes() else { return list }
        var seen: [String: Bool] = [:], found: [BackgroundBrowser] = []
        for p in all where Self.looksLikeBrowser(p.name) {
            let key = "\(p.pid)-\(p.started.timeIntervalSince1970)"
            let hidden = known[key] ?? Self.isHiddenBrowser(p.pid)
            seen[key] = hidden
            guard hidden else { continue }
            found.append(.init(id: p.pid, project: Self.folder(of: p.pid), since: p.started, leftOver: p.parent == 1))
        }
        known = seen
        return found.sorted { $0.since < $1.since }
    }

    // MARK: Reading processes

    private struct Process { let pid: Int32, parent: Int32, name: String, started: Date }

    private static func processes() -> [Process]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        // Room for processes that start between the two calls.
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return nil }
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride).map { k in
            var comm = k.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let t = k.kp_proc.p_starttime
            return Process(pid: k.kp_proc.p_pid, parent: k.kp_eproc.e_ppid, name: name,
                           started: Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6))
        }
    }

    /// The system keeps only the first 16 letters of a name.
    private static func looksLikeBrowser(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["google chrome", "chromium", "chrome-headless", "headless_shell", "microsoft edge", "brave browser", "firefox", "playwright"]
            .contains { n.hasPrefix($0) }
    }

    /// The main process of a browser told to run with no window. Its helpers carry `--type=`.
    private static func isHiddenBrowser(_ pid: Int32) -> Bool {
        guard let args = arguments(pid) else { return false }
        return !args.contains { $0.hasPrefix("--type=") }
            && args.contains { $0 == "--headless" || $0.hasPrefix("--headless=") || $0 == "-headless" }
    }

    private static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // The count, the program's path, padding, then that many arguments.
        var rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var out: [String] = []
        while out.count < count, !rest.isEmpty {
            let arg = rest.prefix { $0 != 0 }
            out.append(String(decoding: arg, as: UTF8.self))
            rest = rest.dropFirst(arg.count + 1)
        }
        return out
    }

    private static func folder(of pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "Unknown" }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if path == NSHomeDirectory() { return "Home folder" }
        let last = (path as NSString).lastPathComponent
        return last.isEmpty || last == "/" ? "Unknown" : last
    }
}

/// The browsers with no window, under the agents in the Agents tab.
struct BackgroundBrowserRows: View {
    let list: [BackgroundBrowser]
    let now: Date
    let close: (BackgroundBrowser) -> Void

    var body: some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("BACKGROUND BROWSERS")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .kerning(0.5)
                    .padding(.top, 2)
                ForEach(list) { b in
                    Row(browser: b, age: age(b), close: { close(b) })
                }
            }
        }
    }

    private struct Row: View {
        let browser: BackgroundBrowser
        let age: String
        let close: () -> Void
        /// A browser still in use takes a second press: closing it stops an agent's check.
        @State private var asking = false
        @State private var closing = false

        var body: some View {
            HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 16)
                        Text(browser.project)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(closing ? "Closing" : asking ? "An agent is using it" : browser.leftOver ? "Left running for \(age)" : "Open for \(age)")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.5))
                            .monospacedDigit()
                            .fixedSize()
                        Button {
                            if browser.leftOver || asking { closing = true; close() } else { asking = true }
                        } label: {
                            Group {
                                if asking { Text("Close anyway").font(.system(size: 10, weight: .medium)).padding(.horizontal, 7) }
                                else { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 18) }
                            }
                            .foregroundStyle(.white.opacity(0.78))
                            .frame(height: 18)
                            .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.1)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(closing)
                        .help("Close this browser")
                        .accessibilityLabel("Close this browser")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.06)))
                    // Not pressed again: back to the plain row.
                    .task(id: asking) {
                        guard asking else { return }
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        if !Task.isCancelled, !closing { asking = false }
                    }
        }
    }

    private func age(_ b: BackgroundBrowser) -> String {
        let s = max(0, Int(now.timeIntervalSince(b.since)))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}
