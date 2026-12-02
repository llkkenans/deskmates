import DeskmatesCore
import Foundation
import Observation
import os
import Security

/// Keeps the Claude plan's usage (5-hour and weekly limits) for the island.
///
/// Two sources, newest wins:
/// - the status line helper (terminal Claude Code), pushed on every reply, silent;
/// - the account usage endpoint, read with Claude Code's sign-in from the login Keychain.
///   macOS asks the user once before Deskmates may read that Keychain item.
@MainActor
@Observable
final class UsageMonitor {
    enum AccountStatus: Equatable {
        case off, idle, ok, denied, signedOut, failed
    }

    private(set) var limits: UsageLimits? {
        didSet { if limits != oldValue { onChange?() } }
    }
    /// Called when the numbers change, and on every tick so a passed reset time drops out.
    @ObservationIgnored var onChange: (() -> Void)?
    private(set) var accountStatus: AccountStatus = .idle

    static let enabledKey = "usage.account.enabled"

    var accountEnabled: Bool {
        get {
            access(keyPath: \.accountEnabled)
            return UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.accountEnabled) { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
            accountStatus = newValue ? .idle : .off
            if newValue { refreshNow() }
        }
    }

    @ObservationIgnored private let log = Logger(subsystem: Deskmates.logSubsystem, category: "usage")
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastFetch: Date?
    @ObservationIgnored private var activitySinceFetch = true
    @ObservationIgnored private var fetching = false

    nonisolated static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// While Claude works, refresh at most this often.
    static let activeInterval: TimeInterval = 120
    /// When nothing happens, still refresh now and then so a reset shows up.
    static let quietInterval: TimeInterval = 15 * 60

    func start() {
        if !accountEnabled { accountStatus = .off }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    /// A Claude hook arrived: the numbers have probably moved.
    func noteActivity() { activitySinceFetch = true }

    /// What the island shows: windows whose reset passed are dropped.
    func current(at now: Date = Date()) -> UsageLimits? { limits?.current(at: now) }

    func ingestStatusLine(_ payload: JSONValue) {
        guard let new = UsageLimits.fromStatusLine(payload, now: Date()) else { return }
        limits = new
    }

    /// After a refusal or an error, from Settings.
    func retry() {
        accountStatus = .idle
        refreshNow()
    }

    func refreshNow() {
        lastFetch = nil
        activitySinceFetch = true
        tick()
    }

    private func tick() {
        onChange?()
        guard accountEnabled, accountStatus != .denied, !fetching else { return }
        let now = Date()
        if let last = lastFetch {
            let wait = activitySinceFetch ? Self.activeInterval : Self.quietInterval
            guard now.timeIntervalSince(last) >= wait else { return }
        }
        // A fresh status line push makes a fetch pointless.
        if let limits, limits.source == .statusLine, now.timeIntervalSince(limits.fetchedAt) < Self.activeInterval {
            lastFetch = now
            activitySinceFetch = false
            return
        }
        fetching = true
        lastFetch = now
        activitySinceFetch = false
        Task {
            let result = await Self.fetchAccountUsage()
            fetching = false
            apply(result)
        }
    }

    private enum FetchResult {
        case limits(UsageLimits?)
        case denied, signedOut, failed(String)
    }

    private func apply(_ result: FetchResult) {
        switch result {
        case .limits(let new):
            accountStatus = .ok
            // Keep a newer status line push.
            if let new, limits == nil || limits!.fetchedAt <= new.fetchedAt { limits = new }
            log.info("account usage 5h=\(new?.fiveHour?.usedPercent ?? -1, privacy: .public) 7d=\(new?.sevenDay?.usedPercent ?? -1, privacy: .public)")
        case .denied:
            accountStatus = .denied
            log.info("keychain access denied; account usage paused")
        case .signedOut:
            accountStatus = .signedOut
            log.info("no usable Claude sign-in")
        case .failed(let reason):
            accountStatus = .failed
            log.error("account usage failed: \(reason, privacy: .public)")
        }
    }

    // MARK: Fetch (off the main actor)

    private nonisolated static func fetchAccountUsage() async -> FetchResult {
        let credentials: ClaudeCredentials
        switch readCredentials() {
        case .success(let c): credentials = c
        case .failure(let failure): return failure.result
        }
        guard credentials.isUsable(at: Date()) else {
            let expired = credentials.expiresAt.map { ISO8601DateFormatter().string(from: $0) } ?? "?"
            Logger(subsystem: Deskmates.logSubsystem, category: "usage").info("sign-in expired at \(expired, privacy: .public)")
            return .signedOut
        }

        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Deskmates", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200:
                let json = BridgeCodec.parsePayload(data)
                if case .object(let fields) = json {
                    Logger(subsystem: Deskmates.logSubsystem, category: "usage")
                        .debug("usage keys: \(fields.keys.sorted().joined(separator: ","), privacy: .public)")
                }
                return .limits(UsageLimits.fromAccountUsage(json, now: Date()))
            case 401, 403: return .signedOut
            default: return .failed("HTTP \(status)")
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private struct KeychainFailure: Error {
        let result: FetchResult
    }

    private nonisolated static func readCredentials() -> Result<ClaudeCredentials, KeychainFailure> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ClaudeCredentials.keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let credentials = ClaudeCredentials.parse(data) else {
                Logger(subsystem: Deskmates.logSubsystem, category: "usage").info("keychain item has no access token")
                return .failure(KeychainFailure(result: .signedOut))
            }
            return .success(credentials)
        case errSecItemNotFound:
            Logger(subsystem: Deskmates.logSubsystem, category: "usage").info("no Claude Code keychain item")
            return .failure(KeychainFailure(result: .signedOut))
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            return .failure(KeychainFailure(result: .denied))
        default:
            return .failure(KeychainFailure(result: .failed("keychain status \(status)")))
        }
    }
}
