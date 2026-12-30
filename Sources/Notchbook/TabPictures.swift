import AppKit
import EventKit
import SwiftUI

/// Some tabs drawn at the size the island gives them, with made-up data. Nothing
/// is asked of Music, the calendar, the camera or the servers list.
enum TabPictures {
    private(set) static var on = false

    static func write(to folder: String) {
        on = true
        guard let screen = NotchMetrics.notchScreen() else { return print("no screen") }
        let metrics = NotchMetrics(screen: screen), out = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "notchbook.pictures")!)
        let state = NotchState(), media = MediaWatcher(), stats = StatsModel(), servers = ServersModel()
        let calendar = CalendarModel(), mirror = MirrorController()
        let toggles = TogglesModel(), lyrics = LyricsModel(), output = AudioOutputModel(), spectrum = AudioSpectrum()
        state.isExpanded = true

        func shot<V: View>(_ name: String, _ size: CGSize, _ view: V) {
            var natural: CGFloat?
            func root(_ size: CGSize) -> some View {
                view.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 14)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .onPreferenceChange(TabHugHeightKey.self) { natural = $0 }
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.34)))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(10).background(Color(white: 0.1)).environment(\.colorScheme, .dark)
                    .environmentObject(settings).environmentObject(state).environmentObject(media).environmentObject(stats)
                    .environmentObject(servers).environmentObject(calendar).environmentObject(mirror).environmentObject(toggles)
                    .environmentObject(lyrics).environmentObject(output).environmentObject(spectrum)
            }
            func draw(_ size: CGSize, save: Bool) {
                let host = NSHostingView(rootView: root(size))
                host.frame = CGRect(x: 0, y: 0, width: size.width + 20, height: size.height + 20)
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                // Drawn more than once: what was measured counts from the next one.
                for _ in 0..<3 {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                guard save else { return }
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
            }
            draw(size, save: false)
            // A tab that says its own height gets it, as in the island.
            draw(natural.map { NotchView.hugSize(cap: size, natural: $0) } ?? size, save: true)
        }

        let usual = metrics.expandedSize()
        calendar.status = .denied
        shot("1-calendar-off", metrics.calendarExpandedSize(monthMode: false, events: 0), CalendarTab())
        shot("1-camera", usual, PermissionGate(icon: "web.camera", feature: "Camera", state: .notDetermined, pane: .camera, request: {}, retry: {}))
        shot("1-long", usual, PermissionGate(icon: "calendar", feature: "Calendar", state: .insufficient("Notchbook can add events but not read them."), pane: .calendars, retry: {}))
        toggles.desktopIconsHidden = false
        shot("6-controls", usual, TogglesTab())
        toggles.desktopIconsHidden = true
        shot("6-controls-on", usual, TogglesTab())
        shot("2-nothing-playing", usual, MediaTab())
        shot("2-mirror", usual, MirrorTab())
        shot("3-stats-loading", usual, StatsTab())
        shot("3-servers-loading", NotchMetrics.serversIslandSize, ServersTab())
        if #available(macOS 14.0, *) { calendar.status = .fullAccess } else { calendar.status = .authorized }
        state.calendarMonthMode = false
        let store = EKEventStore()
        let titles = ["Team check-in", "Budget review with the planning group", "Dentist", "Dinner", "Call the printer", "Pack"]
        for n in [1, 3, 6] {
            calendar.events = titles.prefix(n).enumerated().map { i, title in
                let e = EKEvent(eventStore: store)
                e.title = title; e.startDate = Date(timeIntervalSince1970: 1_798_300_800 + Double(i) * 7200); e.endDate = e.startDate.addingTimeInterval(1800)
                return e
            }
            shot("4-calendar-\(n)", metrics.calendarExpandedSize(monthMode: false, events: n), CalendarTab())
        }
        for (name, title) in [("long", "Sample Song With A Fairly Long Title That Goes On"), ("short", "Sample Song")] {
            media.nowPlaying = .init(title: title, artist: "Sample Artist", isPlaying: false, source: .music)
            shot("5-song-\(name)", usual, MediaTab())
        }
        servers.show([("sample-app", "node", 3000, true), ("marketing-site", "static", 8080, true), ("website", "python", 8300, false)].map {
            .init(.init(name: $0.0, path: "/", kind: $0.1, port: $0.2, cmd: "", custom: false, favorite: $0.2 != 8080, running: $0.3))
        })
        shot("5-ports", NotchMetrics.serversIslandSize, ServersTab())
        UserDefaults.standard.removePersistentDomain(forName: "notchbook.pictures")
    }
}
