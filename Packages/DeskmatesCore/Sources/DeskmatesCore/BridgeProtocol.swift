import Foundation

// Wire protocol between deskmates-hook and Deskmates.app.
// Newline-delimited JSON over a Unix domain socket; one request per connection.

/// Helper -> app. One line per hook invocation.
public struct BridgeRequest: Codable, Sendable, Equatable {
    public var v: Int
    public var id: String
    public var agent: String
    public var event: String
    public var blocking: Bool
    public var payload: JSONValue
    public var env: [String: String]

    public init(v: Int = Deskmates.protocolVersion,
                id: String = UUID().uuidString,
                agent: String,
                event: String,
                blocking: Bool,
                payload: JSONValue,
                env: [String: String]) {
        self.v = v
        self.id = id
        self.agent = agent
        self.event = event
        self.blocking = blocking
        self.payload = payload
        self.env = env
    }

    public var agentKind: Deskmates.Agent? { Deskmates.Agent(rawValue: agent) }
}

public enum BridgeDecision: String, Codable, Sendable {
    case allow
    case deny
    case none

    /// Unknown values decode as `.none`: never guess a decision.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BridgeDecision(rawValue: raw) ?? .none
    }
}

/// App -> helper. Only sent for blocking requests.
public struct BridgeReply: Codable, Sendable, Equatable {
    public var id: String
    public var decision: BridgeDecision
    public var message: String?
    /// Answers to an AskUserQuestion request (question text -> chosen label). Allow only.
    public var answers: [String: String]?

    public init(id: String, decision: BridgeDecision, message: String? = nil, answers: [String: String]? = nil) {
        self.id = id
        self.decision = decision
        self.message = message
        self.answers = answers
    }
}

public enum BridgeCodec {
    /// Encodes a message as a single line terminated by `\n`.
    /// JSONEncoder never emits raw newlines in compact mode (they are escaped in strings).
    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) throws -> T {
        try JSONDecoder().decode(type, from: line)
    }

    /// Parses hook stdin. Invalid JSON is preserved as text so nothing is lost in the log.
    public static func parsePayload(_ data: Data) -> JSONValue {
        if data.isEmpty { return .object([:]) }
        if let value = try? JSONDecoder().decode(JSONValue.self, from: data) { return value }
        return .object(["_raw": .string(String(decoding: data, as: UTF8.self))])
    }
}

public enum HookEvents {
    public static let permissionRequest = "PermissionRequest"

    /// Only PermissionRequest waits for the app's answer, for both agents.
    public static func isBlocking(_ event: String) -> Bool {
        event == permissionRequest
    }
}

/// What the helper prints to stdout. Same shape for Claude Code and Codex.
/// Never includes updatedPermissions / interrupt, and updatedInput only for Claude Code's
/// AskUserQuestion answers (Codex fails closed on these fields).
public enum HookOutput {
    public static let defaultDenyMessage = "Denied from Deskmates"

    public static func permissionRequest(agent: Deskmates.Agent?,
                                         decision: BridgeDecision,
                                         message: String?,
                                         updatedInput: JSONValue? = nil) -> String? {
        switch decision {
        case .allow:
            if agent == .claude, let updatedInput, let input = jsonString(updatedInput) {
                return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedInput":"#
                    + input + "}}}"
            }
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case .deny:
            let text = (message?.isEmpty == false ? message : nil) ?? defaultDenyMessage
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"#
                + jsonString(text) + "}}}"
        case .none:
            return nil
        }
    }

    static func jsonString(_ value: JSONValue) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func jsonString(_ s: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(s) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Splits a byte stream into `\n`-terminated lines. Lines longer than `maxLineLength`
/// are dropped (and counted) rather than buffered without bound.
public struct LineBuffer: Sendable {
    public let maxLineLength: Int
    public private(set) var droppedLines = 0
    private var buffer = Data()
    private var discarding = false

    public init(maxLineLength: Int = 2 * 1024 * 1024) {
        self.maxLineLength = maxLineLength
    }

    public mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = []
        for byte in chunk {
            if byte == 0x0A {
                if discarding {
                    discarding = false
                } else if !buffer.isEmpty {
                    lines.append(buffer)
                }
                buffer.removeAll(keepingCapacity: true)
                continue
            }
            if discarding { continue }
            buffer.append(byte)
            if buffer.count > maxLineLength {
                buffer.removeAll()
                discarding = true
                droppedLines += 1
            }
        }
        return lines
    }
}
