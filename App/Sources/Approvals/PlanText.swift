import SwiftUI

/// Renders an agent's plan (Markdown) well enough to read at a glance: headings, bullets,
/// numbered steps, code fences and inline styling (bold, italic, code, links). Draws on black.
struct PlanText: View {
    let markdown: String
    var baseSize: CGFloat = 12

    private enum Block: Hashable {
        case heading(String, level: Int)
        case bullet(String, indent: Int)
        case numbered(String, number: String, indent: Int)
        case code(String)
        case paragraph(String)
        case spacer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(Self.blocks(markdown).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .heading(let text, let level):
            Text(inline(text))
                .font(.system(size: baseSize + (level <= 1 ? 4 : level == 2 ? 2 : 1), weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.top, 4)
        case .bullet(let text, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.white.opacity(0.5))
                Text(inline(text)).foregroundStyle(.white.opacity(0.88))
            }
            .font(.system(size: baseSize))
            .padding(.leading, CGFloat(indent) * 14)
        case .numbered(let text, let number, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                Text(inline(text)).foregroundStyle(.white.opacity(0.88))
            }
            .font(.system(size: baseSize))
            .padding(.leading, CGFloat(indent) * 14)
        case .code(let text):
            Text(text)
                .font(.system(size: baseSize - 1, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: baseSize))
                .foregroundStyle(.white.opacity(0.88))
        case .spacer:
            Color.clear.frame(height: 2)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    private static func blocks(_ markdown: String) -> [Block] {
        var out: [Block] = []
        var code: [String]?
        for raw in markdown.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code { out.append(.code(lines.joined(separator: "\n"))); code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            let indent = (raw.prefix { $0 == " " }.count) / 2
            if trimmed.isEmpty {
                if out.last != .spacer, !out.isEmpty { out.append(.spacer) }
            } else if let match = trimmed.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) {
                out.append(.heading(String(match.2), level: match.1.count))
            } else if let match = trimmed.firstMatch(of: #/^[-*+]\s+(?:\[[ xX]\]\s+)?(.*)$/#) {
                out.append(.bullet(String(match.1), indent: indent))
            } else if let match = trimmed.firstMatch(of: #/^(\d+[.)])\s+(.*)$/#) {
                out.append(.numbered(String(match.2), number: String(match.1), indent: indent))
            } else {
                out.append(.paragraph(trimmed))
            }
        }
        if let lines = code { out.append(.code(lines.joined(separator: "\n"))) }
        return out
    }
}
