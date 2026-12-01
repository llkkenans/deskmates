import Foundation

/// The numbers on the daily recap card, already turned into text.
public struct RecapSummary: Equatable, Sendable {
    public struct Tile: Equatable, Sendable {
        public var title: String
        public var value: String
        public var caption: String
    }

    public var tiles: [Tile]
    /// Agents that did something today, in a stable order (all agents when nobody did).
    public var agents: [Deskmates.Agent]
    public var total: DayStats

    public init(stats: [Deskmates.Agent: DayStats]) {
        let total = stats.values.reduce(DayStats(), +)
        self.total = total
        let approvals = total.approvalsAllowed + total.approvalsDenied
        tiles = [
            Tile(title: "Agent time", value: DurationText.short(total.agentSeconds),
                 caption: "working + thinking"),
            Tile(title: "Agents waited for me", value: DurationText.short(total.waitingForMeSeconds),
                 caption: total.sessions == 1 ? "across 1 session" : "across \(total.sessions) sessions"),
            Tile(title: "Approvals", value: "\(approvals)",
                 caption: "\(total.approvalsAllowed) allowed · \(total.approvalsDenied) denied"),
            Tile(title: "Longest wait", value: DurationText.short(total.longestWaitSeconds),
                 caption: "one request, start to answer"),
        ]
        let active = Deskmates.Agent.allCases.filter { stats[$0].map { !$0.isEmpty } ?? false }
        agents = active.isEmpty ? Deskmates.Agent.allCases : active
    }

    /// File name such as "Deskmates Recap 2026-12-02.png".
    public static func fileName(day: String) -> String { "Deskmates Recap \(day).png" }
}
