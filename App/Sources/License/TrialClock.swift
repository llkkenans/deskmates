import DeskmatesCore
import Foundation

/// First launch date for the 2-day trial, kept in two places (UserDefaults and a small file in
/// Application Support); the earlier of the two wins.
///
/// Not in the Keychain on purpose: an ad-hoc signed app gets a new code signature with every
/// build and update, and macOS then asks "Deskmates wants to use your confidential
/// information" before it can read its own item. Tested on 2026-12-01: even with
/// `LAContext.interactionNotAllowed` and an "any app" access list the read still stalled for a
/// dialog. A trial date is not worth a password prompt.
enum TrialClock {
    private static let defaultsKey = "trial.firstLaunch"

    static func firstLaunch(now: Date = Date(), paths: DeskmatesPaths = DeskmatesPaths()) -> Date {
        let file = paths.supportDirectory.appendingPathComponent(".trial")
        let stored = (try? String(contentsOf: file, encoding: .utf8))
            .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .map { Date(timeIntervalSince1970: $0) }
        let defaults = UserDefaults.standard.object(forKey: defaultsKey) as? Date
        let earliest = [stored, defaults, now].compactMap { $0 }.min() ?? now
        if stored != earliest {
            try? FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
            try? String(earliest.timeIntervalSince1970).write(to: file, atomically: true, encoding: .utf8)
        }
        if defaults != earliest { UserDefaults.standard.set(earliest, forKey: defaultsKey) }
        return earliest
    }
}
