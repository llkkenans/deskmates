import DeskmatesCore
import Foundation
import Observation
import os
import SystemConfiguration

/// Trial / Free / Pro state. Talks to the license service only when I activate or deactivate,
/// and at most once per 24 h at launch to re-validate.
@MainActor
@Observable
final class LicenseController {
    private(set) var entitlement: Entitlement = .free
    private(set) var record: LicenseRecord?
    private(set) var busy = false
    /// Last error or confirmation shown in Settings.
    var message: String?

    let firstLaunch: Date
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let service: LicenseService
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private let log = Logger(subsystem: Deskmates.logSubsystem, category: "license")

    init(service: LicenseService = LicenseConfig.makeService(),
         paths: DeskmatesPaths = DeskmatesPaths(),
         clock: @escaping () -> Date = Date.init) {
        self.service = service
        self.clock = clock
        fileURL = paths.supportDirectory.appendingPathComponent("license.json")
        firstLaunch = TrialClock.firstLaunch(now: clock())
        record = Self.load(fileURL)
        recompute()
    }

    var features: Features { Features(entitlement) }

    /// Call once at launch.
    func start() {
        if LicensePolicy.needsValidation(record, now: clock()) {
            Task { await validate() }
        }
    }

    func activate(key raw: String) async {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let activationID = try await service.activate(key: key, label: Self.macName)
            let now = clock()
            record = LicenseRecord(key: key, activationID: activationID, lastValidatedAt: now, lastCheckedAt: now)
            message = String(localized: "Activated. Thank you!")
            log.info("license activated")
            persist()
            recompute()
        } catch {
            message = String(describing: error)
            log.info("activation failed: \(String(describing: error), privacy: .public)")
        }
    }

    func deactivate() async {
        guard let record, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if !record.rejected {
                try await service.deactivate(key: record.key, activationID: record.activationID)
            }
            self.record = nil
            message = String(localized: "This Mac was deactivated. You can use the key on another Mac.")
            log.info("license deactivated")
            persist()
            recompute()
        } catch {
            message = String(describing: error)
        }
    }

    // MARK: -

    private func validate() async {
        guard let current = record else { return }
        let result = await service.validate(key: current.key, activationID: current.activationID)
        // Ignore if the record changed meanwhile (deactivated or re-activated).
        guard record?.activationID == current.activationID else { return }
        record = LicensePolicy.apply(result, to: current, now: clock())
        switch result {
        case .valid: log.info("license valid")
        case .invalid(let detail):
            message = detail.isEmpty ? String(localized: "The license server no longer accepts this key.") : String(localized: "The license server no longer accepts this key (\(detail)).")
            log.info("license rejected")
        case .unreachable(let detail):
            log.info("license server unreachable: \(detail, privacy: .public); offline grace applies")
        }
        persist()
        recompute()
    }

    private func recompute() {
        let now = clock()
        var next = LicensePolicy.entitlement(firstLaunch: firstLaunch, record: record, now: now)
        #if DEBUG
        // Manual gating tests: defaults write app.deskmates.Deskmates license.debugEntitlement free|pro|trial
        switch UserDefaults.standard.string(forKey: "license.debugEntitlement") {
        case "free": next = .free
        case "pro": next = .pro
        case "trial": next = .trial(remaining: 3_600)
        default: break
        }
        #endif
        let changed = next != entitlement
        entitlement = next
        armTimer(now: now)
        if changed { onChange?() }
    }

    /// One-shot timer for the trial end or the end of the offline grace period.
    private func armTimer(now: Date) {
        timer?.cancel()
        timer = nil
        guard let wake = LicensePolicy.nextChange(firstLaunch: firstLaunch, record: record, now: now) else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + max(1, wake.timeIntervalSince(now)), leeway: .seconds(5))
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.recompute() } }
        source.resume()
        timer = source
    }

    private func persist() {
        do {
            if let record {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(record).write(to: fileURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: fileURL)
            }
        } catch {
            log.error("could not save license: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func load(_ url: URL) -> LicenseRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LicenseRecord.self, from: data)
    }

    /// Activation label shown in the Polar customer portal.
    static var macName: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }
}

extension Entitlement {
    var summary: String {
        switch self {
        case .pro: return "Pro"
        case .free: return String(localized: "Free Mode")
        case .trial(let remaining):
            let hours = Int((remaining / 3_600).rounded(.up))
            return hours > 24 ? String(localized: "Trial · \(hours / 24) d \(hours % 24) h left")
                              : String(localized: "Trial · \(hours) h left")
        }
    }
}
