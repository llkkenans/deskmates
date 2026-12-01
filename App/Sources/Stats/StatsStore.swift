import DeskmatesCore
import Foundation
import os

/// Keeps `StatsTracker` fed and writes one small JSON file per day to
/// `~/Library/Application Support/Deskmates/Stats/YYYY-MM-DD.json`. Nothing leaves the Mac.
@MainActor
final class StatsStore {
    private var tracker: StatsTracker
    private let directory: URL
    private let calendar = Calendar.current
    private let clock: () -> Date
    private var saveScheduled = false
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "stats")

    init(paths: DeskmatesPaths = DeskmatesPaths(), clock: @escaping () -> Date = Date.init) {
        directory = paths.supportDirectory.appendingPathComponent("Stats", isDirectory: true)
        self.clock = clock
        let today = StatsDay.key(for: clock(), calendar: calendar)
        var days: StatsTracker.Days = [:]
        if let stored = Self.read(directory.appendingPathComponent("\(today).json")) { days[today] = stored }
        tracker = StatsTracker(days: days, calendar: calendar)
    }

    func observe(old: SessionsState, new: SessionsState, now: Date) {
        tracker.observe(old: old, new: new, now: now)
        scheduleSave()
    }

    func record(agent: Deskmates.Agent, decision: BridgeDecision) {
        tracker.recordDecision(agent: agent, decision: decision, now: clock())
        scheduleSave()
    }

    /// Today's numbers including whatever is running right now.
    func today() -> [Deskmates.Agent: DayStats] {
        let now = clock()
        return tracker.snapshot(day: StatsDay.key(for: now, calendar: calendar), now: now)
    }

    /// On quit: close running intervals and write everything.
    func flush() {
        tracker.flush(now: clock())
        save()
    }

    // MARK: -

    /// Coalesces writes: at most one every few seconds, nothing when idle.
    private func scheduleSave() {
        guard !saveScheduled, !tracker.dirty.isEmpty else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            MainActor.assumeIsolated {
                self?.saveScheduled = false
                self?.save()
            }
        }
    }

    private func save() {
        let dirty = tracker.takeDirty()
        guard !dirty.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            for day in dirty {
                let byAgent = (tracker.days[day] ?? [:]).reduce(into: [String: DayStats]()) { $0[$1.key.rawValue] = $1.value }
                try encoder.encode(byAgent).write(to: directory.appendingPathComponent("\(day).json"), options: .atomic)
            }
        } catch {
            log.error("could not save stats: \(error.localizedDescription, privacy: .public)")
        }
        // Older days are on disk; keep memory small.
        let now = clock()
        let today = StatsDay.key(for: now, calendar: calendar)
        let yesterday = StatsDay.key(for: calendar.date(byAdding: .day, value: -1, to: now) ?? now, calendar: calendar)
        tracker.keepOnly([today, yesterday])
    }

    private static func read(_ url: URL) -> [Deskmates.Agent: DayStats]? {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: DayStats].self, from: data) else { return nil }
        return raw.reduce(into: [:]) { result, pair in
            if let agent = Deskmates.Agent(rawValue: pair.key) { result[agent] = pair.value }
        }
    }
}
