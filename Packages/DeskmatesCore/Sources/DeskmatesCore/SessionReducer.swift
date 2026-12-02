import Foundation

/// Everything the session store knows. Value type so the reducer stays pure.
public struct SessionsState: Sendable, Equatable {
    /// Sorted by `startedAt` (arrival order; desks are assigned in this order later).
    public var sessions: [Session] = []

    public init(sessions: [Session] = []) { self.sessions = sessions }

    public subscript(id: SessionID) -> Session? {
        sessions.first { $0.id == id }
    }

    public var mood: Mood? { Mood.aggregate(sessions) }

    /// All actionable requests, oldest first (used by "allow oldest" hotkeys later).
    public var pendingRequests: [(SessionID, ApprovalRequest)] {
        sessions.flatMap { s in s.pendingRequests.map { (s.id, $0) } }
            .sorted { $0.1.receivedAt < $1.1.receivedAt }
    }
}

public enum SessionInput: Sendable {
    /// A hook event from the bridge.
    case hook(BridgeRequest)
    /// I answered a pending request in the app.
    case answered(requestID: String, decision: BridgeDecision, message: String?, answers: [String: String]? = nil)
    /// The helper behind a blocking request hung up (answered in the terminal, timed out, killed).
    case connectionClosed(requestID: String)
    /// A deadline returned by `nextWake` passed.
    case tick
}

public enum SessionEffect: Sendable, Equatable {
    /// Send this reply to the helper waiting on `requestID`. `.none` releases it so the agent
    /// falls back to its terminal prompt. Never `.allow` unless I clicked Allow.
    case reply(requestID: String, decision: BridgeDecision, message: String?, answers: [String: String]? = nil)
}

public struct SessionEnvironment: Sendable {
    public var enteringDuration: TimeInterval = 1.2
    public var leavingDuration: TimeInterval = 1.2
    public var errorRecovery: TimeInterval = 3
    public var doneToIdle: TimeInterval = 8
    public var sleepAfter: TimeInterval = 10
    /// A session silent this long is dropped even if its process lives on (e.g. a chat left open
    /// in the Claude app). Its next event brings it back.
    public var pruneAfter: TimeInterval = 30 * 60
    /// A session whose agent process is gone is dropped once it has been silent this long.
    /// The grace covers a helper whose parent was a short-lived shell.
    public var deadProcessGrace: TimeInterval = 2 * 60
    /// How often to look at whether an agent process is still alive.
    public var liveCheck: TimeInterval = 60
    /// Thinking or working with no event this long means the turn was cut off (stopped,
    /// crashed): no Stop will come, so the character goes to sleep.
    public var stuckAfter: TimeInterval = 10 * 60
    /// How long a failed turn (StopFailure) keeps showing the error.
    public var errorFade: TimeInterval = 2 * 60
    public var isProcessAlive: @Sendable (Int32) -> Bool

    public init(isProcessAlive: @escaping @Sendable (Int32) -> Bool) {
        self.isProcessAlive = isProcessAlive
    }

    public static let live = SessionEnvironment { pid in
        pid > 1 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}

/// Pure, deterministic reducer: `reduce(state, input, now) -> (state, effects)`.
/// Time only enters through `now`, so tests drive it with a fake clock.
public enum SessionReducer {
    public static func reduce(_ state: SessionsState, _ input: SessionInput, now: Date,
                              env: SessionEnvironment) -> (SessionsState, [SessionEffect]) {
        var state = state
        var effects: [SessionEffect] = []
        switch input {
        case .hook(let request):
            applyHook(request, to: &state, effects: &effects, now: now, env: env)
        case .answered(let requestID, let decision, let message, let answers):
            if removePending(requestID, from: &state, now: now) {
                effects.append(.reply(requestID: requestID, decision: decision, message: message,
                                      answers: decision == .allow ? answers : nil))
            }
        case .connectionClosed(let requestID):
            _ = removePending(requestID, from: &state, now: now)
        case .tick:
            break
        }
        advanceTimers(&state, effects: &effects, now: now, env: env)
        return (state, effects)
    }

    /// Earliest moment something changes without a new event. `nil` = nothing scheduled.
    public static func nextWake(_ state: SessionsState, now: Date, env: SessionEnvironment) -> Date? {
        state.sessions.compactMap { deadline(for: $0, now: now, env: env) }.min()
    }

    // MARK: - Events

