import AppKit
import DeskmatesCore
import Observation
import SwiftUI

/// What the notch island shows.
enum IslandMode: Equatable {
    /// No sessions: exactly the hardware notch, nothing drawn.
    case hidden
    /// Notch plus tiny characters on the left and a status on the right.
    case compact
    /// Hovered: the list of sessions (or a short "no agents" line).
    case expanded
    /// An agent asks for permission: opens on its own and stays open until answered.
    case approval
}

@MainActor
@Observable
final class IslandModel {
    struct Pending: Equatable {
        var session: Session
        var request: ApprovalRequest
        var presentation: RequestPresentation
    }

    private(set) var sessions: [Session] = []
    private(set) var pending: Pending?
    private(set) var pendingTotal = 0
    /// Claude plan usage, shown under the session list.
    var usage: UsageLimits?
    static let usageHeight: CGFloat = 30
    /// Free Mode: no Allow / Deny here, the island points to the terminal.
    var approvalsInApp = true
    private(set) var isExpanded = false
    /// Bumped when something worth a glance happens.
    private(set) var pulseCount = 0
    var notch = CGSize(width: 185, height: 32)
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    @ObservationIgnored var answer: (String, BridgeDecision) -> Void = { _, _ in }
    /// Answers an AskUserQuestion request (question text -> chosen label).
    @ObservationIgnored var answerQuestion: (String, [String: String]) -> Void = { _, _ in }
    @ObservationIgnored var jump: (Session) -> Void = { _ in }
    @ObservationIgnored var showDetails: () -> Void = {}
    /// The session's character frame for an animation time.
    @ObservationIgnored var frame: (Session, _ variant: Int, _ elapsed: TimeInterval) -> CGImage? = { _, _, _ in nil }

    var mode: IslandMode {
        if pending != nil { return .approval }
        if isExpanded { return .expanded }
        return sessions.isEmpty ? .hidden : .compact
    }

    // MARK: Sizes

    /// Width of each wing next to the notch in the compact state.
    var wing: CGFloat { notch.height + 8 }
    static let maxRows = 5
    /// The scrolling plan box on the island.
    static let planHeight: CGFloat = 220

    func bodySize(_ mode: IslandMode) -> CGSize {
        switch mode {
        case .hidden:
            return notch
        case .compact:
            return CGSize(width: notch.width + wing * 2, height: notch.height)
        case .expanded:
            let footer = usage == nil ? 0 : Self.usageHeight
            if sessions.isEmpty {
                return CGSize(width: max(usage == nil ? 340 : 420, notch.width + 150), height: notch.height + 14 + 40 + 10 + footer)
            }
            let rows = CGFloat(min(max(sessions.count, 1), Self.maxRows))
            return CGSize(width: max(420, notch.width + 210), height: notch.height + 14 + rows * 44 + 10 + footer)
        case .approval:
            if pending?.presentation.plan != nil {
                return CGSize(width: max(520, notch.width + 320),
                              height: notch.height + 8 + 34 + 10 + Self.planHeight + 10 + 28 + 16)
            }
            if let questions = pending?.presentation.questions {
                // Header row, the picker, then the Terminal row.
                return CGSize(width: max(470, notch.width + 270),
                              height: notch.height + 8 + 34 + 10 + QuestionPicker.height(for: questions) + 10 + 28 + 16)
            }
            // Grows with the preview: a subject line and up to three lines of command.
            var extra: CGFloat = 0
            if let p = pending?.presentation {
                if p.subject != nil { extra += 16 }
                extra += CGFloat(min(3, max(1, p.body.split(separator: "\n", omittingEmptySubsequences: false).count)) - 1) * 15
            }
            return CGSize(width: max(470, notch.width + 270), height: notch.height + 140 + extra)
        }
    }

    /// `top` is the outward flare at the screen edge, `bottom` the lower corners.
    func radii(_ mode: IslandMode) -> (top: CGFloat, bottom: CGFloat) {
        switch mode {
        case .hidden: (6, 10)
        case .compact: (6, 13)
        case .expanded, .approval: (14, 34)
        }
    }

    /// Fixed panel size: room for the largest island plus its shadow.
    var panelSize: CGSize {
        let width = max(520, notch.width + 320, 470, notch.width + 270, 420, notch.width + 210) + 28 + 120
        // The tallest question: four options with descriptions, a two-line question and a Send row.
        let question = notch.height + 8 + 34 + 10 + (4 * QuestionPicker.rowHeight + 36 + 38) + 10 + 28 + 16
        let plan = notch.height + 8 + 34 + 10 + Self.planHeight + 10 + 28 + 16
        let height = max(notch.height + 140 + 16 + 30, notch.height + 14 + CGFloat(Self.maxRows) * 44 + 10 + Self.usageHeight, question, plan) + 70
        return CGSize(width: width, height: height)
    }

    /// The part of the panel that takes the mouse.
    func hitRect(in panelFrame: NSRect) -> NSRect {
        if mode == .hidden {
            // Just the hardware notch, so moving the pointer onto it opens the island.
            let width = notch.width + 8
            return NSRect(x: panelFrame.midX - width / 2, y: panelFrame.maxY - notch.height - 2, width: width, height: notch.height + 2)
        }
        let size = bodySize(mode)
        let radii = radii(mode)
        let slack: CGFloat = mode == .compact ? 4 : 12
        let width = size.width + radii.top * 2 + slack * 2
        let height = size.height + slack
        return NSRect(x: panelFrame.midX - width / 2, y: panelFrame.maxY - height, width: width, height: height)
    }

    // MARK: Updates

    func update(sessions new: [Session], pending newPending: Pending?, total: Int) {
        let oldIDs = Set(sessions.map(\.id))
        let arrived = new.contains { !oldIDs.contains($0.id) }
        let finished = new.contains { session in
            guard case .done = session.state else { return false }
            guard let old = sessions.first(where: { $0.id == session.id }) else { return false }
            if case .done = old.state { return false }
            return true
        }
        let newRequest = newPending != nil && newPending?.request.id != pending?.request.id

        let wasVisible = mode != .hidden
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.15) : .islandMorph
        withAnimation(newRequest ? (reduceMotion ? .easeOut(duration: 0.15) : .islandOpen) : animation) {
            sessions = new
            pending = newPending
            pendingTotal = total
            if new.isEmpty, !hovering { isExpanded = false }
        }
        if wasVisible, !reduceMotion, newRequest || arrived || finished { pulseCount += 1 }
    }

    /// Animation index per agent, matching how the studio colours repeated characters.
    func variant(of session: Session) -> Int {
        sessions.filter { $0.agent == session.agent }.firstIndex { $0.id == session.id } ?? 0
    }

    /// Anyone moving? Only then does the island redraw its characters.
    var hasMotion: Bool {
        sessions.contains { [.working, .thinking, .waiting].contains($0.state.mood) }
    }

    // MARK: Hover

    private var hovering = false
    private var hoverTask: Task<Void, Never>?

    func setHovering(_ value: Bool) {
        guard value != hovering else { return }
        hovering = value
        hoverTask?.cancel()
        let delay = value ? 0.12 : 0.32
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            value ? self.expand() : self.collapse()
        }
    }

    func expand() {
        guard !isExpanded else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .islandOpen) { isExpanded = true }
    }

    func collapse() {
        guard isExpanded else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .islandClose) { isExpanded = false }
    }
}
