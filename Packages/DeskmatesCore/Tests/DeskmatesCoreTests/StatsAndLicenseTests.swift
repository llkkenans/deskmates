import Foundation
import Testing
@testable import DeskmatesCore

/// Reducer + stats tracker driven together with a fake clock.
private struct StatsHarness {
    var state = SessionsState()
    var tracker: StatsTracker
    var now: Date
    let env = SessionEnvironment { _ in true }
    let calendar: Calendar

    init(start: Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        calendar = cal
        now = start
        tracker = StatsTracker(calendar: cal)
    }

    mutating func send(_ input: SessionInput) {
        let (next, _) = SessionReducer.reduce(state, input, now: now, env: env)
        tracker.observe(old: state, new: next, now: now)
        state = next
    }

    @discardableResult
    mutating func hook(_ event: String, session: String = "s1", agent: String = "claude",
                       extra: [String: JSONValue] = [:]) -> String {
        let id = UUID().uuidString
        var payload: [String: JSONValue] = ["session_id": .string(session), "hook_event_name": .string(event)]
        payload.merge(extra) { _, new in new }
        send(.hook(BridgeRequest(id: id, agent: agent, event: event, blocking: HookEvents.isBlocking(event),
                                 payload: .object(payload), env: [:])))
        return id
    }

    mutating func wait(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

    func day(_ date: Date? = nil) -> String { StatsDay.key(for: date ?? now, calendar: calendar) }
}

private let bashLS: [String: JSONValue] = ["tool_name": .string("Bash"), "tool_input": .object(["command": .string("ls")])]
private let noon = Date(timeIntervalSince1970: 1_796_040_000) // 2026-12-01 12:00 UTC

@Suite struct StatsTrackerTests {
    @Test func countsWorkingThinkingAndWaiting() {
        var h = StatsHarness(start: noon)
        h.hook("SessionStart")
        h.hook("UserPromptSubmit")              // thinking
        h.wait(10)
        h.hook("PreToolUse", extra: bashLS)     // working
        h.wait(30)
        let request = h.hook("PermissionRequest", extra: bashLS) // waiting for me
        h.wait(25)
        h.send(.answered(requestID: request, decision: .allow, message: nil))
        h.tracker.recordDecision(agent: .claude, decision: .allow, now: h.now)
        h.hook("PostToolUse", extra: bashLS)
        h.wait(5)
        h.hook("Stop")

        let stats = h.tracker.snapshot(day: h.day(), now: h.now)[.claude]!
        #expect(stats.sessions == 1)
        #expect(stats.thinkingSeconds == 10 + 5) // after PostToolUse the reducer goes back to thinking
        #expect(stats.workingSeconds == 30)
        #expect(stats.waitingForMeSeconds == 25)
        #expect(stats.longestWaitSeconds == 25)
        #expect(stats.approvalsAllowed == 1)
        #expect(stats.approvalsDenied == 0)
    }

    @Test func snapshotIncludesRunningIntervalWithoutChangingState() {
        var h = StatsHarness(start: noon)
        h.hook("SessionStart")
        h.hook("PreToolUse", extra: bashLS)
        h.wait(42)
        #expect(h.tracker.snapshot(day: h.day(), now: h.now)[.claude]?.workingSeconds == 42)
        h.wait(8)
        #expect(h.tracker.snapshot(day: h.day(), now: h.now)[.claude]?.workingSeconds == 50)
    }

    @Test func splitsIntervalsAtMidnight() {
        let lateEvening = Date(timeIntervalSince1970: 1_796_083_200 - 60) // 23:59 UTC on 2026-12-01
        var h = StatsHarness(start: lateEvening)
        h.hook("SessionStart")
        h.hook("PreToolUse", extra: bashLS)
        let first = h.day()
        h.wait(180)
        h.hook("PostToolUse", extra: bashLS)
        let second = h.day()
        #expect(first != second)
        #expect(h.tracker.days[first]?[.claude]?.workingSeconds == 60)
        #expect(h.tracker.days[second]?[.claude]?.workingSeconds == 120)
    }

