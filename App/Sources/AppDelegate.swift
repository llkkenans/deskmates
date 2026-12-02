import AppKit
import DeskmatesCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "app")
    private let eventLog = EventLog()
    private let sessions = SessionStore()
    private var bridge: BridgeServer?
    private var menuBar: MenuBarController?
    private var studio: StudioController?
    private var island: IslandController?
    private var approvalCard: ApprovalCardController?
    private var characterCard: CharacterCardController?
    private var hotKeys: HotKeys?
    private let notifier = RequestNotifier()
    private let focuser = AppActivationFocuser()
    private lazy var eventLogWindow = EventLogWindowController(log: eventLog)
    private lazy var hooks = HookManager()
    private let stats = StatsStore()
    private let license = LicenseController()
    private let sounds = SoundPlayer()
    private let settingsNavigation = SettingsNavigation()
    private var settingsWindow: SettingsWindowController?
    private var recapWindow: RecapWindowController?
    private let updater = Updater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.applyDockPolicy()
        startBridge()
        // Keep the stable helper copy in sync with this build (only if hooks were installed).
        HelperInstaller.refreshIfInstalled()
        let studio = StudioController(sessions: sessions, library: SpriteLibrary())
        self.studio = studio
        let focuser = focuser
        let island = IslandController(
            sessions: sessions, studio: studio,
            answer: { [weak self] id, decision in self?.approvalCard?.answer(requestID: id, decision) },
            jump: { session in if !focuser.focus(session) { NSSound.beep() } },
            showDetails: { [weak self] in self?.approvalCard?.showDetails() })
        self.island = island
        settingsWindow = SettingsWindowController(context: SettingsContext(
            hooks: hooks, studio: studio, island: island, license: license, sounds: sounds, updater: updater,
            navigation: settingsNavigation,
            applyDock: { [weak self] in
                AppPreferences.applyDockPolicy()
                // Switching policy can drop the window behind others; bring Settings back.
                DispatchQueue.main.async { self?.settingsWindow?.show() }
            },
            applyIsland: { [weak self] in self?.applyEntitlement() }))
        let license = license
        let recap = RecapWindowController(studio: studio, today: { [weak self] in self?.stats.today() ?? [:] },
                                          watermark: { !license.features.recapWithoutWatermark })
        recapWindow = recap
        menuBar = MenuBarController(
            eventLog: eventLog,
            sessions: sessions,
            studio: studio,
            today: { [weak self] in self?.stats.today() ?? [:] },
            licenseLine: {
                switch license.entitlement {
                case .pro: nil
                case .trial: "\(license.entitlement.summary) – Buy…"
                case .free: "Free Mode – Upgrade to Pro…"
                }
            },
            showEventLog: { [weak self] in self?.eventLogWindow.show() },
            showSettings: { [weak self] in self?.settingsWindow?.show() },
            showLicense: { [weak self] in self?.settingsWindow?.show(tab: .license) },
            showRecap: { [weak recap] in recap?.show() },
            updater: updater
        )
        setUpApprovals(studio: studio)
        sessions.onTransition = { [weak self] old, new, now in
            self?.stats.observe(old: old, new: new, now: now)
            self?.sounds.handle(old: old, new: new)
        }
        sessions.onDecision = { [weak self] agent, decision in self?.stats.record(agent: agent, decision: decision) }
        license.onChange = { [weak self] in self?.applyEntitlement() }
        applyEntitlement()
        license.start()
        sessions.onChange = { [weak self] in
            guard let self else { return }
            self.menuBar?.refresh()
            self.studio?.sessionsChanged()
            self.approvalCard?.update()
            self.characterCard?.update()
            self.island?.update()
            self.notifier.update(pending: self.pendingWithSessions,
                                 studioVisible: self.studio?.isVisible == true || self.island?.isShowing == true)
        }
        log.info("Deskmates launched")
        #if DEBUG
        exportRecapIfAsked()
        #endif
    }

    func showSettings() { settingsWindow?.show() }

    #if DEBUG
    /// Debug builds only: `--export-recap <path.png>` writes today's card and quits.
    /// Add `--demo` for made-up numbers (screenshots for the website).
    private func exportRecapIfAsked() {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--export-recap"), index + 1 < args.count else { return }
        let url = URL(fileURLWithPath: args[index + 1])
        // A short pause lets test sessions arrive first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            let sample: [Deskmates.Agent: DayStats]? = args.contains("--demo") ? Self.demoStats : nil
            if let data = self?.recapWindow?.refresh(stats: sample) { try? data.write(to: url) }
            NSApp.terminate(nil)
        }
    }
    
    private static var demoStats: [Deskmates.Agent: DayStats] {
        var claude = DayStats()
        claude.workingSeconds = 4 * 3600 + 12 * 60
        claude.thinkingSeconds = 38 * 60
        claude.waitingForMeSeconds = 21 * 60
        claude.longestWaitSeconds = 6 * 60
        claude.approvalsAllowed = 27
        claude.approvalsDenied = 2
        claude.sessions = 6
        var codex = DayStats()
        codex.workingSeconds = 1 * 3600 + 47 * 60
        codex.thinkingSeconds = 22 * 60
        codex.waitingForMeSeconds = 9 * 60
        codex.longestWaitSeconds = 4 * 60
        codex.approvalsAllowed = 11
        codex.sessions = 3
        return [.claude: claude, .codex: codex]
    }
    #endif

    private func setUpApprovals(studio: StudioController) {
        let focuser = focuser
        let card = ApprovalCardController(
            sessions: sessions,
            anchor: { [weak self] in self?.cardAnchor },
            jump: { session in if !focuser.focus(session) { NSSound.beep() } })
        approvalCard = card
        characterCard = CharacterCardController(sessions: sessions, focuser: focuser,
                                                review: { [weak card] in card?.reposition() })
        studio.onActorClick = { [weak self] id, rect in self?.characterCard?.show(id, anchor: rect) }
        studio.onFrameChange = { [weak self] in
            self?.approvalCard?.reposition()
            self?.characterCard?.close()
        }
        notifier.onOpen = { [weak self] in self?.approvalCard?.reposition() }
        let license = license
        characterCard?.canReview = { license.features.approvals }
    }

    /// Trial / Free / Pro gating. Free: one session in the studio, default characters,
    /// approvals stay in the terminal, no hotkeys.
    private func applyEntitlement() {
        let features = license.features
        log.info("entitlement: \(self.license.entitlement.summary, privacy: .public)")
        studio?.sessionLimit = features.multipleSessions ? nil : 1
        studio?.allowCharacterSelection = features.characterSelection
        approvalCard?.enabled = features.approvals
        island?.approvalsInApp = features.approvals
        approvalCard?.suppressed = island?.handlesApprovals == true
        notifier.approvalsInApp = features.approvals
        if features.hotkeys {
            if hotKeys == nil, let card = approvalCard, let studio {
                hotKeys = HotKeys([
                    .allowOldest: { [weak card] in card?.answerOldest(.allow) },
                    .denyOldest: { [weak card] in card?.answerOldest(.deny) },
                    .toggleStudio: { [weak studio] in studio?.toggle() },
                ])
            }
        } else {
            hotKeys?.invalidate()
            hotKeys = nil
        }
    }

    /// Cards sit above the studio when it is visible, else under the menu bar icon.
    private var cardAnchor: CardAnchor? {
        if let frame = studio?.visibleFrame { return CardAnchor(rect: frame, preferAbove: true) }
        if let frame = menuBar?.buttonFrame { return CardAnchor(rect: frame, preferAbove: false) }
        return nil
    }

    private var pendingWithSessions: [(Session, ApprovalRequest)] {
        sessions.state.pendingRequests.compactMap { id, request in sessions.state[id].map { ($0, request) } }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stats.flush()
        // Pending helpers see the socket close and fall back to the terminal prompt.
        bridge?.stop()
    }

    private func startBridge() {
        let eventLog = eventLog
        let sessions = sessions
        let server = BridgeServer(handlers: .init(
            onRequest: { [weak self] request, connection in
                // Agent switched off in Settings: ignore it; a blocking request goes straight
                // back to the terminal prompt.
                if let agent = request.agentKind, !AppPreferences.isEnabled(agent) {
                    if request.blocking { self?.bridge?.reply(BridgeReply(id: request.id, decision: .none, message: nil), to: connection) }
                    return
                }
                eventLog.receive(request, connection: connection)
                sessions.receive(request, connection: connection)
            },
            onClose: { connection in
                eventLog.connectionClosed(connection)
                sessions.connectionClosed(connection)
            }
        ))
        do {
            try server.start()
            bridge = server
            eventLog.sendReply = { [weak server] reply, connection in server?.reply(reply, to: connection) }
            sessions.sendReply = { [weak server] reply, connection in server?.reply(reply, to: connection) }
            eventLog.answerThroughSessions = { [weak sessions] id, decision, message in
                sessions?.answer(requestID: id, decision: decision, message: message) ?? false
            }
            sessions.onRequestResolved = { [weak eventLog] id, decision in eventLog?.markResolved(requestID: id, decision: decision) }
            eventLog.bridgeStatus = "Listening"
        } catch {
            log.error("bridge failed to start: \(String(describing: error), privacy: .public)")
            eventLog.bridgeStatus = "Bridge offline: \(error)"
        }
    }
}
