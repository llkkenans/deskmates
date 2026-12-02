import AppKit
import DeskmatesCore

/// Owns the status item. AppKit rather than `MenuBarExtra` so the icon can be a
/// full-colour (non-template) pixel image.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let eventLog: EventLog
    private let sessions: SessionStore
    private let showEventLog: () -> Void
    private let showSettings: () -> Void
    private let studio: StudioController
    private let menu = NSMenu()
    private let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// Session rows live between the header and this separator.
    private let sessionsEnd = NSMenuItem.separator()
    private var currentMood: Mood??
    private let todayItem = NSMenuItem(title: String(localized: "Today"), action: nil, keyEquivalent: "")
    private let licenseItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let today: () -> [Deskmates.Agent: DayStats]
    private let licenseLine: () -> String?
    private let showLicense: () -> Void
    private let showRecap: () -> Void
    private let updater: Updater
    private lazy var updatesItem = updater.menuItem()

    init(eventLog: EventLog, sessions: SessionStore, studio: StudioController,
         today: @escaping () -> [Deskmates.Agent: DayStats],
         licenseLine: @escaping () -> String?,
         showEventLog: @escaping () -> Void, showSettings: @escaping () -> Void,
         showLicense: @escaping () -> Void, showRecap: @escaping () -> Void, updater: Updater) {
        self.updater = updater
        self.today = today
        self.showRecap = showRecap
        self.licenseLine = licenseLine
        self.showLicense = showLicense
        self.eventLog = eventLog
        self.sessions = sessions
        self.studio = studio
        self.showEventLog = showEventLog
        self.showSettings = showSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        statusItem.button?.imagePosition = .imageOnly
        buildMenu()
        statusItem.menu = menu
        refresh()
    }

    /// Called on every session change. Cheap: a handful of menu items, and the icon is only
    /// redrawn when the aggregate mood changes. Also works while the menu is open.
    func refresh() {
        updateIcon()
        rebuildSessionRows()
    }

    private func updateIcon() {
        let mood = sessions.state.mood
        guard currentMood != .some(mood), let button = statusItem.button else { return }
        currentMood = .some(mood)
        button.image = PixelIcon.face(mood: mood)
        let text = mood.map { "Deskmates: \(Self.describe($0))" } ?? "Deskmates: no sessions"
        button.toolTip = text
        button.setAccessibilityLabel(text)
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false

        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(sessionsEnd)

        todayItem.submenu = NSMenu()
        menu.addItem(todayItem)
        let recapItem = NSMenuItem(title: String(localized: "Today's Recap Card…"), action: #selector(openRecap), keyEquivalent: "r")
        recapItem.target = self
        menu.addItem(recapItem)
        menu.addItem(.separator())

        for item in studio.menuItems() { menu.addItem(item) }
        menu.addItem(.separator())

        let logItem = NSMenuItem(title: String(localized: "Event Log…"), action: #selector(openEventLog), keyEquivalent: "l")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())

        licenseItem.target = self
        licenseItem.action = #selector(openLicense)
        menu.addItem(licenseItem)

        menu.addItem(updatesItem)

        let settingsItem = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quit = NSMenuItem(title: String(localized: "Quit Deskmates"),
                              action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func rebuildSessionRows() {
        let headerIndex = menu.index(of: header)
        let endIndex = menu.index(of: sessionsEnd)
        for index in stride(from: endIndex - 1, to: headerIndex, by: -1) { menu.removeItem(at: index) }

        let list = sessions.state.sessions
        header.title = headerTitle(count: list.count)
        var insertAt = headerIndex + 1
        for session in list {
            menu.insertItem(row(for: session), at: insertAt)
            insertAt += 1
        }
    }

    private func headerTitle(count: Int) -> String {
        if eventLog.bridgeStatus != "Listening" { return String(localized: "Bridge: \(eventLog.bridgeStatus.loc)") }
        switch count {
        case 0: return String(localized: "No agent sessions")
        case 1: return String(localized: "1 session")
        default: return String(localized: "\(count) sessions")
        }
    }

    private func row(for session: Session) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let agent = session.agent == .claude ? "Claude Code" : "Codex"

        let title = NSMutableAttributedString(
            string: session.projectName,
            attributes: [.font: NSFont.menuFont(ofSize: 0)])
        title.append(NSAttributedString(
            string: "  \(agent)",
            attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor]))
        var status = session.state.label.loc
        if case .working = session.state, let detail = session.currentToolDetail ?? session.currentTool {
            status += " · " + Self.oneLine(detail, limit: 48)
        } else if case .waiting(let request) = session.state, request.actionable,
                  let tool = request.toolName {
            let detail = RequestText.detail(request) ?? tool
            status += " · " + Self.oneLine(detail, limit: 48)
        }
        title.append(NSAttributedString(
            string: "\n" + status,
            attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor]))
        item.attributedTitle = title
        item.image = PixelIcon.face(mood: session.state.mood, withBadge: false)
        item.submenu = details(for: session)
        return item
    }

    private func details(for session: Session) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        func info(_ text: String) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            sub.addItem(item)
        }
        if let cwd = session.cwd {
            info((cwd as NSString).abbreviatingWithTildeInPath)
        }
        if let terminal = session.terminal.displayName { info(String(localized: "Terminal: \(terminal)")) }
        info(String(localized: "Started \(session.startedAt.formatted(date: .omitted, time: .shortened))"))
        if !session.pendingRequests.isEmpty {
            let n = session.pendingRequests.count
            info(n == 1 ? String(localized: "1 approval pending") : String(localized: "\(n) approvals pending"))
        }
        if let message = session.lastAssistantMessage, !message.isEmpty {
            sub.addItem(.separator())
            info(Self.oneLine(message, limit: 80))
        }
        return sub
    }

    // Header text also depends on the bridge status, which can change without a session event.
    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            header.title = headerTitle(count: sessions.state.sessions.count)
            studio.refreshMenuState()
            updatesItem.isEnabled = updater.canCheck
            updateToday()
            let line = licenseLine()
            licenseItem.isHidden = line == nil
            licenseItem.title = line ?? ""
        }
    }

    /// The status item's frame on screen (anchor for cards when the studio is hidden).
    var buttonFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// "Today: 1h 05m agent time · waited 3m for you", details per agent in the submenu.
    private func updateToday() {
        let stats = today()
        let total = stats.values.reduce(DayStats(), +)
        if total.isEmpty {
            todayItem.title = String(localized: "Today: nothing yet")
        } else {
            var title = String(localized: "Today: \(DurationText.short(total.agentSeconds)) agent time")
            if total.waitingForMeSeconds >= 1 { title += String(localized: " · waited \(DurationText.short(total.waitingForMeSeconds)) for you") }
            todayItem.title = title
        }
        let sub = todayItem.submenu ?? NSMenu()
        sub.removeAllItems()
        sub.autoenablesItems = false
        func line(_ text: String, indent: Int = 1) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.indentationLevel = indent
            sub.addItem(item)
        }
        let agents = Deskmates.Agent.allCases.filter { stats[$0].map { !$0.isEmpty } ?? false }
        if agents.isEmpty { line(String(localized: "No agent activity today"), indent: 0) }
        for agent in agents {
            guard let s = stats[agent] else { continue }
            if sub.numberOfItems > 0 { sub.addItem(.separator()) }
            line(agent.displayName, indent: 0)
            line(String(localized: "Working \(DurationText.short(s.workingSeconds)) · thinking \(DurationText.short(s.thinkingSeconds))"))
            line(String(localized: "Waited for you \(DurationText.short(s.waitingForMeSeconds)) · longest \(DurationText.short(s.longestWaitSeconds))"))
            line("Approvals: \(s.approvalsAllowed) allowed · \(s.approvalsDenied) denied")
            line("Sessions: \(s.sessions)")
        }
        sub.addItem(.separator())
        line("Stats stay on this Mac.", indent: 0)
    }

    @objc private func openLicense() { showLicense() }
    @objc private func openRecap() { showRecap() }
    @objc private func openEventLog() { showEventLog() }
    @objc private func openSettings() { showSettings() }

    static func describe(_ mood: Mood) -> String {
        switch mood {
        case .waiting: "waiting for you"
        case .error: "error"
        case .working: "working"
        case .thinking: "thinking"
        case .done: "done"
        case .idle: "idle"
        case .sleeping: "sleeping"
        }
    }

    static func oneLine(_ text: String, limit: Int) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
}

/// Short human text for a request (full display arrives with the approval card in M5).
enum RequestText {
    static func detail(_ request: ApprovalRequest) -> String? {
        guard let input = request.toolInput else { return nil }
        for key in ["command", "file_path", "path", "url", "pattern"] {
            if let value = input[key]?.stringValue, !value.isEmpty { return value }
        }
        return nil
    }
}