    @Test func separatesAgentsAndCountsSessions() {
        var h = StatsHarness(start: noon)
        h.hook("SessionStart", session: "a")
        h.hook("SessionStart", session: "b")
        h.hook("SessionStart", session: "c", agent: "codex")
        h.tracker.recordDecision(agent: .codex, decision: .deny, now: h.now)
        h.tracker.recordDecision(agent: .codex, decision: .none, now: h.now)
        let today = h.tracker.snapshot(day: h.day(), now: h.now)
        #expect(today[.claude]?.sessions == 2)
        #expect(today[.codex]?.sessions == 1)
        #expect(today[.codex]?.approvalsDenied == 1)
        #expect(today[.codex]?.approvalsAllowed == 0)
    }

    @Test func longestWaitKeepsMaximum() {
        var h = StatsHarness(start: noon)
        h.hook("SessionStart")
        let a = h.hook("PermissionRequest", extra: bashLS)
        h.wait(40)
        h.send(.answered(requestID: a, decision: .deny, message: nil))
        let b = h.hook("PermissionRequest", extra: bashLS)
        h.wait(15)
        h.send(.answered(requestID: b, decision: .allow, message: nil))
        let stats = h.tracker.snapshot(day: h.day(), now: h.now)[.claude]!
        #expect(stats.waitingForMeSeconds == 55)
        #expect(stats.longestWaitSeconds == 40)
    }

    @Test func dirtyDaysAndDurationText() {
        var h = StatsHarness(start: noon)
        h.hook("SessionStart")
        #expect(h.tracker.takeDirty() == [h.day()])
        #expect(h.tracker.takeDirty().isEmpty)
        #expect(DurationText.short(42) == "42s")
        #expect(DurationText.short(125) == "2m")
        #expect(DurationText.short(3_900) == "1h 05m")
    }
}

// MARK: - License

@Suite struct LicensePolicyTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let day: TimeInterval = 86_400

    @Test func trialThenFree() {
        #expect(LicensePolicy.entitlement(firstLaunch: start, record: nil, now: start.addingTimeInterval(day))
            == .trial(remaining: day))
        #expect(LicensePolicy.entitlement(firstLaunch: start, record: nil, now: start.addingTimeInterval(2 * day)) == .free)
        #expect(!Features(.free).approvals)
        #expect(!Features(.free).multipleSessions)
        #expect(Features(.trial(remaining: 1)).hotkeys)
        #expect(Features(.pro).characterSelection)
    }

    @Test func proWithinOfflineGrace() {
        let validated = start.addingTimeInterval(5 * day)
        let record = LicenseRecord(key: "K", activationID: "A", lastValidatedAt: validated, lastCheckedAt: validated)
        #expect(LicensePolicy.entitlement(firstLaunch: start, record: record, now: validated.addingTimeInterval(13 * day)) == .pro)
        #expect(LicensePolicy.entitlement(firstLaunch: start, record: record, now: validated.addingTimeInterval(15 * day)) == .free)
        #expect(LicensePolicy.nextChange(firstLaunch: start, record: record, now: validated)
            == validated.addingTimeInterval(14 * day))
    }

    @Test func rejectedKeyFallsBackToFree() {
        let now = start.addingTimeInterval(3 * day)
        var record = LicenseRecord(key: "K", activationID: "A", lastValidatedAt: now, lastCheckedAt: now)
        record = LicensePolicy.apply(.invalid("gone"), to: record, now: now)
        #expect(record.rejected)
        #expect(LicensePolicy.entitlement(firstLaunch: start, record: record, now: now) == .free)
        #expect(!LicensePolicy.needsValidation(record, now: now.addingTimeInterval(2 * day)))
    }

    @Test func unreachableKeepsGraceAndValidatesOncePerDay() {
        let checked = start.addingTimeInterval(3 * day)
        let record = LicenseRecord(key: "K", activationID: "A", lastValidatedAt: start, lastCheckedAt: start)
        #expect(LicensePolicy.needsValidation(record, now: checked))
        let after = LicensePolicy.apply(.unreachable("offline"), to: record, now: checked)
        #expect(after.lastValidatedAt == start)
        #expect(after.lastCheckedAt == checked)
        #expect(!LicensePolicy.needsValidation(after, now: checked.addingTimeInterval(3_600)))
        #expect(LicensePolicy.needsValidation(after, now: checked.addingTimeInterval(day)))
        #expect(!LicensePolicy.needsValidation(nil, now: checked))
        #expect(LicensePolicy.apply(.valid, to: after, now: checked).lastValidatedAt == checked)
    }
}

