import AppKit
import DeskmatesCore
import SwiftUI

struct CharacterCardView: View {
    let session: Session
    let jump: () -> Void
    let review: (() -> Void)?

    var body: some View {
        CardChrome {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.projectName).font(.headline)
                    Text("\(session.agent == .claude ? "Claude Code" : "Codex") · \(session.state.label)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let cwd = session.cwd {
                    Text((cwd as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                if let tool = session.currentTool {
                    row("Tool", session.currentToolDetail.map { "\(tool): \($0)" } ?? tool)
                }
                if let message = session.lastAssistantMessage, !message.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Last message").font(.caption).foregroundStyle(.secondary)
                        ScrollView {
                            Text(message)
                                .font(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 120)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    if let terminal = session.terminal.displayName {
                        Text(terminal).font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    if let review {
                        Button("Review Request", action: review)
                    }
                    Button("Jump to Terminal", action: jump)
                        .buttonStyle(.borderedProminent)
                        .disabled(TerminalApps.bundleIdentifier(for: session.terminal) == nil)
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(2)
                .truncationMode(.middle)
                .help(value)
        }
    }
}

/// Detail card for a clicked character. Closes on any click elsewhere or when the session ends.
@MainActor
final class CharacterCardController {
    private let sessions: SessionStore
    private let focuser: TerminalFocuser
    private let review: () -> Void
    /// False in Free Mode (no in-app approvals).
    var canReview: () -> Bool = { true }
    private lazy var panel = FloatingCardPanel()
    private var shown: (id: SessionID, anchor: CardAnchor)?
    private var monitors: [Any] = []

    init(sessions: SessionStore, focuser: TerminalFocuser, review: @escaping () -> Void) {
        self.sessions = sessions
        self.focuser = focuser
        self.review = review
    }

    func show(_ id: SessionID, anchor: NSRect) {
        if shown?.id == id, panel.isVisible { close(); return }
        shown = (id, CardAnchor(rect: anchor, preferAbove: true, alignRight: false))
        render()
        installMonitors()
    }

    /// Keeps the card in sync with the live session.
    func update() {
        guard let shown, panel.isVisible else { return }
        guard sessions.state[shown.id] != nil else { close(); return }
        render()
    }

    func close() {
        panel.orderOut(nil)
        shown = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
    }

    private func render() {
        guard let shown, let session = sessions.state[shown.id] else { close(); return }
        let view = CharacterCardView(
            session: session,
            jump: { [weak self] in
                guard let self else { return }
                if !self.focuser.focus(session) { NSSound.beep() }
                self.close()
            },
            review: session.pendingRequests.isEmpty || !canReview() ? nil : { [weak self] in self?.review(); self?.close() })
        panel.present(view, width: 320, near: shown.anchor)
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        // Clicks in other apps.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(global) }
        // Clicks in our other windows (the studio itself handles its own clicks).
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.window !== self.panel, !(event.window is StudioPanel) { self.close() }
            }
            return event
        }) { monitors.append(local) }
    }
}
