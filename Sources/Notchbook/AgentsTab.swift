import AppKit
import SwiftUI

// MARK: - Agents

/// Live view of running Claude Code sessions. Pure transcript tailing — the
/// model does the parsing; this tab just renders per-session rows in the
/// existing dark-glass idiom (see TabViews.swift: StatTile / progressBar).
struct AgentsTab: View {
    @EnvironmentObject var agents: AgentSessionsModel
    @EnvironmentObject var remote: RemoteAgentsModel
    @EnvironmentObject var browsers: BackgroundBrowsers
    @EnvironmentObject var state: NotchState
    @EnvironmentObject var settings: SettingsStore

    /// One shared clock so every row's "time-in-state" and context freshness
    /// advance together without a timer per row.
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// Measured natural heights (usage header, row stack) so the island can
    /// hug the content instead of renting the whole 300pt panel (the reported
    /// "big empty space"). Reported up via TabHugHeightKey.
    @State private var usageH: CGFloat = 0
    @State private var rowsH: CGFloat = 0

    private var nothingToList: Bool { agents.sessions.isEmpty && remote.sessions.isEmpty && browsers.list.isEmpty }
    private var hasUsage: Bool { !(agents.usage?.isEmpty ?? true) }
    /// nil = "not measured yet" — hugSize then holds the CAP rather than a tiny
    /// pre-measurement value. usageH/rowsH start at 0, so reporting the populated
    /// height before the GeometryReaders land published ~0, which hugSize floored
    /// to 120 and the spring-animated panel visibly dipped cap→120→real. Report
    /// nil until both readers that feed the height have reported.
    private var naturalHeight: CGFloat? {
        if nothingToList { return 150 }
        guard rowsH > 0, (!hasUsage || usageH > 0) else { return nil }
        return (hasUsage ? usageH + 8 : 0) + rowsH
    }