    private static func applyHook(_ request: BridgeRequest, to state: inout SessionsState,
                                  effects: inout [SessionEffect], now: Date, env: SessionEnvironment) {
        let payload = request.payload
        guard let agent = request.agentKind,
              let rawID = payload["session_id"]?.stringValue, !rawID.isEmpty else { return }
        let id = SessionID(agent: agent, sessionID: rawID)
        let event = request.event

        let index: Int
        let isNew: Bool
        if let existing = state.sessions.firstIndex(where: { $0.id == id }) {
            index = existing
            isNew = false
        } else {
            // Never resurrect a session just to say goodbye.
            if event == "SessionEnd" { return }
            state.sessions.append(Session(id: id, cwd: payload["cwd"]?.stringValue,
                                          terminal: TerminalInfo(env: request.env), now: now))
            index = state.sessions.count - 1
            isNew = true
        }

        var s = state.sessions[index]
        s.lastEventAt = now
        if let cwd = payload["cwd"]?.stringValue, !cwd.isEmpty { s.cwd = cwd }
        let terminal = TerminalInfo(env: request.env)
        if s.terminal.termProgram == nil, terminal.termProgram != nil { s.terminal = terminal }
        if s.terminal.ppid == nil { s.terminal.ppid = terminal.ppid }
        if s.terminal.hostSessionID == nil { s.terminal.hostSessionID = terminal.hostSessionID }
        if s.terminal.bundleIdentifier == nil { s.terminal.bundleIdentifier = terminal.bundleIdentifier }

        let toolName = payload["tool_name"]?.stringValue
        let toolInput = payload["tool_input"]

        func set(_ newState: SessionState, for duration: TimeInterval? = nil) {
            s.state = newState
            s.stateDeadline = duration.map { now.addingTimeInterval($0) }
        }
        func releaseAll() {
            for pending in s.pendingRequests {
                effects.append(.reply(requestID: pending.id, decision: .none, message: nil))
            }
            s.pendingRequests.removeAll()
        }

        switch event {
        case "SessionStart":
            if isNew { set(.entering, for: env.enteringDuration) } else { set(.idle) }
        case "UserPromptSubmit":
            s.currentTool = nil
            s.currentToolDetail = nil
            set(.thinking)
        case "PreToolUse":
            s.currentTool = toolName
            s.currentToolDetail = detail(toolName: toolName, input: toolInput)
            set(.working(ToolKind(toolName: toolName)))
        case "PostToolUse", "PostToolUseFailure":
            let finished = s.pendingRequests.filter { $0.matches(toolName: toolName, toolInput: toolInput) }
            for pending in finished {
                effects.append(.reply(requestID: pending.id, decision: .none, message: nil))
            }
            s.pendingRequests.removeAll { $0.matches(toolName: toolName, toolInput: toolInput) }
            s.currentTool = nil
            s.currentToolDetail = nil
            if event == "PostToolUse" { set(.thinking) } else { set(.error, for: env.errorRecovery) }
        case HookEvents.permissionRequest:
            let approval = ApprovalRequest(id: request.id, toolName: toolName, toolInput: toolInput,
                                           receivedAt: now, actionable: request.blocking)
            if request.blocking {
                s.pendingRequests.append(approval)
            }
            s.currentTool = toolName
            s.currentToolDetail = detail(toolName: toolName, input: toolInput)
            set(.waiting(approval))
        case "Notification":
            let type = payload["notification_type"]?.stringValue
            guard type == "permission_prompt" || type == "idle_prompt" else { break }
            // A real approval already covers this; the notification adds nothing.
            guard s.pendingRequests.isEmpty else { break }
            let approval = ApprovalRequest(id: request.id, toolName: nil, toolInput: nil, receivedAt: now,
                                           actionable: false, message: payload["message"]?.stringValue)
            set(.waiting(approval))
        case "SubagentStart":
            set(.working(.delegating))
        case "SubagentStop":
            // Only a subagent the main turn is waiting on brings it back to thinking. Claude also
            // sends SubagentStop right after Stop (background helpers); that must not undo "done".
            if case .working(.delegating) = s.state { set(.thinking) }
        case "Stop":
            releaseAll()
            if let message = payload["last_assistant_message"]?.stringValue { s.lastAssistantMessage = message }
            s.currentTool = nil
            s.currentToolDetail = nil
            set(.done, for: env.doneToIdle)
        case "StopFailure":
            releaseAll()
            if let message = payload["last_assistant_message"]?.stringValue { s.lastAssistantMessage = message }
            s.currentTool = nil
            s.currentToolDetail = nil
            set(.error)
        case "SessionEnd":
            releaseAll()
            set(.leaving, for: env.leavingDuration)
        default:
            break // unknown events only refresh lastEventAt
        }

        // Anything still pending keeps the character waiting for me.
        if let first = s.pendingRequests.first, s.state != .leaving {
            s.state = .waiting(first)
            s.stateDeadline = nil
        }
        state.sessions[index] = s
    }