/// Records requests and answers with canned responses.
private final class MockTransport: HTTPTransport, @unchecked Sendable {
    var responses: [(Int, String)]
    var error: Error?
    private(set) var requests: [(url: URL, body: [String: String], headers: [String: String])] = []

    init(_ responses: [(Int, String)]) { self.responses = responses }

    func post(_ url: URL, json: Data, headers: [String: String]) async throws -> (status: Int, body: Data) {
        let body = (try JSONSerialization.jsonObject(with: json) as? [String: String]) ?? [:]
        requests.append((url, body, headers))
        if let error { throw error }
        let (status, text) = responses.removeFirst()
        return (status, Data(text.utf8))
    }
}

@Suite struct PolarLicenseServiceTests {
    let org = "11111111-2222-3333-4444-555555555555"

    fileprivate func service(_ transport: MockTransport, benefit: String? = nil) -> PolarLicenseService {
        PolarLicenseService(baseURL: PolarLicenseService.sandboxURL, organizationID: org, benefitID: benefit, transport: transport)
    }

    @Test func activateSendsKeyOrgAndLabel() async throws {
        let transport = MockTransport([(200, #"{"id":"act-1","label":"Mac"}"#)])
        let id = try await service(transport).activate(key: "KEY", label: "Kenan's Mac")
        #expect(id == "act-1")
        let request = try #require(transport.requests.first)
        #expect(request.url.absoluteString == "https://sandbox-api.polar.sh/v1/customer-portal/license-keys/activate")
        #expect(request.body == ["key": "KEY", "organization_id": org, "label": "Kenan's Mac"])
        #expect(request.headers["Authorization"] == nil)
    }

    @Test func activateMapsErrors() async {
        await #expect(throws: LicenseError.invalidKey) {
            try await service(MockTransport([(404, #"{"error":"ResourceNotFound","detail":"nope"}"#)])).activate(key: "K", label: "L")
        }
        await #expect(throws: LicenseError.notPermitted("License key activation limit reached")) {
            try await service(MockTransport([(403, #"{"error":"NotPermitted","detail":"License key activation limit reached"}"#)]))
                .activate(key: "K", label: "L")
        }
        let offline = MockTransport([])
        offline.error = URLError(.notConnectedToInternet)
        await #expect(throws: LicenseError.self) { try await service(offline).activate(key: "K", label: "L") }
    }

    @Test func validateMapsStatus() async {
        let transport = MockTransport([(200, "{}"), (404, #"{"detail":"gone"}"#), (500, "")])
        let s = service(transport, benefit: "b-1")
        #expect(await s.validate(key: "K", activationID: "A") == .valid)
        #expect(await s.validate(key: "K", activationID: "A") == .invalid("gone"))
        #expect(await s.validate(key: "K", activationID: "A") == .unreachable("HTTP 500"))
        #expect(transport.requests[0].body == ["key": "K", "organization_id": org, "activation_id": "A", "benefit_id": "b-1"])
        #expect(transport.requests[0].url.lastPathComponent == "validate")
    }

    @Test func deactivateAccepts204And404() async throws {
        let transport = MockTransport([(204, ""), (404, "")])
        try await service(transport).deactivate(key: "K", activationID: "A")
        try await service(transport).deactivate(key: "K", activationID: "A")
        #expect(transport.requests[0].body == ["key": "K", "organization_id": org, "activation_id": "A"])
    }

    @Test func placeholderOrganizationIsNotConfigured() async {
        let s = PolarLicenseService(baseURL: PolarLicenseService.productionURL,
                                    organizationID: "00000000-0000-0000-0000-000000000000", benefitID: nil,
                                    transport: MockTransport([]))
        await #expect(throws: LicenseError.notConfigured) { try await s.activate(key: "K", label: "L") }
    }
}