    var body: some View {
        VStack(spacing: 8) {
            // Account usage limits sit above everything — the 5-hour session
            // window and the weekly window (hidden until the statusline has
            // written them at least once).
            if let usage = agents.usage, !usage.isEmpty {
                UsageHeader(usage: usage, now: now)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { usageH = g.size.height }
                            .onChange(of: g.size.height) { usageH = $0 }
                    })
            }
            sessionList
        }
        .preference(key: TabHugHeightKey.self, value: naturalHeight)
        // The tab is faded to opacity 0, never unmounted, so this 1 Hz clock
        // kept re-laying-out an invisible list of rows — per-row date math and
        // token formatting once a second with the notch closed.
        .onReceive(timer) { if state.isExpanded && state.currentTab == .agents { now = $0 } }
        .onAppear { agents.acknowledgeCompletes() }
        // Verdict chips clear on the way OUT, not on the way in. The tab is faded
        // rather than unmounted, so `.onDisappear` never fires here — and clearing
        // on appear would wipe "Didn't resume" in the same frame that finally
        // showed it to you. Seen means looked at and then left.
        .onChange(of: state.isExpanded) { if !$0 { agents.acknowledgeResumeReports() } }
        .onChange(of: state.currentTab) { if $0 != .agents { agents.acknowledgeResumeReports() } }
    }

    @ViewBuilder
    private var sessionList: some View {
        if nothingToList {
            emptyState
        } else {
            // Always a ScrollView so any overflow scrolls; when the rows fit, it
            // simply doesn't scroll. maxHeight:.infinity bounds the scroll region.
            ScrollView(showsIndicators: true) {
                VStack(spacing: 6) {
                    rows
                    BackgroundBrowserRows(list: browsers.list, now: now, close: browsers.close)
                    // Inside the scroll content on purpose: `rowsH` already
                    // measures it, so the history costs no new height math and
                    // can never push the island past its cap.
                    ResumeHistory(reports: agents.resumeReports, now: now)
                }
                    // Natural row-stack height (inside the scroll content, so
                    // it's unclamped by the viewport) for the hug sizing.
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { rowsH = g.size.height }
                            .onChange(of: g.size.height) { rowsH = $0 }
                    })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private var rows: some View {
        ForEach(agents.sessions) { session in
            AgentRow(session: session, now: now)
        }
        // The other Mac's agents, after this Mac's own, each labeled with that Mac's name.
        ForEach(remote.sessions) { session in
            AgentRow(session: session, now: now)
        }
    }

    /// An empty list is only "nothing is running" when discovery actually
    /// worked. Otherwise say what broke, because the offered remedy (launch a
    /// terminal) cannot help — the new session would not appear either.
    private var emptyHeadline: String {
        switch agents.discovery {
        case .ok:                    return "No Claude Code sessions running"
        case .sessionsDirMissing:    return "Can't see Claude Code sessions"
        case .sessionsDirUnreadable: return "Can't read Claude Code sessions"
        }
    }

    private var emptyDetail: String? {
        switch agents.discovery {
        case .ok:                          return nil
        case .sessionsDirMissing:          return "~/.claude/sessions doesn't exist — needs Claude Code 2.x"
        case .sessionsDirUnreadable(let e): return e
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 26))
                .foregroundStyle(.white.opacity(0.25))
            Text(emptyHeadline)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
            if let detail = emptyDetail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.35))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Neutral launch buttons (not accent fills — green/amber/orange are
            // reserved for session state in this tab). Each names the host it
            // actually opens rather than following a hidden setting: with the
            // Configurations page gone there is no visible switch to explain why
            // one button went somewhere unexpected. Either host's `claude` comes
            // back as a row here.
            HStack(spacing: 8) {
                LaunchButton(icon: "plus", label: "Launch Terminal") { launchTerminalApp() }
                    .help("New window in Terminal.app — start a Claude session there")
                if DeckBridge.isInstalled {
                    LaunchButton(icon: "plus", label: "Launch Session") { DeckBridge.newSession() }
                        .help("New session in Terminal Deck — start a Claude session there")
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func launchTerminalApp() {
        if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: url,
                                               configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

// MARK: - Auto-resume history

/// The last few things auto-resume did, in order, with the reason spelled out.
///
/// The decision trail for this feature has always existed — as a log file in
/// Application Support that answers "why didn't it fire" perfectly and that
/// nobody has ever opened at the moment they wanted the answer. This is the same
/// facts where the question gets asked. Renders nothing at all until auto-resume
/// has actually done something, so a user who never hits a cap never sees it.
private struct ResumeHistory: View {
    let reports: [ResumeReport]
    let now: Date

    /// Hide is a cutoff, not a kill switch: ✕ stamps "hidden as of now", and
    /// only reports newer than the stamp render. So dismissing a stale receipt
    /// is permanent for THAT receipt, but the next thing auto-resume actually
    /// does brings the panel back on its own — no settings page needed to
    /// recover it. The history file on disk is untouched.
    @AppStorage("AgentsResumeHistoryHiddenAt") private var hiddenAt: Double = 0

    /// Deliberately short. This is a receipt for the last cap, not a log viewer —
    /// the full trail is still on disk for when that is what you want.
    private var recent: [ResumeReport] {
        Array(reports.filter { $0.at.timeIntervalSince1970 > hiddenAt }.prefix(4))
    }

    var body: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("AUTO-RESUME")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                        .kerning(0.5)
                    Spacer(minLength: 4)
                    Button {
                        hiddenAt = now.timeIntervalSince1970
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.35))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Hide — comes back when auto-resume next does something")
                }
                .padding(.top, 2)
                ForEach(recent) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.05)))
        }
    }

    private func row(_ r: ResumeReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: r.glyph)
                .font(.system(size: 8))
                .foregroundStyle(r.tint)
                .frame(width: 11)
            // Project + verdict + reason as ONE wrapping paragraph: the reason is
            // the whole point, so it must never be the part that gets truncated.
            (Text(r.project).font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
             + Text(" \(r.headline)").font(.system(size: 9, weight: .medium))
                .foregroundColor(r.tint)
             + Text(" — \(r.detail)").font(.system(size: 9))
                .foregroundColor(.white.opacity(0.45)))
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ago(r.at))
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.3))
                .monospacedDigit()
                .fixedSize()
        }
    }

    /// "4m" / "3h" / "2d" — a receipt needs to say how long ago, not when.
    private func ago(_ date: Date) -> String {
        let secs = max(0, Int(now.timeIntervalSince(date)))
        if secs < 60 { return "\(secs)s" }
        if secs < 3600 { return "\(secs / 60)m" }
        if secs < 86_400 { return "\(secs / 3600)h" }
        return "\(secs / 86_400)d"
    }
}

