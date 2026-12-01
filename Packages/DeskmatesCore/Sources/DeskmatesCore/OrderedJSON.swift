import Foundation

/// A JSON tree that keeps object key order and the original spelling of strings and
/// numbers, so a file we merge into is rewritten as close to byte-for-byte as possible.
/// `JSONSerialization` loses key order, which would reshuffle other tools' settings.
public indirect enum OrderedJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    /// Raw number literal as written in the source (never reformatted).
    case number(String)
    /// Decoded value plus the raw literal (including quotes) when parsed from text.
    case string(String, raw: String?)
    case array([OrderedJSON])
    case object([(key: String, value: OrderedJSON)])

    public static func string(_ value: String) -> OrderedJSON { .string(value, raw: nil) }
    public static func int(_ value: Int) -> OrderedJSON { .number(String(value)) }

    public static func == (lhs: OrderedJSON, rhs: OrderedJSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case let (.bool(a), .bool(b)): a == b
        case let (.number(a), .number(b)): a == b || Double(a) == Double(b)
        case let (.string(a, _), .string(b, _)): a == b
        case let (.array(a), .array(b)): a == b
        case let (.object(a), .object(b)):
            a.count == b.count && zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: false
        }
    }

    /// Order-insensitive comparison for objects (what "semantically identical" means).
    public func semanticallyEqual(_ other: OrderedJSON) -> Bool {
        switch (self, other) {
        case let (.array(a), .array(b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.semanticallyEqual($1) }
        case let (.object(a), .object(b)):
            guard a.count == b.count else { return false }
            let rhs = Dictionary(b.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
            return a.allSatisfy { pair in rhs[pair.key].map { pair.value.semanticallyEqual($0) } ?? false }
        default:
            return self == other
        }
    }

    // MARK: Access

    public subscript(key: String) -> OrderedJSON? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.last(where: { $0.key == key })?.value
    }

    public var stringValue: String? {
        if case .string(let s, _) = self { return s }
        return nil
    }

    public var arrayValue: [OrderedJSON]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var isObject: Bool {
        if case .object = self { return true }
        return false
    }

    /// Sets `key`, keeping its position if it already exists, else appending.
    public mutating func set(_ key: String, _ value: OrderedJSON) {
        guard case .object(var pairs) = self else { return }
        if let index = pairs.lastIndex(where: { $0.key == key }) {
            pairs[index].value = value
        } else {
            pairs.append((key, value))
        }
        self = .object(pairs)
    }

    public mutating func remove(_ key: String) {
        guard case .object(let pairs) = self else { return }
        self = .object(pairs.filter { $0.key != key })
    }
}

// MARK: - Parsing

public struct JSONParseError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public let line: Int
    public let column: Int
    public var description: String { "\(message) at line \(line), column \(column)" }
}

extension OrderedJSON {
    public static func parse(_ text: String) throws -> OrderedJSON {
        var parser = Parser(Array(text.utf8))
        parser.skipWhitespace()
        let value = try parser.parseValue(depth: 0)
        parser.skipWhitespace()
        guard parser.atEnd else { throw parser.error("Unexpected text after the JSON value") }
        return value
    }

    private struct Parser {
        let bytes: [UInt8]
        var pos = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { pos >= bytes.count }
        var peek: UInt8? { atEnd ? nil : bytes[pos] }

        func error(_ message: String) -> JSONParseError {
            var line = 1, column = 1
            for byte in bytes[0..<min(pos, bytes.count)] {
                if byte == UInt8(ascii: "\n") { line += 1; column = 1 } else { column += 1 }
            }
            return JSONParseError(message: message, line: line, column: column)
        }

        mutating func skipWhitespace() {
            while let b = peek, b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 { pos += 1 }
        }

        mutating func expect(_ literal: String) throws {
            let lit = Array(literal.utf8)
            guard pos + lit.count <= bytes.count, Array(bytes[pos..<pos + lit.count]) == lit else {
                throw error("Expected \(literal)")
            }
            pos += lit.count
        }

        mutating func parseValue(depth: Int) throws -> OrderedJSON {
            guard depth < 512 else { throw error("Nesting too deep") }
            guard let b = peek else { throw error("Unexpected end of file") }
            switch b {
            case UInt8(ascii: "{"): return try parseObject(depth: depth)
            case UInt8(ascii: "["): return try parseArray(depth: depth)
            case UInt8(ascii: "\""):
                let (value, raw) = try parseString()
                return .string(value, raw: raw)
            case UInt8(ascii: "t"): try expect("true"); return .bool(true)
            case UInt8(ascii: "f"): try expect("false"); return .bool(false)
            case UInt8(ascii: "n"): try expect("null"); return .null
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return try parseNumber()
            default: throw error("Unexpected character")
            }
        }

