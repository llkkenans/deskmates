import Testing
@testable import DeskmatesCore

@Suite struct RecapTests {
    @Test func addsUpAgentsIntoFourTiles() {
        var claude = DayStats()
        claude.workingSeconds = 3_000
        claude.thinkingSeconds = 900
        claude.waitingForMeSeconds = 120
        claude.longestWaitSeconds = 90
        claude.approvalsAllowed = 3
        claude.sessions = 2
        var codex = DayStats()
        codex.workingSeconds = 300
        codex.waitingForMeSeconds = 60
        codex.longestWaitSeconds = 60
        codex.approvalsDenied = 1
        codex.sessions = 1

        let recap = RecapSummary(stats: [.claude: claude, .codex: codex])
        #expect(recap.tiles.map(\.value) == ["1h 10m", "3m", "4", "1m"])
        #expect(recap.tiles[1].caption == "across 3 sessions")
        #expect(recap.tiles[2].caption == "3 allowed · 1 denied")
        #expect(recap.agents == [.claude, .codex])
    }

    @Test func quietDayShowsZerosAndBothAgents() {
        let recap = RecapSummary(stats: [:])
        #expect(recap.tiles.map(\.value) == ["0s", "0s", "0", "0s"])
        #expect(recap.agents == Deskmates.Agent.allCases)
    }

    @Test func onlyActiveAgentsAreShown() {
        var codex = DayStats()
        codex.workingSeconds = 10
        #expect(RecapSummary(stats: [.claude: DayStats(), .codex: codex]).agents == [.codex])
    }

    @Test func fileName() {
        #expect(RecapSummary.fileName(day: "2026-12-02") == "Deskmates Recap 2026-12-02.png")
    }
}
