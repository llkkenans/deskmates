import Foundation

/// How much of the Claude plan's usage limits is used up: the 5-hour window and the weekly one.
///
/// Two sources fill it:
/// - Claude Code's status line input (`rate_limits`), forwarded by the helper. Terminal CLI only.
/// - The account usage endpoint Claude's own apps use, read with Claude Code's sign-in.
///   Works everywhere, including the Claude desktop app.
public struct UsageLimits: Sendable, Equatable {
    public struct Window: Sendable, Equatable {
        /// 0 to 100 (may go above 100 once over the limit).
        public var usedPercent: Double
        public var resetsAt: Date?

        public init(usedPercent: Double, resetsAt: Date?) {
            self.usedPercent = usedPercent
            self.resetsAt = resetsAt
        }
    }

    public enum Source: String, Sendable { case statusLine, account }

    public var fiveHour: Window?
    public var sevenDay: Window?
    public var source: Source
    public var fetchedAt: Date

    public init(fiveHour: Window?, sevenDay: Window?, source: Source, fetchedAt: Date) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.source = source
        self.fetchedAt = fetchedAt
    }

    public var isEmpty: Bool { fiveHour == nil && sevenDay == nil }

    /// A window whose reset time has passed is back at zero, so it is dropped rather than shown stale.
    public func current(at now: Date) -> UsageLimits? {
        var copy = self
        if let reset = copy.fiveHour?.resetsAt, reset <= now { copy.fiveHour = nil }
        if let reset = copy.sevenDay?.resetsAt, reset <= now { copy.sevenDay = nil }
        return copy.isEmpty ? nil : copy
    }

    /// From Claude Code's status line input:
    /// `{"rate_limits": {"five_hour": {"used_percentage": 23.5, "resets_at": 1738425600}, "seven_day": {...}}}`
    /// (`resets_at` is Unix seconds). Nil when the input has no limits (API key users, before the first reply).
    public static func fromStatusLine(_ json: JSONValue, now: Date) -> UsageLimits? {
        guard let limits = json["rate_limits"] else { return nil }
        func window(_ key: String) -> Window? {
            guard let w = limits[key], let used = w["used_percentage"]?.numberValue else { return nil }
            return Window(usedPercent: used, resetsAt: w["resets_at"]?.numberValue.map { Date(timeIntervalSince1970: $0) })
        }
        let result = UsageLimits(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                                 source: .statusLine, fetchedAt: now)
        return result.isEmpty ? nil : result
    }

    /// From the account usage endpoint:
    /// `{"five_hour": {"utilization": 23.0, "resets_at": "2026-12-02T14:00:00.123+00:00"}, "seven_day": {...}}`.
    /// Windows may be null.
    public static func fromAccountUsage(_ json: JSONValue, now: Date) -> UsageLimits? {
        func window(_ key: String) -> Window? {
            guard let w = json[key], let used = w["utilization"]?.numberValue else { return nil }
            return Window(usedPercent: used, resetsAt: w["resets_at"]?.stringValue.flatMap(parseDate))
        }
        let result = UsageLimits(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                                 source: .account, fetchedAt: now)
        return result.isEmpty ? nil : result
    }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // Microseconds ("…:00.123456+00:00") are more than the formatter takes: cut to milliseconds.
        if let match = text.firstMatch(of: #/^(.*\.\d{3})\d+(.*)$/#) {
            return withFraction.date(from: String(match.1) + String(match.2))
        }
        return nil
    }
}

/// Claude Code's sign-in as stored in the login Keychain (service "Claude Code-credentials").
/// The same item also holds MCP servers' sign-ins, so a refresh rewrites only `claudeAiOauth`.
public struct ClaudeCredentials: Sendable, Equatable {
    public static let keychainService = "Claude Code-credentials"
    /// Claude Code's own OAuth client and token endpoint (as in its source).
    public static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    public static let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!

    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var scopes: [String]

