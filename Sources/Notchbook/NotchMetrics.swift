import AppKit

/// Geometry for the collapsed (notch-hugging) and expanded (notebook) states,
/// derived from the screen's real notch when present.
struct NotchMetrics {
    let screen: NSScreen
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    /// True on a screen with a physical notch; false when the island is running
    /// on a notchless display — an external monitor, or this MacBook in
    /// clamshell. There the island renders as a small free-floating pill in the
    /// menu bar instead of a shape hugging a notch silhouette.
    let hasNotch: Bool

    /// Height of the menu bar on this screen (0 if auto-hidden / none).
    var menuBarHeight: CGFloat {
        max(0, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// True on a lower-DPI (non-retina) panel, which renders points larger.
    var isLowDPI: Bool { screen.backingScaleFactor < 2 }

    /// Top offset of the standby pill in pill mode: vertically centered within
    /// THIS screen's menu bar, so it sits neatly among the status icons
    /// whatever the panel's DPI. Taller media / toast states grow downward from
    /// here. No menu bar (hidden/secondary): a small fixed drop.
    var pillDrop: CGFloat {
        guard menuBarHeight > 0 else { return 2 }
        let centered = (menuBarHeight - notchHeight) / 2
        return max(1, screen.backingScaleFactor >= 2 ? centered - 2 : centered)
    }

    /// Height of the compact now-playing pill (pill mode): album art + waves.
    static let pillMediaHeight: CGFloat = 28

    /// Visual wings either side of the notch — now ZERO: the collapsed island is
    /// exactly the physical notch footprint, extras grow rightward only. Kept as
    /// a named constant (not deleted) so existing call sites stay valid.
    static let wing: CGFloat = 0
    /// The hover/expand trigger zone: the physical notch bounds, exactly.
    var hoverZoneSize: CGSize { CGSize(width: notchWidth, height: notchHeight) }
    static let topFlare: CGFloat = 6
    /// Gap between the physical notch and the floating expanded island.
    static let islandGap: CGFloat = 6
    /// Height of the floating nav-bar island.
    static let navIslandHeight: CGFloat = 34
    /// Resting gap between the nav bar and the content panel. Kept tight so the
    /// nav reads as hugging the panel, but still wide enough that the goo neck
    /// fully pinches off here — the nav reads as a separated capsule when shown,
    /// only fusing mid-transition.
    static let navContentGap: CGFloat = 9

    static let expandedContentSize = CGSize(width: 460, height: 158)
    /// Larger island used while the mirror is zoomed.
    static let zoomedContentSize = CGSize(width: 620, height: 470)
    /// The terminal tab needs real estate — roughly 90×20 cells at 11pt mono.
    /// This is the final island size (chips + terminal), not a "content" size,
    /// so it is used verbatim rather than run through `expandedSize`.
    static let terminalIslandSize = CGSize(width: 620, height: 320)
    /// The Agents tab is a session dashboard — tall enough for ~5 rows before
    /// the list scrolls. Final island size, used verbatim like the terminal's.
    static let agentsIslandSize = CGSize(width: 470, height: 300)
    /// The Servers tab (Local Starter list) — same footprint as the Agents tab.
    static let calendarMostRows = 4
    static let serversIslandSize = CGSize(width: 470, height: 300)
    /// Transparent margin around the expanded shape so its shadow isn't clipped.
    static let shadowPad: CGFloat = 40
    /// Extra ear width either side of the notch while media is active, so the
    /// island can show album art and a now-playing indicator like the iPhone's
    /// Dynamic Island.
    static let mediaEar: CGFloat = 12
    /// Extra ear width on the RIGHT for the collapsed agent-status pill
    /// (state glyph + count capsule). Like the media ear, it grows the island
    /// rightward only; the left side stays at notch width. Sits OUTBOARD of the
    /// media ear when both are present.
    static let agentEar: CGFloat = 56
    /// More room in that pill when it also counts browsers with no window.
    static let browserCountWidth: CGFloat = 44
    /// Slot reserved on the RIGHT for the floating toast capsule (icon + one line
    /// of text). Its own little island beside the notch — the black bar does NOT
    /// widen for it.
    static let toastEar: CGFloat = 202

    init(screen: NSScreen) {
        self.screen = screen
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            hasNotch = true
            notchWidth = screen.frame.width - left.width - right.width
            notchHeight = screen.safeAreaInsets.top
        } else {
            // No physical notch (external display, clamshell, Mac mini): a tiny
            // standby pill stands in — these are its collapsed dimensions and
            // the hover/expand trigger zone. Faking a 190×32 notch here drew a
            // black rectangle on a screen that has none. Lower-DPI panels (a
            // non-retina 1080p display) render points larger, so the pill gets
            // slimmer dimensions there to avoid looking chunky.
            hasNotch = false
            if screen.backingScaleFactor >= 2 {
                notchWidth = 60
                notchHeight = 20
            } else {
                notchWidth = 52
                notchHeight = 15
            }
        }
    }

    /// Width of the media ear on the RIGHT side only: album art + equalizer.
    /// The left side stays at notch width so the island never covers the
    /// frontmost app's menu items (they grow from the left).
    var mediaEarWidth: CGFloat {
        (notchHeight - 10) + 6 + 30 + 8
    }

    func collapsedSize(withMedia: Bool, toast: Bool = false,
                       withAgent: Bool = false, browsersToo: Bool = false) -> CGSize {
        let agentEar = Self.agentEar + (browsersToo ? Self.browserCountWidth : 0)
        if !hasNotch {
            // Pill mode: a tiny standby pill. Playing music grows it into a
            // compact centered now-playing pill (album art + live waveform);
            // a toast (song change, volume, battery) grows it into a taller
            // centered bubble with two lines of text. The agent pill widens
            // the standby pill rightward, same as the notch bar's agent ear.
            if toast { return CGSize(width: 280, height: 46) }
            let agentExtra: CGFloat = withAgent ? agentEar : 0
            if withMedia { return CGSize(width: 96 + agentExtra, height: Self.pillMediaHeight) }
            return CGSize(width: notchWidth + agentExtra, height: notchHeight)
        }
        // Toast and the agent pill are mutually exclusive (the pill is hidden
        // while a toast is up); both float outboard of the media ear.
        let outboard: CGFloat = toast ? Self.toastEar : (withAgent ? agentEar : 0)
        let extra: CGFloat = (withMedia ? mediaEarWidth : 0) + outboard
        // EXACTLY the physical notch width, plus right-side content only — no
        // wings. The bar's left edge sits flush at the notch's left edge; all
        // extras (ear, toast, pill slot) grow rightward from the notch.
        return CGSize(width: notchWidth + extra, height: notchHeight)
    }

    /// "Twice as big" mirror: double the zoomed width, clamped so the island
    /// (with notch and shadow margins) always fits on the screen.
    var mirrorLargeContentSize: CGSize {
        let f = screen.frame
        return CGSize(width: min(Self.zoomedContentSize.width * 2,
                                 f.width - Self.shadowPad * 2 - 40),
                      height: min(Self.zoomedContentSize.height * 2,
                                  f.height - notchHeight - Self.shadowPad - 80))
    }

    func expandedSize(zoomed: Bool = false, large: Bool = false) -> CGSize {
        let content = large ? mirrorLargeContentSize
                    : zoomed ? Self.zoomedContentSize
                    : Self.expandedContentSize
        // The panel floats BELOW the notch as its own island, so its height
        // is just the content plus a small top pad (no notch strip).
        // The nav bar lives in its own island above, so the content panel
        // sheds the old in-panel tab bar (24pt) + spacing (10pt).
        return CGSize(width: max(content.width, collapsedSize(withMedia: true).width),
                      height: content.height - 30)
    }

    /// The tray hugs its content like a proper drop shelf: one row of files
    /// keeps the panel short; more rows grow it up to the standard height,
    /// after which the grid scrolls.
    /// `cell` is the grid tile edge (the tray tile-size setting: 62 normal,
    /// 54 compact). Columns and row height derive from it so the island height
    /// never drifts from the actual grid. At 62 this reproduces the original
    /// 6-column / 74pt-row layout exactly.
    func trayExpandedSize(itemCount: Int, cell: CGFloat = 62) -> CGSize {
        let gap: CGFloat = 8
        let contentWidth: CGFloat = 428  // usable grid width
        let columns = max(1, Int((contentWidth + gap) / (cell + gap)))
        let rows = max(1, (itemCount + columns - 1) / columns)
        let rowHeight = cell + 12  // tile + label
        let grid = CGFloat(rows) * rowHeight + CGFloat(rows - 1) * gap
        let content = min(Self.expandedContentSize.height, 56 + grid + 28)
        var size = expandedSize()
        size.height = content - 30
        return size
    }

    /// The calendar tab grows taller in month mode to fit a comfortable month
    /// grid beside the selected day's events. The list grows with its events up
    /// to `calendarMostRows`, and scrolls after that; it is never lower than the
    /// standard size. `events` is 0 where the list is not shown (no access).
    func calendarExpandedSize(monthMode: Bool, events: Int) -> CGSize {
        var size = expandedSize()
        if monthMode { size.height = 210; return size }
        let rows = CGFloat(min(events, Self.calendarMostRows))
        // 12 above, the 22 pt switch, 6, rows of 38 with 4 between, 14 below.
        size.height = max(size.height, 12 + 22 + 6 + rows * 38 + max(0, rows - 1) * 4 + 14)
        return size
    }

    /// The ONE window frame: fixed and centered, sized for the expanded
    /// island plus shadow margins. The window never moves or resizes — the
    /// island animates inside it, so transitions can never visually snap.
    /// Clicks in the window's fully transparent areas pass through to the
    /// windows beneath (standard behavior for borderless clear windows).
    var windowFrame: NSRect {
        let biggest = expandedSize(zoomed: true, large: true)
        let size = CGSize(width: biggest.width + Self.shadowPad * 2,
                          height: biggest.height + Self.shadowPad + 90)
        let f = screen.frame
        return NSRect(x: f.midX - size.width / 2,
                      y: f.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Leading padding of the island inside the fixed window. Collapsed, the
    /// island's left edge sits flush beside the notch (media ear grows right
    /// only); expanded, the panel is centered.
    func islandLeadingPad(expanded: Bool, collapsed: CGSize = .zero,
                          zoomed: Bool = false, large: Bool = false) -> CGFloat {
        if expanded {
            return (windowFrame.width - expandedSize(zoomed: zoomed, large: large).width) / 2
        }
        // Pill mode centers every collapsed state (standby, now-playing, toast)
        // on screen by its own width.
        if !hasNotch {
            return (windowFrame.width - collapsed.width) / 2
        }
        // Notch mode anchors flush beside the notch (media ear grows right).
        return windowFrame.width / 2 - notchWidth / 2
    }

    /// Leading pad that centers an expanded island of an explicit width — used
    /// by tabs whose island isn't sized by `expandedSize` (tray, terminal,
    /// calendar month mode). Keeps hover hit-testing aligned with the rendered
    /// island whatever its width.
    func expandedLeadingPad(width: CGFloat) -> CGFloat {
        (windowFrame.width - width) / 2
    }

    /// Which screen hosts the island. Prefer a notch (lid open); otherwise pin
    /// it to the PRIMARY display — the one carrying the menu bar (origin at
    /// 0,0) — so in clamshell or on a multi-monitor desk it always lives on the
    /// main monitor and never drifts to a secondary display when focus moves.
    /// Returns nil when no screen is available — `NSScreen.screens` is
    /// momentarily empty during display reconfiguration, and indexing `[0]`
    /// there would trap.
    static func notchScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
            ?? NSScreen.screens.first { $0.frame.origin == .zero }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
