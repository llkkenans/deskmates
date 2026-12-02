import Foundation
import Testing
@testable import DeskmatesCore

/// Drives the reducer with a fake clock.
private struct Harness {
    var state = SessionsState()
    var now = Date(timeIntervalSince1970: 1_000_000)
    var effects: [SessionEffect] = []
    var alive: Set<Int32> = []

    var env: SessionEnvironment {
        let alive = alive
        return SessionEnvironment { alive.contains($0) }
    }

    mutating func send(_ input: SessionInput) {
        let (next, out) = SessionReducer.reduce(state, input, now: now, env: env)
        state = next
        effects += out
    }

    @discardableResult
    mutating func hook(_ event: String, session: String = "s1", agent: String = "claude",
                       id: String = UUID().uuidString, extra: [String: JSONValue] = [:],
                       env: [String: String] = ["TERM_PROGRAM": "ghostty", "ppid": "4242"]) -> String {
        var payload: [String: JSONValue] = ["session_id": .string(session), "cwd": .string("/Users/me/Code/deskmates"),
                                            "hook_event_name": .string(event)]
        payload.merge(extra) { _, new in new }
        send(.hook(BridgeRequest(id: id, agent: agent, event: event, blocking: HookEvents.isBlocking(event),
                                 payload: .object(payload), env: env)))
        return id
    }

    /// Advances the clock and fires a tick only if a wake-up was due, like the real store.
    mutating func advance(_ seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let wake = SessionReducer.nextWake(state, now: now, env: env), wake <= target {
            now = max(wake, now)
            send(.tick)
        }
        now = target
    }

    func session(_ id: String = "s1", agent: Deskmates.Agent = .claude) -> Session? {
        state[SessionID(agent: agent, sessionID: id)]
    }
}

private func bash(_ command: String) -> [String: JSONValue] {
    ["tool_name": .string("Bash"), "tool_input": .object(["command": .string(command)])]
}

