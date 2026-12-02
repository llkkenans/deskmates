import Foundation

/// One agent's numbers for one calendar day. Nothing here ever leaves the Mac.
public struct DayStats: Codable, Sendable, Equatable {
    public var workingSeconds: Double = 0
    public var thinkingSeconds: Double = 0
    /// Time sessions spent waiting for me (from entering "waiting" until it ended).
    public var waitingForMeSeconds: Double = 0
    public var approvalsAllowed = 0
    public var approvalsDenied = 0
    public var sessions = 0
    public var longestWaitSeconds: Double = 0

    public init() {}

    public var agentSeconds: Double { workingSeconds + thinkingSeconds }
    public var isEmpty: Bool { self == DayStats() }

    public static func + (a: DayStats, b: DayStats) -> DayStats {
        var r = DayStats()
        r.workingSeconds = a.workingSeconds + b.workingSeconds
        r.thinkingSeconds = a.thinkingSeconds + b.thinkingSeconds
        r.waitingForMeSeconds = a.waitingForMeSeconds + b.waitingForMeSeconds
        r.approvalsAllowed = a.approvalsAllowed + b.approvalsAllowed
        r.approvalsDenied = a.approvalsDenied + b.approvalsDenied
        r.sessions = a.sessions + b.sessions
        r.longestWaitSeconds = max(a.longestWaitSeconds, b.longestWaitSeconds)
        return r
    }
}

/// Day key such as "2026-12-01" in the given calendar's time zone.
public enum StatsDay {
    public static func key(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Pure accumulator: watches session state changes and adds up time per agent per day.
/// Intervals that cross midnight are split between the two days.
public struct StatsTracker: Sendable {
    public typealias Days = [String: [Deskmates.Agent: DayStats]]

    enum Activity: Equatable { case working, thinking, waiting }

    struct Open: Equatable {
        var activity: Activity
        var since: Date
    }

    public private(set) var days: Days
    /// Day keys changed since the last `takeDirty()`.
    public private(set) var dirty: Set<String> = []
    private var open: [SessionID: Open] = [:]
    private let calendar: Calendar

    public init(days: Days = [:], calendar: Calendar = .current) {
        self.days = days
        self.calendar = calendar
    }

    static func activity(of state: SessionState) -> Activity? {
        switch state {
        case .working: .working
        case .thinking: .thinking
        case .waiting: .waiting
        default: nil
        }
    }

    /// Feed every state change of the session store.
    public mutating func observe(old: SessionsState, new: SessionsState, now: Date) {
        let oldIDs = Set(old.sessions.map(\.id))
        for session in new.sessions where !oldIDs.contains(session.id) {
            modify(session.id.agent, day: key(now)) { $0.sessions += 1 }
        }
        var current: [SessionID: Activity] = [:]
        for session in new.sessions {
            if let activity = Self.activity(of: session.state) { current[session.id] = activity }
        }
        // Close intervals that ended or changed kind.
        for (id, interval) in open where current[id] != interval.activity {
            close(id, interval, at: now)
            open[id] = nil
        }
        for (id, activity) in current where open[id] == nil {
            open[id] = Open(activity: activity, since: now)
        }
    }

    /// An approval answered in Deskmates (allow or deny).
    public mutating func recordDecision(agent: Deskmates.Agent, decision: BridgeDecision, now: Date) {
        switch decision {
        case .allow: modify(agent, day: key(now)) { $0.approvalsAllowed += 1 }
        case .deny: modify(agent, day: key(now)) { $0.approvalsDenied += 1 }
        case .none: break
        }
    }

    /// Closes every open interval (e.g. on quit) so nothing is lost.
    public mutating func flush(now: Date) {
        for (id, interval) in open {
            close(id, interval, at: now)
            open[id] = Open(activity: interval.activity, since: now)
        }
    }

    /// Stored numbers for a day plus whatever is still running right now.
    public func snapshot(day: String, now: Date) -> [Deskmates.Agent: DayStats] {
        var copy = self
        copy.flushForSnapshot(now: now)
        return copy.days[day] ?? [:]
    }

    public mutating func takeDirty() -> Set<String> {
        defer { dirty.removeAll() }
        return dirty
    }

    /// Drops days other than the given ones from memory (they are already on disk).
    public mutating func keepOnly(_ keep: Set<String>) {
        days = days.filter { keep.contains($0.key) }
    }

    // MARK: -

    private mutating func flushForSnapshot(now: Date) {
        for (id, interval) in open { close(id, interval, at: now) }
        open.removeAll()
    }

    private func key(_ date: Date) -> String { StatsDay.key(for: date, calendar: calendar) }

    private mutating func close(_ id: SessionID, _ interval: Open, at end: Date) {
        guard end > interval.since else { return }
        var start = interval.since
        while start < end {
            let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? end
            let pieceEnd = min(end, nextMidnight)
            let seconds = pieceEnd.timeIntervalSince(start)
            modify(id.agent, day: key(start)) { stats in
                switch interval.activity {
                case .working: stats.workingSeconds += seconds
                case .thinking: stats.thinkingSeconds += seconds
                case .waiting: stats.waitingForMeSeconds += seconds
                }
            }
            start = pieceEnd
        }
        if interval.activity == .waiting {
            let total = end.timeIntervalSince(interval.since)
            modify(id.agent, day: key(end)) { $0.longestWaitSeconds = max($0.longestWaitSeconds, total) }
        }
    }

    private mutating func modify(_ agent: Deskmates.Agent, day: String, _ change: (inout DayStats) -> Void) {
        var stats = days[day]?[agent] ?? DayStats()
        change(&stats)
        days[day, default: [:]][agent] = stats
        dirty.insert(day)
    }
}

/// Compact duration text: "45s", "12m", "1h 05m".
public enum DurationText {
    public static func short(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return String(localized: "\(s)s", bundle: .main) }
        if s < 3600 { return String(localized: "\(s / 60)m", bundle: .main) }
        return String(format: String(localized: "%dh %02dm", bundle: .main), s / 3600, (s % 3600) / 60)
    }
}