// MARK: - Usage header (account rate limits)

/// The 5-hour "session" window and the weekly window, side by side. Each is a
/// thin meter that ramps amber→red as the account approaches its limit, with a
/// reset countdown. Mirrors the statusline's own session/weekly readout.
private struct UsageHeader: View {
    let usage: AgentUsage
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            meter(title: "SESSION", pct: usage.sessionPct, resetsAt: usage.sessionResetsAt)
            meter(title: "WEEKLY", pct: usage.weeklyPct, resetsAt: usage.weeklyResetsAt)
        }
    }

    @ViewBuilder
    private func meter(title: String, pct: Int?, resetsAt: Date?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .kerning(0.5)
                Spacer(minLength: 2)
                if let reset = resetsCountdown(resetsAt) {
                    Text(reset)
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.35))
                        .monospacedDigit()
                }
                Text(pct.map { "\($0)%" } ?? "—")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint(pct))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14)).frame(height: 4)
                    Capsule().fill(tint(pct))
                        .frame(width: max(2, geo.size.width * CGFloat(pct ?? 0) / 100),
                               height: 4)
                }
                .frame(height: geo.size.height, alignment: .center)
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.06)))
    }

    /// Higher usage = closer to the ceiling = hotter. Matches the context-meter
    /// thresholds elsewhere (amber ≥70, red ≥90).
    private func tint(_ pct: Int?) -> Color {
        guard let pct else { return .white.opacity(0.5) }
        if pct >= 90 { return .red }
        if pct >= 70 { return .orange }
        return .white.opacity(0.85)
    }

    private func resetsCountdown(_ date: Date?) -> String? {
        guard let date else { return nil }
        let secs = Int(date.timeIntervalSince(now))
        guard secs > 0 else { return nil }
        let d = secs / 86_400, h = (secs % 86_400) / 3600, m = (secs % 3600) / 60
        if d > 0 { return "resets \(d)d \(h)h" }
        if h > 0 { return "resets \(h)h \(m)m" }
        return "resets \(m)m"
    }
}

// MARK: - Row

private struct AgentRow: View {
    @EnvironmentObject var agents: AgentSessionsModel
    @EnvironmentObject var state: NotchState
    let session: AgentSession
    let now: Date

    @State private var hovered = false
    /// Auto-resume chip: showing the "undo" grace after a cancel click, plus the
    /// pending work item that consumes the cancel when the grace lapses.
    @State private var resumeCancelling = false
    @State private var resumeCancelWork: DispatchWorkItem?

    /// Pulse only while the island is open. The tab stays mounted at opacity 0
    /// when it closes, and a repeatForever left running there cost ~18% of a core.
    private var pulsing: Bool { session.state == .working && state.isExpanded }

