import AppKit
import DeskmatesCore
import Observation
import os
import SwiftUI

/// The request currently on the card plus what I typed.
@MainActor
@Observable
final class ApprovalCardModel {
    struct Item: Equatable {
        var session: Session
        var request: ApprovalRequest
        var presentation: RequestPresentation
    }

    var item: Item?
    var position = 1
    var total = 0
    var denyMessage = ""

    @ObservationIgnored var answer: (BridgeDecision) -> Void = { _ in }
    @ObservationIgnored var answerQuestion: ([String: String]) -> Void = { _ in }
    @ObservationIgnored var jump: () -> Void = {}
}

struct ApprovalCardView: View {
    @Bindable var model: ApprovalCardModel
    @FocusState private var messageFocused: Bool
    /// Allow / Deny ignore clicks for a moment after a request appears: the card can pop up
    /// under the pointer, and a click meant for something else must not answer it.
    @State private var armed = false

    var body: some View {
        CardChrome {
            if let item = model.item {
                VStack(alignment: .leading, spacing: 10) {
                    header(item)
                    if let questions = item.presentation.questions {
                        QuestionPicker(questions: questions, armed: armed) { model.answerQuestion($0) }
                            .id(item.request.id)
                        HStack {
                            Button("Terminal") { model.jump() }
                                .buttonStyle(.classic(.quiet))
                                .help("Bring the agent's terminal to the front")
                            Spacer()
                        }
                    } else if let plan = item.presentation.plan {
                        planBody(plan)
                    } else {
                        commandBody(item)
                    }
                }
                .task(id: item.request.id) {
                    armed = false
                    try? await Task.sleep(for: .seconds(IslandApprovalView.armDelay))
                    if !Task.isCancelled { armed = true }
                }
            }
        }
    }

