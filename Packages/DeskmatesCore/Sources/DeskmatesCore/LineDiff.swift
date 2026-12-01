import Foundation

/// Minimal line diff (LCS) for the consent sheet. Settings files are small, so the
/// O(n·m) table is fine.
public enum LineDiff {
    public enum Kind: Sendable, Equatable { case same, added, removed }

    public struct Line: Sendable, Equatable, Identifiable {
        public let id: Int
        public let kind: Kind
        public let text: String
    }

    public static func diff(_ old: String, _ new: String) -> [Line] {
        let a = split(old), b = split(new)
        let n = a.count, m = b.count
        var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var lines: [Line] = []
        var i = 0, j = 0
        func emit(_ kind: Kind, _ text: String) { lines.append(Line(id: lines.count, kind: kind, text: text)) }
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                emit(.same, a[i]); i += 1; j += 1
            } else if j < m, i == n || table[i][j + 1] >= table[i + 1][j] {
                emit(.added, b[j]); j += 1
            } else {
                emit(.removed, a[i]); i += 1
            }
        }
        return lines
    }

    private static func split(_ text: String) -> [String] {
        var parts = text.components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}
