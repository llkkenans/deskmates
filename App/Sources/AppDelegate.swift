import AppKit
import DeskmatesCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "app")
    private let eventLog = EventLog()
    private var bridge: BridgeServer?
    private var menuBar: MenuBarController?
    private lazy var eventLogWindow = EventLogWindowController(log: eventLog)

    func applicationDidFinishLaunching(_ notification: Notification) {
        startBridge()
        menuBar = MenuBarController(eventLog: eventLog) { [weak self] in
            self?.eventLogWindow.show()
        }
        log.info("Deskmates launched")
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Pending helpers see the socket close and fall back to the terminal prompt.
        bridge?.stop()
    }

    private func startBridge() {
        let eventLog = eventLog
        let server = BridgeServer(handlers: .init(
            onRequest: { request, connection in eventLog.receive(request, connection: connection) },
            onClose: { connection in eventLog.connectionClosed(connection) }
        ))
        do {
            try server.start()
            bridge = server
            eventLog.sendReply = { [weak server] reply, connection in server?.reply(reply, to: connection) }
            eventLog.bridgeStatus = "Listening"
        } catch {
            log.error("bridge failed to start: \(String(describing: error), privacy: .public)")
            eventLog.bridgeStatus = "Bridge offline: \(error)"
        }
    }
}
