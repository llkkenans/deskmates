import Foundation

/// Claude Code's ExitPlanMode: the agent shows its plan (Markdown) and waits for a go-ahead.
/// Allow starts the work; Deny keeps it planning, with the message as feedback.
public enum AgentPlan {
    public static let toolName = "ExitPlanMode"

    /// The plan text, or nil for any other tool or an empty plan.
    public static func parse(toolName: String?, input: JSONValue?) -> String? {
        guard toolName == Self.toolName,
              let plan = input?["plan"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !plan.isEmpty else { return nil }
        return plan
    }

    public static let defaultRejectMessage =
        "The user did not approve this plan in Deskmates. Ask them what to change before going on."
}

/// One question from Claude Code's AskUserQuestion tool.
/// Input shape: `{"questions": [{"question", "header", "options": [{"label", "description"}], "multiSelect"}]}`.
public struct AgentQuestion: Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public var label: String
        public var description: String?
    }

    public var question: String
    public var header: String?
    public var options: [Option]
    public var multiSelect: Bool

    public static let toolName = "AskUserQuestion"

    /// The questions of an AskUserQuestion request, or nil for any other tool or an unusable input.
    public static func parse(toolName: String?, input: JSONValue?) -> [AgentQuestion]? {
        guard toolName == Self.toolName, case .array(let items)? = input?["questions"] else { return nil }
        var questions: [AgentQuestion] = []
        for item in items {
            guard let text = item["question"]?.stringValue, !text.isEmpty,
                  case .array(let rawOptions)? = item["options"] else { return nil }
            let options = rawOptions.compactMap { raw -> Option? in
                guard let label = raw["label"]?.stringValue, !label.isEmpty else { return nil }
                let description = raw["description"]?.stringValue
                return Option(label: label, description: description?.isEmpty == false ? description : nil)
            }
            guard !options.isEmpty else { return nil }
            questions.append(AgentQuestion(question: text, header: item["header"]?.stringValue,
                                           options: options, multiSelect: item["multiSelect"]?.boolValue ?? false))
        }
        return questions.isEmpty ? nil : questions
    }

    /// The answer value Claude Code expects: the chosen label, several joined with ", ".
    /// Labels are kept in option order, whatever order they were picked in.
    public func answer(choosing labels: Set<String>) -> String? {
        let picked = options.map(\.label).filter { labels.contains($0) }
        return picked.isEmpty ? nil : picked.joined(separator: ", ")
    }

    /// The tool input with `answers` filled in, which is what the hook returns as `updatedInput`.
    /// The whole input is kept because updatedInput replaces it.
    public static func answeredInput(_ input: JSONValue, answers: [String: String]) -> JSONValue? {
        guard case .object(var fields) = input, !answers.isEmpty else { return nil }
        fields["answers"] = .object(answers.mapValues { .string($0) })
        return .object(fields)
    }
}
