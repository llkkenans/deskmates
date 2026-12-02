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
            Tile(title: String(localized: "Agent time", bundle: .main), value: DurationText.short(total.agentSeconds),
                 caption: String(localized: "working + thinking", bundle: .main)),
            Tile(title: String(localized: "Agents waited for me", bundle: .main), value: DurationText.short(total.waitingForMeSeconds),
                 caption: total.sessions == 1 ? String(localized: "across 1 session", bundle: .main) : String(localized: "across \(total.sessions) sessions", bundle: .main)),
            Tile(title: String(localized: "Approvals", bundle: .main), value: "\(approvals)",
                 caption: String(localized: "\(total.approvalsAllowed) allowed · \(total.approvalsDenied) denied", bundle: .main)),
            Tile(title: String(localized: "Longest wait", bundle: .main), value: DurationText.short(total.longestWaitSeconds),
                 caption: String(localized: "one request, start to answer", bundle: .main)),
        ]
        let active = Deskmates.Agent.allCases.filter { stats[$0].map { !$0.isEmpty } ?? false }
        agents = active.isEmpty ? Deskmates.Agent.allCases : active
    }

    /// File name such as "Deskmates Recap 2026-12-02.png".
    public static func fileName(day: String) -> String { "Deskmates Recap \(day).png" }
}
