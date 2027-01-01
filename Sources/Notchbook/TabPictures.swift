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
        let toggles = TogglesModel(), agents = AgentSessionsModel(), remote = RemoteAgentsModel(), browsers = BackgroundBrowsers()
        let lyrics = LyricsModel(), output = AudioOutputModel(), spectrum = AudioSpectrum()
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
                    .environmentObject(agents).environmentObject(remote).environmentObject(browsers)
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

        // The closed island: the notch with the pill beside it, four times its size.
        func closed(_ name: String, _ pill: AgentSessionsModel.CollapsedPill, _ n: Int) {
            let agentsToo = { if case .browsers = pill { return false } else { return true } }()
            let room = metrics.collapsedSize(withMedia: false, withAgent: true, browsersToo: agentsToo && n > 0).width - metrics.notchWidth
            let view = HStack(spacing: 0) {
                NotchShape(topRadius: NotchMetrics.topFlare, bottomRadius: 10).fill(.black).frame(width: metrics.notchWidth, height: metrics.notchHeight)
                NotchView.AgentPillLabel(pill: pill, browsers: n, surfaceStyle: .solid).fixedSize()
                    .background(GeometryReader { g in Color.clear.onAppear { print(name, "pill", g.size.width, "room", room) } })
                    .padding(.leading, 10)
                Spacer(minLength: 0)
            }
            .frame(width: 330, height: metrics.notchHeight).padding(.bottom, 12)
            .background(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.3)], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view.scaleEffect(4, anchor: .topLeading)
                .frame(width: 1320, height: (metrics.notchHeight + 12) * 4, alignment: .topLeading))
            host.frame = CGRect(x: 0, y: 0, width: 1320, height: (metrics.notchHeight + 12) * 4)
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            for _ in 0..<12 { host.cacheDisplay(in: host.bounds, to: rep); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        closed("7-closed-agents", .working(2), 0)
        closed("7-closed-both", .working(2), 1)
        closed("7-closed-browsers", .browsers(1), 1)
        closed("7-closed-most", .waiting(12), 12)

        let usual = metrics.expandedSize()
        let start = Date()
        func made(_ id: String, _ project: String, _ state: AgentState, _ ago: Double) -> AgentSession {
            .init(id: id, project: project, gitBranch: "main", modelDisplay: "Opus", state: state, stateSince: start.addingTimeInterval(-ago), lastActivity: start,
                  contextTokens: 80_000, contextWindow: 200_000, outputTokens: 4_000, messageCount: 20, cwd: "/", tty: nil, host: .none, pid: nil, name: nil,
                  autoResumeAt: nil, hasLimitBanner: false, autoResumeArmed: false, autoResumeOptedIn: false, pendingTool: nil, resumeVerdict: nil)
        }
        browsers.show([.init(id: 1, project: "study-hub", since: start.addingTimeInterval(-190), leftOver: false),
                       .init(id: 2, project: "recipe-site", since: start.addingTimeInterval(-9800), leftOver: true)])
        agents.show([made("a", "study-hub", .working, 45), made("b", "recipe-site", .working, 130)])
        shot("8-agents-browsers", NotchMetrics.agentsIslandSize, AgentsTab())
        agents.show([])
        shot("8-only-browsers", NotchMetrics.agentsIslandSize, AgentsTab())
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
