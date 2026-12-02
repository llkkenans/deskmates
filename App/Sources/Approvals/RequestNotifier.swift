import DeskmatesCore
import Foundation
import os
import UserNotifications

/// Optional macOS notification when a request arrives while the studio is hidden.
/// Permission is asked the first time it is needed. If the system refuses (for example for an
/// ad-hoc signed build), notifications are simply skipped: the menu bar icon still turns to
/// "waiting" and the card still appears under it.
@MainActor
final class RequestNotifier: NSObject, UNUserNotificationCenterDelegate {
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "notify")
    private var notified: Set<String> = []
    private var authorized: Bool?
    var onOpen: (() -> Void)?

    private var center: UNUserNotificationCenter? {
        // UNUserNotificationCenter traps without a bundle identifier.
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    override init() {
        super.init()
        center?.delegate = self
    }

    /// False in Free Mode: the notification then says to answer in the terminal.
    var approvalsInApp = true

    func update(pending: [(Session, ApprovalRequest)], studioVisible: Bool) {
        let ids = Set(pending.map(\.1.id))
        let gone = notified.subtracting(ids)
        if !gone.isEmpty {
            center?.removeDeliveredNotifications(withIdentifiers: Array(gone))
            notified.subtract(gone)
        }
        let enabled = UserDefaults.standard.object(forKey: PrefKey.notifications) as? Bool ?? true
        guard enabled, !studioVisible else { return }
        for (session, request) in pending where !notified.contains(request.id) {
            notified.insert(request.id)
            post(session: session, request: request)
        }
    }

    private func post(session: Session, request: ApprovalRequest) {
        guard let center, authorized != false else { return }
        if authorized == true { deliver(makeNote(session, request)); return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            let message = error?.localizedDescription
            Task { @MainActor in
                self.authorized = granted
                if let message { self.log.error("notification permission error: \(message, privacy: .public)") }
                if granted { self.deliver(self.makeNote(session, request)) } else { self.log.info("notifications not allowed; skipping") }
            }
        }
    }

    private func makeNote(_ session: Session, _ request: ApprovalRequest) -> UNNotificationRequest {
        let presentation = RequestPresentation(request)
        let content = UNMutableNotificationContent()
        content.title = "\(session.agent == .claude ? "Claude Code" : "Codex") · \(session.projectName)"
        content.subtitle = approvalsInApp ? String(localized: "\(presentation.toolName) needs your approval")
                                          : String(localized: "\(presentation.toolName) needs your approval in the terminal")
        content.body = presentation.subject ?? String(presentation.body.prefix(200))
        content.interruptionLevel = .timeSensitive
        return UNNotificationRequest(identifier: request.id, content: content, trigger: nil)
    }

    private func deliver(_ note: UNNotificationRequest) {
        center?.add(note) { [log] error in
            if let error { log.error("notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.onOpen?() }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
