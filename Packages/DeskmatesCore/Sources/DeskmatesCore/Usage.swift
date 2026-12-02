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
public struct ClaudeCredentials: Sendable, Equatable {
    public static let keychainService = "Claude Code-credentials"

    public var accessToken: String
    public var expiresAt: Date?

    /// `{"claudeAiOauth": {"accessToken": "...", "expiresAt": 1764680000000, ...}}` (`expiresAt` in ms).
    public static func parse(_ data: Data) -> ClaudeCredentials? {
        let json = BridgeCodec.parsePayload(data)
        guard let oauth = json["claudeAiOauth"], let token = oauth["accessToken"]?.stringValue, !token.isEmpty else {
            return nil
        }
        return ClaudeCredentials(accessToken: token,
                                 expiresAt: oauth["expiresAt"]?.numberValue.map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    /// Claude Code refreshes the token itself when it next runs; an expired one is not worth sending.
    public func isUsable(at now: Date) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt > now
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