    @ViewBuilder
    private func planBody(_ plan: String) -> some View {
        ScrollView(.vertical) {
            PlanText(markdown: plan)
                .padding(10)
        }
        .frame(minHeight: 120, maxHeight: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.shared.palette.deep.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        TextField("What should change? (optional)", text: $model.denyMessage)
            .textFieldStyle(.roundedBorder)
            .font(.callout)
            .focused($messageFocused)
            .onSubmit { model.answer(.deny) }
        HStack(spacing: 8) {
            Button("Terminal") { model.jump() }
                .buttonStyle(.classic(.quiet))
                .help("Bring the agent's terminal to the front")
            Spacer()
            Button("Keep planning") { model.answer(.deny) }
                .keyboardShortcut(.cancelAction)
                .disabled(!armed)
            Button("Approve") { model.answer(.allow) }
                .buttonStyle(.classic(.primary))
                .disabled(!armed)
        }
        .controlSize(.regular)
    }

    @ViewBuilder
    private func commandBody(_ item: ApprovalCardModel.Item) -> some View {
                    if let subject = item.presentation.subject {
                        Text(subject)
                            .font(.system(size: 11, design: .monospaced))
                            .opacity(0.65)
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .truncationMode(.middle)
                            .help(subject)
                    }
                    bodyText(item)
                    if let danger = item.presentation.danger {
                        Label(danger, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                    }
                    TextField("Reason if you deny (optional)", text: $model.denyMessage)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .focused($messageFocused)
                        .onSubmit { model.answer(.deny) }
                    buttons(item)
    }

    private func header(_ item: ApprovalCardModel.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.presentation.questions != nil ? "Claude asks".loc
                     : item.presentation.plan != nil ? "Claude's plan".loc : item.presentation.toolName)
                    .font(.classicTitle(28))
                Text("\(item.session.agent == .claude ? "Claude Code" : "Codex") · \(item.session.projectName)")
                    .classicLabel()
                    .opacity(0.7)
            }
            Spacer()
            if model.total > 1 {
                Text("\(model.position) of \(model.total)")
                    .classicLabel()
                    .opacity(0.6)
            }
        }
    }

    private func bodyText(_ item: ApprovalCardModel.Item) -> some View {
        ScrollView([.vertical, .horizontal]) {
            Text(styled(item.presentation))
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(minHeight: 34, maxHeight: 190)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.shared.palette.deep.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// Diff lines get a quiet tint; commands stay plain.
    private func styled(_ p: RequestPresentation) -> AttributedString {
        guard p.kind == .edit, !p.body.hasPrefix("*** Begin Patch") else { return AttributedString(p.body) }
        var out = AttributedString()
        for (i, line) in p.body.components(separatedBy: "\n").enumerated() {
            var piece = AttributedString((i > 0 ? "\n" : "") + line)
            if line.hasPrefix("+ ") { piece.foregroundColor = .green }
            if line.hasPrefix("- ") { piece.foregroundColor = .red }
            out += piece
        }
        return out
    }

    private func buttons(_ item: ApprovalCardModel.Item) -> some View {
        HStack(spacing: 8) {
            Button("Terminal") { model.jump() }
                .buttonStyle(.classic(.quiet))
                .help("Bring the agent's terminal to the front")
            Text("⌥⌘Y allow · ⌥⌘N deny")
                .font(.caption2)
                .opacity(0.45)
            Spacer()
            Button("Deny") { model.answer(.deny) }
                .keyboardShortcut(.cancelAction)
                .disabled(!armed)
            // No keyboard shortcut on Allow: Return in the reason field must never approve.
            // Risky commands get a red, non-prominent Allow.
            Button("Allow") { model.answer(.allow) }
                .buttonStyle(.classic(item.presentation.danger == nil ? .primary : .danger))
                .disabled(!armed)
        }
        .controlSize(.regular)
    }
}

/// Shows the oldest pending approval next to the studio (or under the menu bar icon when
/// the studio is hidden). Never answers on its own.
@MainActor
final class ApprovalCardController {
    private let sessions: SessionStore
    private let anchor: () -> CardAnchor?
    private let jump: (Session) -> Void
    private let model = ApprovalCardModel()
    private lazy var panel = FloatingCardPanel()

    init(sessions: SessionStore, anchor: @escaping () -> CardAnchor?, jump: @escaping (Session) -> Void) {
        self.sessions = sessions
        self.anchor = anchor
        self.jump = jump
        model.answer = { [weak self] decision in self?.answerShown(decision) }
        model.answerQuestion = { [weak self] answers in
            guard let self, let id = model.item?.request.id else { return }
            Logger(subsystem: Deskmates.logSubsystem, category: "approvals")
                .info("answered question \(id, privacy: .public) on the card")
            sessions.answer(requestID: id, decision: .allow, answers: answers)
        }
        model.jump = { [weak self] in
            guard let self, let session = self.model.item?.session else { return }
            self.jump(session)
        }
    }

    /// Oldest actionable request across all sessions.
    var oldest: (Session, ApprovalRequest)? {
        guard let (id, request) = sessions.state.pendingRequests.first,
              let session = sessions.state[id] else { return nil }
        return (session, request)
    }

    /// Free Mode: approvals stay in the terminal and the card never shows.
    var enabled = true { didSet { if enabled != oldValue { update() } } }

    /// The notch island shows requests itself; the card then opens only via `showDetails()`.
    var suppressed = false { didSet { if suppressed != oldValue { update() } } }
    private var detailsFor: String?

    /// Island "Details": show the full card for the current request.
    func showDetails() {
        guard let request = oldest?.1 else { return }
        detailsFor = request.id
        update()
        reposition()
    }

    private var hiddenByIsland: Bool {
        suppressed && (model.item == nil || detailsFor != model.item?.request.id)
    }

    func update() {
        let pending = sessions.state.pendingRequests
        guard enabled, let (session, request) = oldest else {
            model.item = nil
            model.denyMessage = ""
            detailsFor = nil
            panel.orderOut(nil)
            return
        }
        let changed = model.item?.request.id != request.id
        if changed { model.denyMessage = "" }
        model.item = .init(session: session, request: request, presentation: RequestPresentation(request))
        model.total = pending.count
        model.position = 1
        if hiddenByIsland {
            panel.orderOut(nil)
            return
        }
        if changed || !panel.isVisible { show() }
    }

    /// Re-anchors (e.g. after the studio was shown, hidden or moved).
    func reposition() {
        guard model.item != nil, !hiddenByIsland else { return }
        show()
    }

    /// Island buttons: answers a specific request with the reason typed on the card, if any.
    func answer(requestID: String, _ decision: BridgeDecision) {
        let message = model.item?.request.id == requestID ? model.denyMessage : ""
        answer(requestID, decision, message)
    }

    /// Hotkey path: answers the oldest request even if the card is hidden.
    func answerOldest(_ decision: BridgeDecision) {
        guard enabled, let (_, request) = oldest else { NSSound.beep(); return }
        let message = model.item?.request.id == request.id ? model.denyMessage : ""
        answer(request.id, decision, message)
    }

    private func answerShown(_ decision: BridgeDecision) {
        guard let item = model.item else { return }
        answer(item.request.id, decision, model.denyMessage)
    }

    private func answer(_ id: String, _ decision: BridgeDecision, _ message: String) {
        Logger(subsystem: Deskmates.logSubsystem, category: "approvals")
            .info("answered \(id, privacy: .public): \(String(describing: decision), privacy: .public) event=\(NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "none", privacy: .public)")
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlan = sessions.state.sessions.lazy.flatMap(\.pendingRequests)
            .first { $0.id == id }?.toolName == AgentPlan.toolName
        let fallback = isPlan ? AgentPlan.defaultRejectMessage : HookOutput.defaultDenyMessage
        sessions.answer(requestID: id, decision: decision,
                        message: decision == .deny ? (text.isEmpty ? fallback : text) : nil)
        // Give the keyboard back if the reason field had it.
        if panel.isKeyWindow { panel.resignKey() }
    }

    private func show() {
        guard let anchor = anchor() else { return }
        panel.present(ApprovalCardView(model: model), width: 400, near: anchor)
    }
}
