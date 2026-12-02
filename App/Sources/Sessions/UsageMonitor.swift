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

    private nonisolated static var log: Logger { Logger(subsystem: Deskmates.logSubsystem, category: "usage") }

    private nonisolated static func fetchAccountUsage() async -> FetchResult {
        var item: Data
        switch readItem() {
        case .success(let data): item = data
        case .failure(let failure): return failure.result
        }
        guard var credentials = ClaudeCredentials.parse(item) else {
            log.info("keychain item has no access token")
            return .signedOut
        }
        if !credentials.isUsable(at: Date()) {
            switch await refresh(item: item, credentials: credentials) {
            case .success(let fresh): (item, credentials) = fresh
            case .failure(let failure): return failure.result
            }
        }

        var result = await askUsage(credentials)
        // A token can be cut short on the server; one refresh and retry.
        if case .signedOut = result, case .success(let fresh) = await refresh(item: item, credentials: credentials) {
            result = await askUsage(fresh.credentials)
        }
        return result
    }

    private nonisolated static func askUsage(_ credentials: ClaudeCredentials) async -> FetchResult {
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
                    log.debug("usage keys: \(fields.keys.sorted().joined(separator: ","), privacy: .public)")
                }
                return .limits(UsageLimits.fromAccountUsage(json, now: Date()))
            case 401, 403: return .signedOut
            default: return .failed("HTTP \(status)")
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Renews the sign-in the way Claude Code does and saves it back, so Claude Code keeps
    /// working with the new tokens. Refuses to write if Claude Code changed the item meanwhile.
    private nonisolated static func refresh(item: Data, credentials: ClaudeCredentials) async
        -> Result<(item: Data, credentials: ClaudeCredentials), KeychainFailure> {
        guard let body = credentials.refreshBody() else {
            log.info("sign-in expired and there is no refresh token")
            return .failure(KeychainFailure(result: .signedOut))
        }
        var request = URLRequest(url: ClaudeCredentials.tokenURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Deskmates", forHTTPHeaderField: "User-Agent")
        let data: Data
        do {
            let (reply, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let error = (BridgeCodec.parsePayload(reply)["error"]?.stringValue) ?? "?"
                log.info("sign-in refresh refused: HTTP \(status, privacy: .public) \(error, privacy: .public)")
                return .failure(KeychainFailure(result: status == 400 || status == 401 ? .signedOut : .failed("refresh HTTP \(status)")))
            }
            data = reply
        } catch {
            return .failure(KeychainFailure(result: .failed(error.localizedDescription)))
        }
        guard let fresh = ClaudeCredentials.refreshedItem(item, response: data, now: Date()) else {
            log.error("sign-in refresh reply was not usable")
            return .failure(KeychainFailure(result: .failed("refresh reply")))
        }
        // Claude Code may have refreshed at the same moment: keep its tokens, not ours.
        if case .success(let latest) = readItem(), latest != item {
            log.info("Claude Code changed its sign-in meanwhile; not saving ours")
            return ClaudeCredentials.parse(latest).map { .success((latest, $0)) }
                ?? .failure(KeychainFailure(result: .signedOut))
        }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: fresh.item] as CFDictionary)
        guard status == errSecSuccess else {
            log.error("could not save the renewed sign-in: \(status, privacy: .public)")
            // The new tokens still work for this request.
            return .success(fresh)
        }
        let until = fresh.credentials.expiresAt.map { ISO8601DateFormatter().string(from: $0) } ?? "?"
        log.info("renewed Claude sign-in until \(until, privacy: .public)")
        return .success(fresh)
    }

    private struct KeychainFailure: Error {
        let result: FetchResult
    }

    private nonisolated static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: ClaudeCredentials.keychainService]
    }

    private nonisolated static func readItem() -> Result<Data, KeychainFailure> {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return .failure(KeychainFailure(result: .signedOut)) }
            return .success(data)
        case errSecItemNotFound:
            log.info("no Claude Code keychain item")
            return .failure(KeychainFailure(result: .signedOut))
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            return .failure(KeychainFailure(result: .denied))
        default:
            return .failure(KeychainFailure(result: .failed("keychain status \(status)")))
        }
    }
}