    var body: some View {
        HStack(spacing: 10) {
            // State glyph, tinted by the state. A working session gets a
            // gentle pulse so the row reads as live at a glance.
            Image(systemName: session.state.glyph)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(session.state.tint)
                .frame(width: 16)
                .opacity(pulsing ? pulse : 1)
                .animation(pulsing
                           ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                           : .default,
                           value: pulse)
                // Rows are reused by id across state changes, so .onAppear alone
                // misses idle→working; drive the pulse off the state directly.
                .onAppear { pulse = pulsing ? 0.35 : 1 }
                .onChange(of: pulsing) { pulse = $0 ? 0.35 : 1 }

            VStack(alignment: .leading, spacing: 3) {
                // Project + dim branch, then model badge trailing.
                HStack(spacing: 6) {
                    Text(session.project)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    // Session name ("core-00") — the primary discriminator when
                    // several sessions share one cwd (the user's parallel-terminal
                    // workflow). Dim + mono so it reads as an identifier, distinct
                    // from the branch beside it.
                    if let name = session.name, name != session.project {
                        Text(name)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if let branch = session.gitBranch {
                        Text(branch)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.35))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    modelBadge
                }

                // State label + time-in-state, or output tokens on hover.
                // Second line: on a waiting row, the FULL pending command (wraps,
                // wins over the hover→tokens flip so you can always read what
                // you're approving); otherwise state + time-in-state, or output
                // tokens on hover.
                if session.state == .waiting, let pending = session.pendingTool {
                    approvePreview(pending)
                } else {
                    HStack(spacing: 5) {
                        if hovered {
                            Text("↑ \(tokenString(session.outputTokens)) out")
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.5))
                                .monospacedDigit()
                        } else {
                            Text(session.state.label)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(session.state.tint.opacity(0.9))
                            Text("· \(timeInState)")
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.4))
                                .monospacedDigit()
                        }
                        terminalTag
                        Spacer(minLength: 4)
                        contextLabel
                    }
                }

                contextMeter
            }

            actions
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(hovered ? 0.09 : 0.06)))
        .opacity(session.state == .idle ? 0.55 : 1)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help(session.cwd)
        // Right-click anywhere on the row to enable/disable auto-resume — the
        // reliable, always-there path (no hover, no cap-state guessing) the dim
        // ⚡ bolt never gave.
        .contextMenu {
            autoResumeMenu
            if session.machine == nil { Divider() }
            // The only way to get rid of a session you are done with. A row
            // otherwise lives until its terminal closes, so a Claude left running
            // for days sat in the list — and in the count — forever.
            // Not on another Mac's rows: the local model can't dismiss them (they'd stay put).
            if session.machine == nil {
                Button("Remove from List") { agents.dismiss(sessionID: session.id) }
            }
        }
        // Leaving the island (row unmount: collapse / tab switch / re-sort) drops
        // any in-flight "Cancel?" confirm back to the armed pill. The pending work
        // is only an auto-revert now, but cancel it anyway so it can't fire against
        // a torn-down row; resetting resumeCancelling keeps the arm and re-renders
        // the countdown on return. (Cancelling is a deliberate two-tap; leaving is
        // not one of the taps, so it must never cancel.)
        .onDisappear {
            resumeCancelWork?.cancel()
            resumeCancelWork = nil
            resumeCancelling = false
        }
    }

    // Working-state pulse target (animates between 0.35 and 1).
    @State private var pulse: Double = 1

    /// The session's terminal identity — only `notch` for a session hosted in the
    /// island's own Terminal tab. The raw `ttys###` tags were dropped as noise;
    /// external and headless hosts now show nothing here.
    @ViewBuilder
    private var terminalTag: some View {
        if let tag = terminalTagText {
            HStack(spacing: 2) {
                Image(systemName: tag.symbol).font(.system(size: 8))
                Text(tag.text).font(.system(size: 9, design: .monospaced))
            }
            .foregroundStyle(.white.opacity(0.4))
            .padding(.leading, 4)
        }
    }

    /// Replaces the "Waiting · 12s" state line on a `.waiting` row with the pending
    /// tool call, showing the ENTIRE command: `Bash · <command>` — tool name in
    /// orange semibold, the full command (or path / host) in dim mono, wrapping
    /// across as many lines as it needs so you can read exactly what you're about
    /// to approve. The Agents list scrolls inside the fixed island panel, so a
    /// taller waiting row grows the scroll content, never the island's outer
    /// geometry. Built by Text concatenation so it wraps as one paragraph.
    @ViewBuilder
    private func approvePreview(_ pending: (name: String, detail: String)) -> some View {
        let head = Text(pending.name)
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(.orange)
        let detail = pending.detail.isEmpty
            ? Text("")
            : Text(" · ").font(.system(size: 9)).foregroundColor(.white.opacity(0.4))
              + Text(pending.detail).font(.system(size: 9, design: .monospaced))
                  .foregroundColor(.white.opacity(0.62))
        (head + detail)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Which terminal this session is actually living in.
    ///
    /// The old `ttys###` tags were dropped as visual noise and nothing replaced
    /// them, which left Terminal.app and Terminal Deck rows looking identical —
    /// with no Configurations page any more, there was no way at all to tell which
    /// app a row would open. These name the host instead of the tty: the useful
    /// half of the old tag without the noise.
    private var terminalTagText: (symbol: String, text: String)? {
        if let machine = session.machine {
            return (machine.localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer", machine)
        }
        switch session.host {
        case .terminalApp:      return ("terminal", "Terminal")
        case .other(let app):   return session.host.isDeck ? ("rectangle.split.2x1", "Deck")
                                                           : ("app.dashed", app)
        // Headless: no controlling tty, so no app to name and no controls either.
        case .none:             return nil
        }
    }

    /// Whether a green Approve makes sense: only hosts we can actually send a
    /// Return to — Terminal.app (Apple Events), the built-in notch tab (PTY), or
    /// Terminal Deck (its `approve` bridge verb).
    private var canApprove: Bool { AgentSessionsModel.canInject(into: session.host) }

    /// Whether Open can do anything: Terminal.app tab, the notch tab, or (as an
    /// activate-the-app fallback) another recognized host. Not for `.none`.
    private var canOpen: Bool {
        session.pid != nil && session.host != .none
    }

    /// Trailing actions, host-aware. A waiting session gets a prominent green
    /// Approve (only where a Return can land); any hosted session gets Open. For
    /// `.other` Open just activates the app; for `.none` no buttons render, so a
    /// headless session shows no dead controls.
    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 5) {
            verdictChip
            autoResumeChip
            if session.state == .waiting, canApprove {
                Button { approve() } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 22)
                        .background(Capsule().fill(.green))
                }
                .buttonStyle(.plain)
                .help(approveHelp)
            }
            if canOpen, hovered || session.needsAttention {
                Button { open() } label: {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 30, height: 22)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(openHelp)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: session.autoResumeAt)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: resumeCancelling)
    }

    /// Approve tooltip — names the exact pending call (full command, ≤2000 chars).
    /// The row already shows the whole command wrapped; this mirrors it on hover.
    private var approveHelp: String {
        if let p = session.pendingTool, !p.detail.isEmpty {
            return "Approve: \(p.name) \(p.detail)"
        }
        return "Approve — send Return to accept the prompt"
    }

    private var openHelp: String {
        if case .other(let app) = session.host { return "Open \(app)" }
        return "Jump to this session's terminal"
    }

    // MARK: Auto-resume right-click menu

    /// Enable/disable auto-resume for this session. Primary control now — a
    /// right-click is always available, unlike the hover ⚡ (which only appeared
    /// on a capped/banner hover and read as a dead glyph). Enabling force-arms via
    /// the same path as the bolt (`armManually`): it needs a known reset window
    /// (a live cap or the session's own limit banner), so it's offered only then;
    /// otherwise the item explains why. Disabling cancels the arm for this window.
    @ViewBuilder
    private var autoResumeMenu: some View {
        if !hostAutoTypeable {
            Text("Auto-resume needs a Terminal.app, notch, or Terminal Deck session")
        } else if session.autoResumeArmed || session.autoResumeOptedIn {
            Button(role: .destructive) { agents.setAutoResume(session.id, enabled: false) } label: {
                Label("Disable auto-resume", systemImage: "bolt.slash.fill")
            }
            if let at = session.autoResumeAt {
                Text("Resumes at \(Self.clock.string(from: at))")
            } else {
                Text("On — resumes when this session hits its limit")
            }
        } else {
            // Always enabled: opting in is remembered and arms the moment a limit
            // hits, so this is never a dead/greyed item.
            Button { agents.setAutoResume(session.id, enabled: true) } label: {
                Label("Enable auto-resume", systemImage: "bolt.fill")
            }
        }
    }

    // MARK: Auto-resume verdict

    /// What auto-resume DID to this row, carried until the user has looked.
    ///
    /// The feature acts while you are away, so the moment it acts is the moment
    /// you are least able to see a toast. This is the part that waits: a session
    /// that failed to resume says so on its own row, next time you open the
    /// notch, however many hours later — which is the difference between "only
    /// one of my two terminals came back" and knowing which one and why.
    @ViewBuilder
    private var verdictChip: some View {
        if let v = session.resumeVerdict {
            HStack(spacing: 3) {
                Image(systemName: v.glyph).font(.system(size: 8, weight: .bold))
                Text(v.headline).font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(v.tint)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Capsule().fill(v.tint.opacity(0.13)))
            .overlay(Capsule().stroke(v.tint.opacity(0.55), lineWidth: 1))
            .help("\(v.headline) — \(v.detail)")
            .transition(.scale.combined(with: .opacity))
        }
    }

    // MARK: Auto-resume chip

    /// Auto-resume can only ever fire on a host we can type into.
    private var hostAutoTypeable: Bool { AgentSessionsModel.canInject(into: session.host) }

    /// Trailing auto-resume affordance. On auto-typeable hosts: a dim ⚡ when not
    /// armed (display-only, revealed on hover like the other inactive controls);
    /// an amber countdown capsule when armed (always visible — a countdown must be
    /// seen). The amber pill is the ON state; the FIRST tap only asks ("Cancel?"),
    /// a second deliberate tap cancels — a single tap can never drop the arm.
    /// Hidden entirely on `.other`/`.none`.
    @ViewBuilder
    private var autoResumeChip: some View {
        if hostAutoTypeable {
            if let fireAt = session.autoResumeAt {
                Button { toggleResumeCancel() } label: {
                    if resumeCancelling { cancellingCapsule } else { armedCapsule(fireAt) }
                }
                .buttonStyle(.plain)
                .help(resumeCancelling
                      ? "Tap again to cancel auto-resume — or wait to keep it"
                      : "Auto-resume is on — resumes at \(Self.clock.string(from: fireAt)). Tap to cancel.")
                .transition(.scale.combined(with: .opacity))
            } else if hovered, agents.isCapped || session.hasLimitBanner {
                // A REAL button now (was a dead display-only glyph). Surfaced when
                // the account is at its ceiling OR this session is sitting on a
                // live limit banner — either way a tap arms it to continue when
                // the window resets. Manual arming bypasses the auto-arm shape/pct
                // gates, so it works even on a finished session the user wants to
                // keep going.
                Button { agents.setAutoResume(session.id, enabled: true) } label: {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Self.amber.opacity(0.8))
                        .frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
                .help("Enable auto-resume — continue this session when the limit window resets")
            }
        }
    }

    private func armedCapsule(_ fireAt: Date) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold))
            Text(resumeCountdown(fireAt))
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(Self.amber)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Capsule().fill(Self.amber.opacity(0.13)))
        .overlay(Capsule().stroke(Self.amber.opacity(0.55), lineWidth: 1))
    }

    /// The confirm state after the first tap: a clear red "Cancel?" so the tap
    /// reads as destructive (not "activate"). A second tap here commits; anything
    /// else (wait/leave/tap elsewhere) reverts to the armed pill.
    private var cancellingCapsule: some View {
        HStack(spacing: 3) {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            Text("Cancel?").font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(.red)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Capsule().fill(.red.opacity(0.14)))
        .overlay(Capsule().stroke(.red.opacity(0.55), lineWidth: 1))
    }

    /// The amber pill is the "auto-resume is ON" STATUS — a single tap must never
    /// disable it. The old design (tap → 5 s timer → cancel) was a trap: users tap
    /// the pill to *engage* the feature (the pill IS the engaged state), and the
    /// timer then dropped the arm on leave/forget — "I activated it, came back, it
    /// was gone." So now a tap only ARMS a confirm; the arm stays live. A second
    /// deliberate tap actually cancels. The pending work item is an auto-REVERT
    /// (back to armed), never an auto-cancel, so waiting, leaving, or a stray tap
    /// can only ever KEEP the arm — cancelling always takes two intentional taps.
    private func toggleResumeCancel() {
        resumeCancelWork?.cancel()
        resumeCancelWork = nil
        if resumeCancelling {
            // Second, deliberate tap → actually cancel (reaches the model now).
            resumeCancelling = false
            agents.cancelAutoResume(session.id)
        } else {
            // First tap → ask. Nothing is cancelled; auto-revert to armed shortly
            // so a stray tap doesn't leave the pill stuck in the confirm state.
            resumeCancelling = true
            let revert = DispatchWorkItem { resumeCancelling = false; resumeCancelWork = nil }
            resumeCancelWork = revert
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: revert)
        }
    }

    /// "resuming in 42m" under an hour, else "resuming at 5:00 PM". Ticks off the
    /// tab's shared `now`.
    private func resumeCountdown(_ fireAt: Date) -> String {
        let secs = Int(fireAt.timeIntervalSince(now))
        if secs <= 0 { return "resuming…" }
        if secs < 3600 { return "resuming in \(max(1, (secs + 59) / 60))m" }
        return "resuming at \(Self.clock.string(from: fireAt))"
    }

    private static let amber = Color(red: 0.98, green: 0.74, blue: 0.20)
    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()

    // MARK: Host-aware actions

    /// Jump to the session's terminal. Terminal.app raises the tab (toast if it's
    /// gone); the notch switches to its Terminal tab and selects the session;
    /// `.other` activates the hosting app as a best-effort fallback.
    private func open() {
        switch session.host {
        case .terminalApp:
            agents.focus(session) { outcomeToast($0) }
        case .other(let app):
            // Terminal Deck is an `.other` host by process ancestry, but unlike a
            // generic app we can land on the exact PANE rather than just bringing
            // the app forward — the deck resolves the session id itself.
            if session.host.isDeck {
                DeckBridge.open(sessionID: session.id)
            } else {
                activateApp(named: app)
            }
        case .none:
            break
        }
    }

    /// Answer the pending permission prompt in place — Return to the Terminal.app
    /// tab, or a carriage return straight to the built-in notch session's PTY.
    private func approve() {
        switch session.host {
        case .terminalApp:
            agents.approve(session) { outcomeToast($0) }
        case .other where session.host.isDeck:
            DeckBridge.approve(sessionID: session.id)
        case .other, .none:
            break
        }
    }

    /// Name the actual failure. A denied Automation grant used to arrive here
    /// as "Terminal tab not found", which sent the user hunting for a stale
    /// session instead of to System Settings.
    private func outcomeToast(_ outcome: AgentTerminalControl.Outcome) {
        switch outcome {
        case .ok:
            return
        case .notAuthorized:
            state.showToast(NotchToast(icon: "hand.raised",
                                       title: "Automation is blocked",
                                       subtitle: "Allow Terminal under Privacy & Security › Automation",
                                       color: .orange))
        case .appNotRunning:
            state.showToast(NotchToast(icon: "terminal", title: "Terminal isn't running",
                                       color: .gray))
        case .timedOut:
            state.showToast(NotchToast(icon: "clock", title: "Terminal didn't respond",
                                       color: .orange))
        case .noTTY, .notFound:
            state.showToast(NotchToast(icon: "terminal", title: "Terminal tab not found",
                                       color: .gray))
        }
    }

    /// Best-effort activate a recognized non-scriptable host app (iTerm2, Code…).
    private func activateApp(named app: String) {
        let match = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular &&
            ($0.localizedName == app || $0.executableURL?.lastPathComponent == app)
        }
        match?.activate(options: [.activateIgnoringOtherApps])
    }

    private var modelBadge: some View {
        Text(session.modelDisplay)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(.white.opacity(0.1)))
    }

    // MARK: Context meter

    /// Fraction of the context window in use, clamped 0…1. nil when the
    /// window is unknown (unknown model id) — then we show raw tokens instead.
    private var contextFraction: Double? {
        guard let window = session.contextWindow, window > 0 else { return nil }
        return min(1, Double(session.contextTokens) / Double(window))
    }

    @ViewBuilder
    private var contextLabel: some View {
        if let f = contextFraction {
            Text("\(Int((f * 100).rounded()))%")
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(meterColor.opacity(0.95))
        } else {
            Text("\(tokenString(session.contextTokens)) ctx")
                .font(.system(size: 9))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    /// A thin capsule fill, exactly the progress-bar idiom. When the window is
    /// unknown there is no meaningful fraction — omit the bar (the raw token
    /// count in `contextLabel` carries the info instead).
    @ViewBuilder
    private var contextMeter: some View {
        if let f = contextFraction {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(meterColor)
                        .frame(width: max(3, geo.size.width * f))
                }
            }
            .frame(height: 3)
        }
    }

    /// Amber at ≥70%, red at ≥90%, calm otherwise.
    private var meterColor: Color {
        guard let f = contextFraction else { return .white.opacity(0.6) }
        if f >= 0.9 { return .red }
        if f >= 0.7 { return .orange }
        return .green
    }

    // MARK: Time / tokens

    /// Compact "time in current state": seconds under a minute, then minutes,
    /// then hours. e.g. "12s", "2m", "1h".
    private var timeInState: String {
        let secs = max(0, Int(now.timeIntervalSince(session.stateSince)))
        if secs < 60 { return "\(secs)s" }
        if secs < 3600 { return "\(secs / 60)m" }
        return "\(secs / 3600)h"
    }

    /// 328_545 -> "329k", 1_240 -> "1.2k", 812 -> "812".
    private func tokenString(_ n: Int) -> String {
        if n < 1000 { return "\(n)" }
        if n < 100_000 {
            let k = Double(n) / 1000
            return String(format: "%.1fk", k)
        }
        return "\(Int((Double(n) / 1000).rounded()))k"
    }
}
