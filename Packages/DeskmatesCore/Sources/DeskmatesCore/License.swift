import Foundation

// MARK: - Entitlement

public enum Entitlement: Equatable, Sendable {
    case trial(remaining: TimeInterval)
    case pro
    case free

    public var isFullAccess: Bool {
        switch self {
        case .trial, .pro: true
        case .free: false
        }
    }
}

/// What a mode unlocks. Free: one session in the studio, notifications, stats.
public struct Features: Equatable, Sendable {
    public var multipleSessions: Bool
    public var approvals: Bool
    public var hotkeys: Bool
    public var characterSelection: Bool
    public var recapWithoutWatermark: Bool

    public init(_ entitlement: Entitlement) {
        let full = entitlement.isFullAccess
        multipleSessions = full
        approvals = full
        hotkeys = full
        characterSelection = full
        recapWithoutWatermark = full
    }
}

/// What Deskmates remembers about an activated key (stored locally, never a secret of ours).
public struct LicenseRecord: Codable, Sendable, Equatable {
    public var key: String
    public var activationID: String
    /// Last time the server said the key is valid.
    public var lastValidatedAt: Date?
    /// Last time we tried (success or not), for the once-per-24 h rule.
    public var lastCheckedAt: Date?
    /// The server said 404: the key or activation is no longer valid.
    public var rejected: Bool

    public init(key: String, activationID: String, lastValidatedAt: Date? = nil,
                lastCheckedAt: Date? = nil, rejected: Bool = false) {
        self.key = key
        self.activationID = activationID
        self.lastValidatedAt = lastValidatedAt
        self.lastCheckedAt = lastCheckedAt
        self.rejected = rejected
    }

    /// "XXXX-…-1234" for display.
    public var maskedKey: String {
        key.count <= 8 ? key : String(key.prefix(4)) + "…" + String(key.suffix(4))
    }
}

public enum LicensePolicy {
    public static let trialLength: TimeInterval = 2 * 86_400
    public static let offlineGrace: TimeInterval = 14 * 86_400
    public static let revalidateEvery: TimeInterval = 86_400

    public static func entitlement(firstLaunch: Date, record: LicenseRecord?, now: Date) -> Entitlement {
        if let record, !record.rejected, let last = record.lastValidatedAt,
           now.timeIntervalSince(last) <= offlineGrace {
            return .pro
        }
        let used = now.timeIntervalSince(firstLaunch)
        if used < trialLength { return .trial(remaining: trialLength - max(0, used)) }
        return .free
    }

    /// At launch: validate at most once per 24 h.
    public static func needsValidation(_ record: LicenseRecord?, now: Date) -> Bool {
        guard let record, !record.rejected else { return false }
        guard let checked = record.lastCheckedAt else { return true }
        return now.timeIntervalSince(checked) >= revalidateEvery || now < checked
    }

    /// When the entitlement can next change on its own (trial end or grace end).
    public static func nextChange(firstLaunch: Date, record: LicenseRecord?, now: Date) -> Date? {
        var candidates: [Date] = []
        let trialEnd = firstLaunch.addingTimeInterval(trialLength)
        if trialEnd > now { candidates.append(trialEnd) }
        if let record, !record.rejected, let last = record.lastValidatedAt {
            let graceEnd = last.addingTimeInterval(offlineGrace)
            if graceEnd > now { candidates.append(graceEnd) }
        }
        return candidates.min()
    }

    /// Applies a validation result to the stored record.
    public static func apply(_ result: LicenseCheckResult, to record: LicenseRecord, now: Date) -> LicenseRecord {
        var r = record
        r.lastCheckedAt = now
        switch result {
        case .valid:
            r.lastValidatedAt = now
            r.rejected = false
        case .invalid:
            r.rejected = true
        case .unreachable:
            break // keep the grace period running from the last success
        }
        return r
    }
}

// MARK: - Service

public enum LicenseCheckResult: Equatable, Sendable {
    case valid
    case invalid(String)
    case unreachable(String)
}

public enum LicenseError: Error, Equatable, Sendable, CustomStringConvertible {
    case notConfigured
    case invalidKey
    case notPermitted(String)
    case unreachable(String)
    case unexpected(Int)