@Suite struct ToolKindTests {
    @Test func mapsToolNames() {
        #expect(ToolKind(toolName: "Bash") == .terminal)
        for name in ["Edit", "Write", "MultiEdit", "apply_patch"] { #expect(ToolKind(toolName: name) == .typing) }
        for name in ["Read", "Grep", "Glob"] { #expect(ToolKind(toolName: name) == .reading) }
        for name in ["WebFetch", "WebSearch"] { #expect(ToolKind(toolName: name) == .browsing) }
        #expect(ToolKind(toolName: "Task") == .delegating)
        #expect(ToolKind(toolName: "mcp__fs__read") == .tool)
        #expect(ToolKind(toolName: "update_plan") == .tool)
        #expect(ToolKind(toolName: nil) == .tool)
    }
}

@Suite struct SessionReducerTests {
    @Test func sessionStartEntersThenIdlesThenSleeps() {
        var h = Harness()
        h.hook("SessionStart")
        let s = try! #require(h.session())
        #expect(s.state == .entering)
        #expect(s.projectName == "deskmates")
        #expect(s.terminal.termProgram == "ghostty")
        #expect(s.terminal.ppid == 4242)

        h.advance(1.0)
        #expect(h.session()?.state == .entering)
        h.advance(0.3)
        #expect(h.session()?.state == .idle)
        h.advance(8.6) // 9.9 s after the last event
        #expect(h.session()?.state == .idle)
        h.advance(0.2)
        #expect(h.session()?.state == .sleeping)
    }

    @Test func promptToolAndBackToThinking() {
        var h = Harness()
        h.hook("SessionStart")
        h.hook("UserPromptSubmit", extra: ["prompt": .string("hi")])
        #expect(h.session()?.state == .thinking)

        h.hook("PreToolUse", extra: bash("ls -la").merging(["tool_use_id": .string("t1")]) { a, _ in a })
        #expect(h.session()?.state == .working(.terminal))
        #expect(h.session()?.currentTool == "Bash")
        #expect(h.session()?.currentToolDetail == "ls -la")

        h.hook("PreToolUse", extra: ["tool_name": .string("Edit"), "tool_input": .object(["file_path": .string("/a.swift")])])
        #expect(h.session()?.state == .working(.typing))
        h.hook("PreToolUse", extra: ["tool_name": .string("Grep")])
        #expect(h.session()?.state == .working(.reading))
        h.hook("PreToolUse", extra: ["tool_name": .string("WebFetch")])
        #expect(h.session()?.state == .working(.browsing))
        h.hook("PreToolUse", extra: ["tool_name": .string("mcp__x__y")])
        #expect(h.session()?.state == .working(.tool))

        h.hook("PostToolUse", extra: ["tool_name": .string("mcp__x__y")])
        #expect(h.session()?.state == .thinking)
        #expect(h.session()?.currentTool == nil)

        // Thinking never falls asleep on its own (the agent is busy).
        h.advance(60)
        #expect(h.session()?.state == .thinking)
    }

    @Test func postToolUseFailureRecoversAfterThreeSeconds() {
        var h = Harness()
        h.hook("PreToolUse", extra: bash("false"))
        h.hook("PostToolUseFailure", extra: bash("false").merging(["error": .string("exit 1")]) { a, _ in a })
        #expect(h.session()?.state == .error)
        h.advance(2.9)
        #expect(h.session()?.state == .error)
        h.advance(0.2)
        #expect(h.session()?.state == .thinking)
    }

    @Test func stopIsDoneThenIdleThenSleeping() {
        var h = Harness()
        h.hook("UserPromptSubmit")
        h.hook("Stop", extra: ["last_assistant_message": .string("All set.")])
        #expect(h.session()?.state == .done)
        #expect(h.session()?.lastAssistantMessage == "All set.")
        h.advance(7.9)
        #expect(h.session()?.state == .done)
        h.advance(0.2)
        #expect(h.session()?.state == .idle)
        h.advance(1.8) // 9.9 s
        #expect(h.session()?.state == .idle)
        h.advance(0.2)
        #expect(h.session()?.state == .sleeping)

        // A new prompt wakes it up.
        h.hook("UserPromptSubmit")
        #expect(h.session()?.state == .thinking)
    }

    @Test func lateTickCrossesSeveralDeadlines() {
        var h = Harness()
        h.hook("Stop")
        h.now = h.now.addingTimeInterval(60) // e.g. the Mac slept
        h.send(.tick)
        #expect(h.session()?.state == .sleeping)
    }

    @Test func stopFailureShowsErrorThenSleeps() {
        var h = Harness()
        h.alive = [4242]
        h.hook("UserPromptSubmit")
        h.hook("StopFailure", extra: ["error": .string("rate_limit")])
        #expect(h.session()?.state == .error)
        h.advance(119)
        #expect(h.session()?.state == .error)
        h.advance(2)
        #expect(h.session()?.state == .sleeping)
    }

    @Test func sessionEndLeavesThenIsRemoved() {
        var h = Harness()
        h.hook("SessionStart")
        h.hook("SessionEnd", extra: ["reason": .string("prompt_input_exit")])
        #expect(h.session()?.state == .leaving)
        h.advance(1.3)
        #expect(h.session() == nil)
        #expect(h.state.sessions.isEmpty)
    }

    @Test func sessionEndForUnknownSessionCreatesNothing() {
        var h = Harness()
        h.hook("SessionEnd")
        #expect(h.state.sessions.isEmpty)
    }

    @Test func eventsWithoutSessionIDOrUnknownAgentAreIgnored() {
        var h = Harness()
        h.send(.hook(BridgeRequest(agent: "claude", event: "PreToolUse", blocking: false,
                                   payload: .object(["tool_name": .string("Bash")]), env: [:])))
        h.hook("PreToolUse", agent: "gemini")
        #expect(h.state.sessions.isEmpty)
    }

    @Test func sessionSeenMidwayAppearsInEventState() {
        var h = Harness()
        h.hook("PreToolUse", extra: bash("make"))
        #expect(h.session()?.state == .working(.terminal))
    }

    @Test func resumedSessionStartDoesNotReEnter() {
        var h = Harness()
        h.hook("UserPromptSubmit")
        h.hook("SessionStart", extra: ["source": .string("compact")])
        #expect(h.session()?.state == .idle)
    }

    // MARK: Approvals

    @Test func permissionRequestWaitsAndAnswerRepliesOnce() {
        var h = Harness()
        h.hook("PreToolUse", extra: bash("rm -rf build"))
        let rid = h.hook("PermissionRequest", extra: bash("rm -rf build"))
        let s = try! #require(h.session())
        guard case .waiting(let request) = s.state else { Issue.record("not waiting"); return }
        #expect(request.id == rid)
        #expect(request.actionable)
        #expect(s.pendingRequests.count == 1)
        #expect(h.state.mood == .waiting)

        // Waiting never falls asleep while the agent is alive.
        h.alive = [4242]
        h.advance(120)
        #expect(h.session()?.pendingRequests.count == 1)

        h.send(.answered(requestID: rid, decision: .deny, message: "no"))
        #expect(h.effects == [.reply(requestID: rid, decision: .deny, message: "no")])
        #expect(h.session()?.pendingRequests.isEmpty == true)
        #expect(h.session()?.state == .thinking)

        // A second answer for the same request does nothing.
        h.send(.answered(requestID: rid, decision: .allow, message: nil))
        #expect(h.effects.count == 1)
    }

    @Test func postToolUseForSameToolClearsPending() {
        var h = Harness()
        let rid = h.hook("PermissionRequest", extra: bash("ls"))
        let other = h.hook("PermissionRequest", extra: bash("pwd"))
        h.hook("PostToolUse", extra: bash("ls").merging(["tool_use_id": .string("t9")]) { a, _ in a })
        #expect(h.effects == [.reply(requestID: rid, decision: .none, message: nil)])
        #expect(h.session()?.pendingRequests.map(\.id) == [other])
        // Still waiting on the other one.
        guard case .waiting(let shown) = h.session()?.state else { Issue.record("not waiting"); return }
        #expect(shown.id == other)
    }

    @Test func postToolUseFailureForSameToolClearsPending() {
        var h = Harness()
        let rid = h.hook("PermissionRequest", extra: bash("ls"))
        h.hook("PostToolUseFailure", extra: bash("ls"))
        #expect(h.effects == [.reply(requestID: rid, decision: .none, message: nil)])
        #expect(h.session()?.state == .error)
    }

    @Test func otherToolEventsKeepTheCharacterWaiting() {
        var h = Harness()
        let rid = h.hook("PermissionRequest", extra: bash("ls"))
        h.hook("PreToolUse", extra: ["tool_name": .string("Read")])
        guard case .waiting(let shown) = h.session()?.state else { Issue.record("not waiting"); return }
        #expect(shown.id == rid)
    }

    @Test func stopAndSessionEndReleasePending() {
        var h = Harness()
        let a = h.hook("PermissionRequest", extra: bash("ls"))
        h.hook("Stop")
        #expect(h.effects == [.reply(requestID: a, decision: .none, message: nil)])
        #expect(h.session()?.state == .done)

        let b = h.hook("PermissionRequest", extra: bash("pwd"))
        h.hook("SessionEnd")
        #expect(h.effects.last == .reply(requestID: b, decision: .none, message: nil))
        #expect(h.session()?.state == .leaving)
    }

    @Test func connectionCloseClearsPendingWithoutReply() {
        var h = Harness()
        let rid = h.hook("PermissionRequest", extra: bash("ls"))
        h.send(.connectionClosed(requestID: rid))
        #expect(h.effects.isEmpty)
        #expect(h.session()?.pendingRequests.isEmpty == true)
        #expect(h.session()?.state == .thinking)
    }

    @Test func notificationPromptsWaitWithoutBeingActionable() {
        var h = Harness()
        h.hook("Stop")
        h.hook("Notification", extra: ["notification_type": .string("idle_prompt"), "message": .string("Claude is waiting")])
        guard case .waiting(let request) = h.session()?.state else { Issue.record("not waiting"); return }
        #expect(request.actionable == false)
        #expect(request.message == "Claude is waiting")
        #expect(h.session()?.pendingRequests.isEmpty == true)
        #expect(SessionState.waiting(request).label == "Needs you in terminal")

        // Does not fall asleep while it needs me.
        h.advance(60)
        if case .waiting = h.session()?.state {} else { Issue.record("fell asleep") }

        h.hook("UserPromptSubmit")
        #expect(h.session()?.state == .thinking)

        h.hook("Notification", extra: ["notification_type": .string("permission_prompt")])
        if case .waiting = h.session()?.state {} else { Issue.record("permission_prompt should wait") }
    }

    @Test func otherNotificationsDoNotChangeState() {
        var h = Harness()
        h.hook("UserPromptSubmit")
        h.hook("Notification", extra: ["notification_type": .string("auth_success")])
        #expect(h.session()?.state == .thinking)
    }

    @Test func notificationDoesNotReplaceRealApproval() {
        var h = Harness()
        let rid = h.hook("PermissionRequest", extra: bash("ls"))
        h.hook("Notification", extra: ["notification_type": .string("permission_prompt")])
        guard case .waiting(let shown) = h.session()?.state else { Issue.record("not waiting"); return }
        #expect(shown.id == rid)
        #expect(shown.actionable)
    }

    @Test func subagentsDelegate() {
        var h = Harness()
        h.hook("SubagentStart", extra: ["agent_id": .string("a1")])
        #expect(h.session()?.state == .working(.delegating))
        h.hook("SubagentStop", extra: ["agent_id": .string("a1")])
        #expect(h.session()?.state == .thinking)
    }

    @Test func subagentStopAfterStopKeepsDone() {
        var h = Harness()
        h.alive = [4242]
        h.hook("UserPromptSubmit")
        h.hook("Stop")
        h.hook("SubagentStop", extra: ["agent_id": .string("bg")])
        #expect(h.session()?.state == .done)
        h.advance(30)
        #expect(h.session()?.state == .sleeping)
        h.hook("SubagentStop", extra: ["agent_id": .string("bg2")])
        #expect(h.session()?.state == .sleeping)
    }

    // MARK: Pruning

    @Test func sessionWithDeadProcessIsDroppedAfterTwoQuietMinutes() {
        var h = Harness()
        h.hook("Stop")
        h.advance(119)
        #expect(h.session() != nil)
        h.advance(62)
        #expect(h.session() == nil)
    }

    @Test func liveProcessIsCheckedAgainEveryMinute() {
        var h = Harness()
        h.alive = [4242]
        h.hook("Stop")
        h.advance(10 * 60)
        #expect(h.session()?.state == .sleeping)
        h.alive = []
        h.advance(61)
        #expect(h.session() == nil)
    }

    @Test func quietSessionIsDroppedEvenIfItsProcessLives() {
        var h = Harness()
        h.alive = [4242]
        h.hook("Stop")
        h.advance(29 * 60)
        #expect(h.session()?.state == .sleeping)
        h.advance(61)
        #expect(h.session() == nil)
        // Its next event brings it back.
        h.hook("UserPromptSubmit")
        #expect(h.session()?.state == .thinking)
    }

    @Test func cutOffTurnStopsThinkingAfterTenMinutes() {
        var h = Harness()
        h.alive = [4242]
        h.hook("UserPromptSubmit")
        h.hook("PreToolUse", extra: bash("make build"))
        h.advance(9 * 60)
        #expect(h.session()?.state == .working(.terminal))
        h.advance(61)
        #expect(h.session()?.state == .sleeping)
        #expect(h.session()?.currentTool == nil)
        // A late PostToolUse (a very long build) wakes it again.
        h.hook("PostToolUse", extra: bash("make build"))
        #expect(h.session()?.state == .thinking)
    }

    @Test func pendingApprovalKeepsSessionWhileProcessLives() {
        var h = Harness()
        h.alive = [4242]
        h.hook("PermissionRequest", extra: bash("rm -rf build"))
        h.advance(45 * 60)
        guard case .waiting = h.session()?.state else { Issue.record("expected waiting"); return }
    }

    @Test func nothingScheduledWithoutSessions() {
        let h = Harness()
        #expect(SessionReducer.nextWake(h.state, now: h.now, env: h.env) == nil)
    }

    @Test func sleepingSessionWithoutProcessOnlyWakesForPrune() {
        var h = Harness()
        h.hook("Stop", env: ["TERM_PROGRAM": "ghostty"])
        h.advance(20)
        let wake = try! #require(SessionReducer.nextWake(h.state, now: h.now, env: h.env))
        #expect(wake.timeIntervalSince(h.now) > 25 * 60)
    }

    // MARK: Multiple sessions and mood

    @Test func concurrentSessionsAreIndependent() {
        var h = Harness()
        h.hook("SessionStart", session: "a")
        h.hook("SessionStart", session: "b")
        h.hook("SessionStart", session: "a", agent: "codex")
        #expect(h.state.sessions.count == 3)

        h.hook("PreToolUse", session: "a", extra: bash("ls"))
        h.hook("UserPromptSubmit", session: "a", agent: "codex")
        #expect(h.session("a")?.state == .working(.terminal))
        #expect(h.session("b")?.state == .entering)
        #expect(h.session("a", agent: .codex)?.state == .thinking)
        #expect(h.state.mood == .working)

        h.hook("PermissionRequest", session: "b", extra: bash("rm x"))
        #expect(h.state.mood == .waiting)
        #expect(h.state.pendingRequests.count == 1)
        #expect(h.state.pendingRequests.first?.0 == SessionID(agent: .claude, sessionID: "b"))
    }

    @Test func moodPriority() {
        let order: [Mood] = [.waiting, .error, .working, .thinking, .done, .idle, .sleeping]
        #expect(order == order.sorted(by: >))
        func session(_ state: SessionState) -> Session {
            var s = Session(id: SessionID(agent: .claude, sessionID: UUID().uuidString), cwd: nil,
                            terminal: TerminalInfo(env: [:]), now: Date())
            s.state = state
            return s
        }
        #expect(Mood.aggregate([Session]()) == nil)
        #expect(Mood.aggregate([session(.sleeping), session(.idle)]) == .idle)
        #expect(Mood.aggregate([session(.done), session(.thinking)]) == .thinking)
        #expect(Mood.aggregate([session(.working(.typing)), session(.error)]) == .error)
        #expect(Mood.aggregate([session(.error), session(.waiting(ApprovalRequest(
            id: "x", toolName: nil, toolInput: nil, receivedAt: Date(), actionable: false)))]) == .waiting)
        #expect(Mood.aggregate([session(.entering)]) == .idle)
    }

    @Test func terminalDisplayNames() {
        #expect(TerminalInfo(env: ["TERM_PROGRAM": "Apple_Terminal"]).displayName == "Terminal")
        #expect(TerminalInfo(env: ["TERM_PROGRAM": "iTerm.app"]).displayName == "iTerm2")
        #expect(TerminalInfo(env: ["TERM_PROGRAM": "vscode", "__CFBundleIdentifier": "com.todesktop.230313mzl4w4u92.cursor"]).displayName == "Cursor")
        #expect(TerminalInfo(env: ["TERM_PROGRAM": "vscode"]).displayName == "VS Code")
        #expect(TerminalInfo(env: [:]).displayName == nil)
    }
}