    /// Removes a pending request wherever it is. Returns false if it was not pending.
    private static func removePending(_ requestID: String, from state: inout SessionsState, now: Date) -> Bool {
        guard let index = state.sessions.firstIndex(where: { $0.pendingRequests.contains { $0.id == requestID } })
        else { return false }
        var s = state.sessions[index]
        s.pendingRequests.removeAll { $0.id == requestID }
        if let next = s.pendingRequests.first {
            s.state = .waiting(next)
        } else if case .waiting(let shown) = s.state, shown.id == requestID {
            // Answered: the agent continues (runs the tool or reacts to the denial).
            s.state = .thinking
            s.stateDeadline = nil
        }
        state.sessions[index] = s
        return true
    }

    // MARK: - Time

    private static func advanceTimers(_ state: inout SessionsState, effects: inout [SessionEffect],
                                      now: Date, env: SessionEnvironment) {
        var kept: [Session] = []
        for var s in state.sessions {
            var removed = false
            // A late tick may cross several deadlines (done -> idle -> sleeping).
            for _ in 0..<4 {
                if let due = s.stateDeadline, due <= now {
                    s.stateDeadline = nil
                    switch s.state {
                    case .entering, .done: s.state = .idle
                    case .error: s.state = .thinking
                    case .leaving: removed = true
                    default: break
                    }
                    if removed { break }
                    continue
                }
                if s.stateDeadline == nil, s.state == .idle || s.state == .done,
                   s.lastEventAt.addingTimeInterval(env.sleepAfter) <= now {
                    s.state = .sleeping
                    continue
                }
                break
            }
            let silence = now.timeIntervalSince(s.lastEventAt)
            if !removed, s.pendingRequests.isEmpty {
                let cutOff: Bool = switch s.state {
                case .thinking, .working: silence >= env.stuckAfter
                case .error: s.stateDeadline == nil && silence >= env.errorFade
                default: false
                }
                if cutOff {
                    s.state = .sleeping
                    s.stateDeadline = nil
                    s.currentTool = nil
                    s.currentToolDetail = nil
                }
            }
            let processGone = s.terminal.ppid.map { !env.isProcessAlive($0) } ?? false
            let stale = s.pendingRequests.isEmpty && silence >= env.pruneAfter
            if !removed, stale || (processGone && silence >= env.deadProcessGrace) {
                for pending in s.pendingRequests {
                    effects.append(.reply(requestID: pending.id, decision: .none, message: nil))
                }
                removed = true
            }
            if !removed { kept.append(s) }
        }
        state.sessions = kept
    }

    private static func deadline(for s: Session, now: Date, env: SessionEnvironment) -> Date? {
        var candidates: [Date] = []
        if let due = s.stateDeadline { candidates.append(due) }
        if s.stateDeadline == nil, s.state == .idle || s.state == .done {
            candidates.append(s.lastEventAt.addingTimeInterval(env.sleepAfter))
        }
        if s.pendingRequests.isEmpty {
            candidates.append(s.lastEventAt.addingTimeInterval(env.pruneAfter))
            switch s.state {
            case .thinking, .working: candidates.append(s.lastEventAt.addingTimeInterval(env.stuckAfter))
            case .error where s.stateDeadline == nil:
                candidates.append(s.lastEventAt.addingTimeInterval(env.errorFade))
            default: break
            }
        }
        if s.terminal.ppid != nil {
            let grace = s.lastEventAt.addingTimeInterval(env.deadProcessGrace)
            candidates.append(grace > now ? grace : now.addingTimeInterval(env.liveCheck))
        }
        return candidates.min()
    }

    static func detail(toolName: String?, input: JSONValue?) -> String? {
        guard let input else { return nil }
        for key in ["command", "file_path", "path", "pattern", "url", "query", "description"] {
            if let value = input[key]?.stringValue, !value.isEmpty { return value }
        }
        return nil
    }
}