        mutating func parseObject(depth: Int) throws -> OrderedJSON {
            pos += 1
            var pairs: [(key: String, value: OrderedJSON)] = []
            skipWhitespace()
            if peek == UInt8(ascii: "}") { pos += 1; return .object(pairs) }
            while true {
                skipWhitespace()
                guard peek == UInt8(ascii: "\"") else { throw error("Expected a quoted key") }
                let (key, _) = try parseString()
                skipWhitespace()
                guard peek == UInt8(ascii: ":") else { throw error("Expected ':'") }
                pos += 1
                skipWhitespace()
                pairs.append((key, try parseValue(depth: depth + 1)))
                skipWhitespace()
                switch peek {
                case UInt8(ascii: ","): pos += 1
                case UInt8(ascii: "}"): pos += 1; return .object(pairs)
                default: throw error("Expected ',' or '}'")
                }
            }
        }

        mutating func parseArray(depth: Int) throws -> OrderedJSON {
            pos += 1
            var items: [OrderedJSON] = []
            skipWhitespace()
            if peek == UInt8(ascii: "]") { pos += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try parseValue(depth: depth + 1))
                skipWhitespace()
                switch peek {
                case UInt8(ascii: ","): pos += 1
                case UInt8(ascii: "]"): pos += 1; return .array(items)
                default: throw error("Expected ',' or ']'")
                }
            }
        }

        mutating func parseString() throws -> (String, String) {
            let start = pos
            pos += 1
            var hasEscape = false
            while true {
                guard let b = peek else { throw error("Unterminated string") }
                if b == UInt8(ascii: "\"") { pos += 1; break }
                if b == UInt8(ascii: "\\") { hasEscape = true; pos += 2; continue }
                if b < 0x20 { throw error("Control character in string") }
                pos += 1
            }
            guard pos <= bytes.count else { throw error("Unterminated string") }
            let rawBytes = Array(bytes[start..<pos])
            guard let raw = String(bytes: rawBytes, encoding: .utf8) else { throw error("Invalid UTF-8") }
            if !hasEscape { return (String(raw.dropFirst().dropLast()), raw) }
            // Let Foundation decode escapes for a single string literal.
            guard let decoded = try? JSONDecoder().decode(String.self, from: Data(rawBytes)) else {
                throw error("Invalid escape in string")
            }
            return (decoded, raw)
        }

        mutating func parseNumber() throws -> OrderedJSON {
            let start = pos
            if peek == UInt8(ascii: "-") { pos += 1 }
            func digits() -> Int {
                var count = 0
                while let b = peek, b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { pos += 1; count += 1 }
                return count
            }
            guard digits() > 0 else { throw error("Invalid number") }
            if peek == UInt8(ascii: ".") { pos += 1; guard digits() > 0 else { throw error("Invalid number") } }
            if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
                pos += 1
                if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { pos += 1 }
                guard digits() > 0 else { throw error("Invalid number") }
            }
            return .number(String(decoding: bytes[start..<pos], as: UTF8.self))
        }
    }
}

// MARK: - Printing

extension OrderedJSON {
    /// Pretty-prints with 2-space indentation, matching `JSON.stringify(value, null, 2)`,
    /// which is how Claude Code and Codex write their own files.
    public func formatted() -> String {
        var out = ""
        write(into: &out, indent: 0)
        return out
    }

    private func write(into out: inout String, indent: Int) {
        let pad = String(repeating: "  ", count: indent + 1)
        let closePad = String(repeating: "  ", count: indent)
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s, let raw): out += raw ?? Self.quote(s)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "[\n"
            for (i, item) in items.enumerated() {
                out += pad
                item.write(into: &out, indent: indent + 1)
                out += i < items.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "]"
        case .object(let pairs):
            if pairs.isEmpty { out += "{}"; return }
            out += "{\n"
            for (i, pair) in pairs.enumerated() {
                out += pad + Self.quote(pair.key) + ": "
                pair.value.write(into: &out, indent: indent + 1)
                out += i < pairs.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "}"
        }
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}