    /// `{"claudeAiOauth": {"accessToken": "...", "refreshToken": "...", "expiresAt": 1764680000000, "scopes": [...]}}`
    /// (`expiresAt` in ms).
    public static func parse(_ data: Data) -> ClaudeCredentials? {
        let json = BridgeCodec.parsePayload(data)
        guard let oauth = json["claudeAiOauth"], let token = oauth["accessToken"]?.stringValue, !token.isEmpty else {
            return nil
        }
        var scopes: [String] = []
        if case .array(let items)? = oauth["scopes"] { scopes = items.compactMap(\.stringValue) }
        return ClaudeCredentials(accessToken: token,
                                 refreshToken: oauth["refreshToken"]?.stringValue,
                                 expiresAt: oauth["expiresAt"]?.numberValue.map { Date(timeIntervalSince1970: $0 / 1000) },
                                 scopes: scopes)
    }

    /// Usable for at least another minute.
    public func isUsable(at now: Date) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt > now.addingTimeInterval(60)
    }

    /// The refresh request body Claude Code sends itself.
    public func refreshBody() -> Data? {
        guard let refreshToken else { return nil }
        var body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refreshToken,
                                   "client_id": Self.clientID]
        if !scopes.isEmpty { body["scope"] = scopes.joined(separator: " ") }
        return try? JSONSerialization.data(withJSONObject: body)
    }

    /// The Keychain item with the refreshed tokens written into `claudeAiOauth`; every other
    /// field (MCP sign-ins, plan type…) is kept. Nil if the response or item is unusable.
    public static func refreshedItem(_ item: Data, response: Data, now: Date) -> (item: Data, credentials: ClaudeCredentials)? {
        guard var root = (try? JSONSerialization.jsonObject(with: item)) as? [String: Any],
              var oauth = root["claudeAiOauth"] as? [String: Any],
              let reply = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
              let access = reply["access_token"] as? String, !access.isEmpty,
              let expiresIn = (reply["expires_in"] as? NSNumber)?.doubleValue else { return nil }
        oauth["accessToken"] = access
        // The server may rotate the refresh token; if it does not, the old one stays valid.
        if let refresh = reply["refresh_token"] as? String, !refresh.isEmpty { oauth["refreshToken"] = refresh }
        oauth["expiresAt"] = Int64((now.timeIntervalSince1970 + expiresIn) * 1000)
        if let refreshIn = (reply["refresh_token_expires_in"] as? NSNumber)?.doubleValue {
            oauth["refreshTokenExpiresAt"] = Int64((now.timeIntervalSince1970 + refreshIn) * 1000)
        }
        root["claudeAiOauth"] = oauth
        guard let data = try? JSONSerialization.data(withJSONObject: root),
              let credentials = parse(data) else { return nil }
        return (data, credentials)
    }
}

/// The status line wrapper: `"<helper>" --statusline [--chain "<the user's own status line command>"]`.
/// The helper forwards `rate_limits` to the app, then runs the chained command so the user's
/// status line looks exactly as before.
public enum StatusLineConfig {
    public static let event = "StatusLine"

    public static func command(helperPath: String, chain: String?) -> String {
        var command = "\(HookConfig.shellQuote(helperPath)) --statusline"
        if let chain, !chain.isEmpty { command += " --chain \(HookConfig.shellQuote(chain))" }
        return command
    }

    public static func isOurs(_ command: String) -> Bool {
        command.contains(HookConfig.marker) && command.contains("--statusline")
    }

    /// The user's original command inside our wrapper, or nil if there was none.
    public static func chain(in command: String) -> String? {
        guard let range = command.range(of: " --chain ") else { return nil }
        return shellUnquote(String(command[range.upperBound...]))
    }

    /// Inverse of `HookConfig.shellQuote`.
    static func shellUnquote(_ text: String) -> String? {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return nil }
        var out = ""
        var escaping = false
        for ch in text.dropFirst().dropLast() {
            if escaping { out.append(ch); escaping = false }
            else if ch == "\\" { escaping = true }
            else { out.append(ch) }
        }
        return escaping ? nil : out
    }

    /// The small payload the helper forwards: only what the app needs, never the whole input.
    public static func forwardedPayload(_ input: JSONValue) -> JSONValue {
        var fields: [String: JSONValue] = [:]
        if let limits = input["rate_limits"] { fields["rate_limits"] = limits }
        if let id = input["session_id"] { fields["session_id"] = id }
        return .object(fields)
    }
}

extension JSONValue {
    public var numberValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }
}
