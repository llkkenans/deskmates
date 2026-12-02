import DeskmatesCore
import SwiftUI

/// Answers Claude Code's AskUserQuestion: one question at a time, options as rows.
/// A single-choice question is answered by one click; multi-choice ones get a Next / Send button.
/// Used by both the notch island and the floating card (both draw on black).
struct QuestionPicker: View {
    let questions: [AgentQuestion]
    /// False right after the request appears, so a stray click cannot pick an option.
    let armed: Bool
    let onSubmit: ([String: String]) -> Void

    @State private var index = 0
    @State private var picked: [Int: Set<String>] = [:]

    static let rowHeight: CGFloat = 40

    var body: some View {
        let q = questions[min(index, questions.count - 1)]
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(q.question)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if questions.count > 1 {
                    Text("\(index + 1)/\(questions.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            ForEach(q.options, id: \.label) { option in
                row(option, question: q)
            }
            if q.multiSelect {
                HStack {
                    Spacer()
                    IslandButton(title: index == questions.count - 1 ? "Send" : "Next", style: .primary,
                                 enabled: armed && !(picked[index] ?? []).isEmpty) { advance() }
                }
            }
        }
        .id(index)
    }

    private func row(_ option: AgentQuestion.Option, question: AgentQuestion) -> some View {
        let selected = picked[index]?.contains(option.label) == true
        return Button {
            guard armed else { return }
            if question.multiSelect {
                var set = picked[index] ?? []
                if set.contains(option.label) { set.remove(option.label) } else { set.insert(option.label) }
                picked[index] = set
            } else {
                picked[index] = [option.label]
                advance()
            }
        } label: {
            HStack(spacing: 8) {
                if question.multiSelect {
                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(selected ? 0.95 : 0.5))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                    if let description = option.description {
                        Text(description)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight - 4)
            .background(.white.opacity(selected ? 0.18 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .opacity(armed ? 1 : 0.6)
        }
        .buttonStyle(QuestionRowStyle())
        .help(option.description ?? option.label)
    }

    private func advance() {
        if index < questions.count - 1 {
            index += 1
            return
        }
        var answers: [String: String] = [:]
        for (i, q) in questions.enumerated() {
            if let value = q.answer(choosing: picked[i] ?? []) { answers[q.question] = value }
        }
        guard answers.count == questions.count else { return }
        onSubmit(answers)
    }

    /// Height the picker needs for its tallest question.
    static func height(for questions: [AgentQuestion]) -> CGFloat {
        let tallest = questions.map { q in
            CGFloat(q.options.count) * rowHeight + (q.multiSelect ? 36 : 0) + (q.question.count > 60 ? 38 : 22)
        }.max() ?? 0
        return tallest
    }
}

private struct QuestionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