    public var description: String {
        switch self {
        case .notConfigured: String(localized: "Licensing is not set up in this build yet.", bundle: .main)
        case .invalidKey: String(localized: "This license key was not found. Check for typos.", bundle: .main)
        case .notPermitted(let detail): detail.isEmpty ? String(localized: "This key cannot be activated on another Mac.", bundle: .main) : detail
        case .unreachable(let detail): String(localized: "Could not reach the license server (\(detail)). Try again when you are online.", bundle: .main)
        case .unexpected(let code): String(localized: "The license server answered with an unexpected status (\(code)).", bundle: .main)
        }
    }
}

/// Swappable license backend (Polar today; Gumroad etc. later).
public protocol LicenseService: Sendable {
    /// Returns the activation id to store.
    func activate(key: String, label: String) async throws(LicenseError) -> String
    func validate(key: String, activationID: String) async -> LicenseCheckResult
    func deactivate(key: String, activationID: String) async throws(LicenseError)
}

public protocol HTTPTransport: Sendable {
    func post(_ url: URL, json: Data, headers: [String: String]) async throws -> (status: Int, body: Data)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func post(_ url: URL, json: Data, headers: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = json
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let (data, response) = try await URLSession(configuration: config).data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// Polar customer-portal license key endpoints. They need no access token: nothing secret
/// is embedded in the app. https://polar.sh/docs/features/benefits/validate-license-keys
public struct PolarLicenseService: LicenseService {
    public static let productionURL = URL(string: "https://api.polar.sh")!
    public static let sandboxURL = URL(string: "https://sandbox-api.polar.sh")!
    static let apiVersion = "2026-10"

    public let baseURL: URL
    public let organizationID: String
    public let benefitID: String?
    let transport: HTTPTransport

    public init(baseURL: URL, organizationID: String, benefitID: String?, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.organizationID = organizationID
        self.benefitID = benefitID
        self.transport = transport
    }

    var isConfigured: Bool {
        UUID(uuidString: organizationID) != nil && organizationID != "00000000-0000-0000-0000-000000000000"
    }

    public func activate(key: String, label: String) async throws(LicenseError) -> String {
        guard isConfigured else { throw .notConfigured }
        let body: [String: Any] = ["key": key, "organization_id": organizationID, "label": label]
        let (status, data) = try await send("activate", body)
        switch status {
        case 200:
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = object["id"] as? String else { throw .unexpected(status) }
            return id
        case 404: throw .invalidKey
        case 403: throw .notPermitted(Self.detail(data))
        default: throw .unexpected(status)
        }
    }

    public func validate(key: String, activationID: String) async -> LicenseCheckResult {
        guard isConfigured else { return .unreachable("not configured") }
        var body: [String: Any] = ["key": key, "organization_id": organizationID, "activation_id": activationID]
        if let benefitID { body["benefit_id"] = benefitID }
        do {
            let (status, data) = try await send("validate", body)
            switch status {
            case 200: return .valid
            case 404: return .invalid(Self.detail(data))
            default: return .unreachable("HTTP \(status)")
            }
        } catch {
            return .unreachable("\(error)")
        }
    }

    public func deactivate(key: String, activationID: String) async throws(LicenseError) {
        guard isConfigured else { throw .notConfigured }
        let body: [String: Any] = ["key": key, "organization_id": organizationID, "activation_id": activationID]
        let (status, _) = try await send("deactivate", body)
        // 404: already gone on the server, which is what we wanted.
        guard status == 204 || status == 200 || status == 404 else { throw .unexpected(status) }
    }

    private func send(_ action: String, _ body: [String: Any]) async throws(LicenseError) -> (Int, Data) {
        let url = baseURL.appendingPathComponent("v1/customer-portal/license-keys/\(action)")
        do {
            let json = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            let result = try await transport.post(url, json: json, headers: ["Polar-Version": Self.apiVersion])
            return (result.status, result.body)
        } catch {
            throw .unreachable(error.localizedDescription)
        }
    }

    static func detail(_ data: Data) -> String {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String ?? ""
    }
}
