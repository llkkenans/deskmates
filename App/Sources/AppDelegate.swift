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
    private var approvalCard: ApprovalCardController?
    private var characterCard: CharacterCardController?
    private var hotKeys: HotKeys?
    private let notifier = RequestNotifier()
    private let focuser = AppActivationFocuser()
    private lazy var eventLogWindow = EventLogWindowController(log: eventLog)
    private lazy var hooks = HookManager()
    private lazy var settingsWindow = SettingsWindowController(hooks: hooks)

    func applicationDidFinishLaunching(_ notification: Notification) {
        startBridge()
        // Keep the stable helper copy in sync with this build (only if hooks were installed).
        HelperInstaller.refreshIfInstalled()
        let studio = StudioController(sessions: sessions, library: SpriteLibrary())
        self.studio = studio
        menuBar = MenuBarController(
            eventLog: eventLog,
            sessions: sessions,
            studio: studio,
            showEventLog: { [weak self] in self?.eventLogWindow.show() },
            showSettings: { [weak self] in self?.settingsWindow.show() }
        )
        setUpApprovals(studio: studio)
        sessions.onChange = { [weak self] in
            guard let self else { return }
            self.menuBar?.refresh()
            self.studio?.sessionsChanged()
            self.approvalCard?.update()
            self.characterCard?.update()
            self.notifier.update(pending: self.pendingWithSessions, studioVisible: self.studio?.isVisible == true)
        }
        log.info("Deskmates launched")
    }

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
        hotKeys = HotKeys([
            .allowOldest: { [weak card] in card?.answerOldest(.allow) },
            .denyOldest: { [weak card] in card?.answerOldest(.deny) },
            .toggleStudio: { [weak studio] in studio?.toggle() },
        ])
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
        // Pending helpers see the socket close and fall back to the terminal prompt.
        bridge?.stop()
    }

    private func startBridge() {
        let eventLog = eventLog
        let sessions = sessions
        let server = BridgeServer(handlers: .init(
            onRequest: { request, connection in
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
