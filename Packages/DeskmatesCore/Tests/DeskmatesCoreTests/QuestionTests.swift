import Foundation
import Testing
@testable import DeskmatesCore

private let input: JSONValue = .object([
    "questions": .array([
        .object([
            "question": .string("Which framework?"),
            "header": .string("Framework"),
            "multiSelect": .bool(false),
            "options": .array([
                .object(["label": .string("React"), "description": .string("Component library")]),
                .object(["label": .string("Vue"), "description": .string("")]),
            ]),
        ]),
        .object([
            "question": .string("Which sections?"),
            "multiSelect": .bool(true),
            "options": .array([
                .object(["label": .string("Intro")]),
                .object(["label": .string("Body")]),
                .object(["label": .string("Outro")]),
            ]),
        ]),
    ]),
])

@Suite struct QuestionTests {
    @Test func parsesAskUserQuestion() throws {
        let questions = try #require(AgentQuestion.parse(toolName: "AskUserQuestion", input: input))
        #expect(questions.count == 2)
        #expect(questions[0].question == "Which framework?")
        #expect(questions[0].header == "Framework")
        #expect(questions[0].options.map(\.label) == ["React", "Vue"])
        #expect(questions[0].options[0].description == "Component library")
        #expect(questions[0].options[1].description == nil)
        #expect(questions[0].multiSelect == false)
        #expect(questions[1].multiSelect == true)
    }

    @Test func otherToolsAndBrokenInputAreNotQuestions() {
        #expect(AgentQuestion.parse(toolName: "Bash", input: input) == nil)
        #expect(AgentQuestion.parse(toolName: "AskUserQuestion", input: .object([:])) == nil)
        let noOptions: JSONValue = .object(["questions": .array([.object(["question": .string("Q?"),
                                                                           "options": .array([])])])])
        #expect(AgentQuestion.parse(toolName: "AskUserQuestion", input: noOptions) == nil)
    }

    @Test func multiSelectAnswerKeepsOptionOrder() throws {
        let q = try #require(AgentQuestion.parse(toolName: "AskUserQuestion", input: input))[1]
        #expect(q.answer(choosing: ["Outro", "Intro"]) == "Intro, Outro")
        #expect(q.answer(choosing: []) == nil)
        #expect(q.answer(choosing: ["Nope"]) == nil)
    }

    @Test func answeredInputKeepsQuestionsAndAddsAnswers() throws {
        let answered = try #require(AgentQuestion.answeredInput(input, answers: ["Which framework?": "React"]))
        #expect(answered["questions"] == input["questions"])
        #expect(answered["answers"] == .object(["Which framework?": .string("React")]))
        #expect(AgentQuestion.answeredInput(input, answers: [:]) == nil)
    }

    @Test func requestPresentationMarksQuestions() {
        let request = ApprovalRequest(id: "r", toolName: "AskUserQuestion", toolInput: input,
                                      receivedAt: Date(), actionable: true)
        let p = RequestPresentation(request)
        #expect(p.questions?.count == 2)
        #expect(p.body == "Which framework?\nWhich sections?")
    }

    @Test func hookOutputCarriesUpdatedInputForClaudeOnly() throws {
        let updated = try #require(AgentQuestion.answeredInput(input, answers: ["Which framework?": "Vue"]))
        let claude = try #require(HookOutput.permissionRequest(agent: .claude, decision: .allow, message: nil,
                                                               updatedInput: updated))
        let parsed = BridgeCodec.parsePayload(Data(claude.utf8))
        let decision = parsed["hookSpecificOutput"]?["decision"]
        #expect(parsed["hookSpecificOutput"]?["hookEventName"] == .string("PermissionRequest"))
        #expect(decision?["behavior"] == .string("allow"))
        #expect(decision?["updatedInput"]?["answers"] == .object(["Which framework?": .string("Vue")]))
        #expect(decision?["updatedInput"]?["questions"] == input["questions"])

        let codex = try #require(HookOutput.permissionRequest(agent: .codex, decision: .allow, message: nil,
                                                              updatedInput: updated))
        #expect(!codex.contains("updatedInput"))
    }

    @Test func replyRoundTripsAnswersAndOldRepliesStillDecode() throws {
        let reply = BridgeReply(id: "r", decision: .allow, answers: ["Q?": "A"])
        let line = try BridgeCodec.encodeLine(reply)
        #expect(try BridgeCodec.decode(BridgeReply.self, from: line) == reply)
        let old = try BridgeCodec.decode(BridgeReply.self, from: Data(#"{"id":"r","decision":"allow"}"#.utf8))
        #expect(old.answers == nil)
    }

    @Test func reducerPassesAnswersOnAllowOnly() {
        let env = SessionEnvironment { _ in true }
        var state = SessionsState()
        let ask = BridgeRequest(id: "q1", agent: "claude", event: "PermissionRequest", blocking: true,
                                payload: .object(["session_id": .string("s"), "tool_name": .string("AskUserQuestion"),
                                                  "tool_input": input]),
                                env: ["ppid": "1234"])
        let now = Date()
        state = SessionReducer.reduce(state, .hook(ask), now: now, env: env).0
        let (_, effects) = SessionReducer.reduce(state, .answered(requestID: "q1", decision: .allow, message: nil,
                                                                  answers: ["Which framework?": "React"]),
                                                 now: now, env: env)
        #expect(effects == [.reply(requestID: "q1", decision: .allow, message: nil,
                                   answers: ["Which framework?": "React"])])
        let (_, denied) = SessionReducer.reduce(state, .answered(requestID: "q1", decision: .deny, message: "no",
                                                                 answers: ["Which framework?": "React"]),
                                                now: now, env: env)
        #expect(denied == [.reply(requestID: "q1", decision: .deny, message: "no", answers: nil)])
    }

    @Test func parsesPlans() {
        let input: JSONValue = .object(["plan": .string("  # Plan\n- step one\n"), "planFilePath": .string("/tmp/p.md")])
        #expect(AgentPlan.parse(toolName: "ExitPlanMode", input: input) == "# Plan\n- step one")
        #expect(AgentPlan.parse(toolName: "ExitPlanMode", input: .object(["plan": .string("  ")])) == nil)
        #expect(AgentPlan.parse(toolName: "Bash", input: input) == nil)
        let p = RequestPresentation(ApprovalRequest(id: "p", toolName: "ExitPlanMode", toolInput: input,
                                                    receivedAt: Date(), actionable: true))
        #expect(p.plan == "# Plan\n- step one")
        #expect(p.questions == nil)
        #expect(SessionState.waiting(ApprovalRequest(id: "p", toolName: "ExitPlanMode", toolInput: input,
                                                     receivedAt: Date(), actionable: true)).label
                == "Waiting for plan approval")
    }
}
