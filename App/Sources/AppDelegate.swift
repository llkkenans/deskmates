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
        sessions.onChange = { [weak self] in
            self?.menuBar?.refresh()
            self?.studio?.sessionsChanged()
        }
        log.info("Deskmates launched")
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
            sessions.onRequestResolved = { [weak eventLog] id in eventLog?.markResolved(requestID: id) }
            eventLog.bridgeStatus = "Listening"
        } catch {
            log.error("bridge failed to start: \(String(describing: error), privacy: .public)")
            eventLog.bridgeStatus = "Bridge offline: \(error)"
        }
    }
}
