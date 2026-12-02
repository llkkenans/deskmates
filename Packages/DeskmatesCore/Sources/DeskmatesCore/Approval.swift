import Foundation

/// What the approval card shows for a request. Never truncates: the card scrolls.
public struct RequestPresentation: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case command, edit, file, other }

    public var toolName: String
    public var kind: Kind
    /// Short subject line: a file path, a URL, or nil for commands.
    public var subject: String?
    /// The exact command, a diff-style preview, or the raw input as JSON.
    public var body: String
    /// Why Allow should not be the easy choice, if anything.
    public var danger: String?
    /// Set for AskUserQuestion: the request is answered by picking options, not Allow / Deny.
    public var questions: [AgentQuestion]?
    /// Set for ExitPlanMode: the plan as Markdown.
    public var plan: String?

    public init(_ request: ApprovalRequest) {
        let input = request.toolInput ?? .object([:])
        let tool = request.toolName ?? "Tool"
        toolName = tool
        danger = nil
        questions = nil
        plan = nil

        if let text = AgentPlan.parse(toolName: tool, input: input) {
            kind = .other
            subject = nil
            body = text
            plan = text
            return
        }
        if let asked = AgentQuestion.parse(toolName: tool, input: input) {
            kind = .other
            subject = nil
            body = asked.map(\.question).joined(separator: "\n")
            questions = asked
            return
        }

        if tool == "Bash" || tool == "apply_patch", let command = input["command"]?.stringValue {
            kind = tool == "apply_patch" ? .edit : .command
            subject = nil
            body = command
            if tool == "Bash" { danger = DangerCheck.reason(for: command) }
            return
        }
        let path = input["file_path"]?.stringValue ?? input["path"]?.stringValue ?? input["notebook_path"]?.stringValue
        switch tool {
        case "Edit":
            kind = .edit
            subject = path
            body = Self.diff(old: input["old_string"]?.stringValue ?? "", new: input["new_string"]?.stringValue ?? "")
        case "MultiEdit":
            kind = .edit
            subject = path
            let edits: [JSONValue]
            if case .array(let list)? = input["edits"] { edits = list } else { edits = [] }
            body = edits.map {
                Self.diff(old: $0["old_string"]?.stringValue ?? "", new: $0["new_string"]?.stringValue ?? "")
            }.joined(separator: "\n···\n")
        case "Write":
            kind = .edit
            subject = path
            body = Self.diff(old: "", new: input["content"]?.stringValue ?? "")
        default:
            if let path {
                kind = .file
                subject = path
            } else if let url = input["url"]?.stringValue {
                kind = .other
                subject = url
            } else {
                kind = .other
                subject = nil
            }
            body = input.prettyPrinted()
        }
    }

    /// Simple line diff preview: removed lines with "- ", added lines with "+ ".
    static func diff(old: String, new: String) -> String {
        let removed = old.isEmpty ? [] : old.components(separatedBy: "\n").map { "- " + $0 }
        let added = new.isEmpty ? [] : new.components(separatedBy: "\n").map { "+ " + $0 }
        return (removed + added).joined(separator: "\n")
    }
}

/// Commands where Allow must not be the default button.
public enum DangerCheck {
    public static func reason(for command: String) -> String? {
        let text = command.lowercased()
        let words = text.split(whereSeparator: { " \t\n;&|()`$".contains($0) }).map(String.init)

        if words.contains("sudo") { return String(localized: "Runs with administrator rights (sudo).", bundle: .main) }
        if words.contains("rm") || words.contains("rmdir") { return String(localized: "Deletes files (rm).", bundle: .main) }
        if pipesIntoShell(text) { return String(localized: "Downloads a script and runs it.", bundle: .main) }
        if isForcePush(words) { return String(localized: "Force-pushes and can overwrite remote history.", bundle: .main) }
        return nil
    }

    private static func pipesIntoShell(_ text: String) -> Bool {
        guard text.contains("curl") || text.contains("wget") else { return false }
        let pattern = #"\|\s*(sudo\s+)?(sh|bash|zsh|fish|python3?|perl|ruby)\b"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isForcePush(_ words: [String]) -> Bool {
        guard let push = words.firstIndex(of: "push"), push > 0, words[..<push].contains("git") else { return false }
        return words[push...].contains { $0 == "--force" || $0 == "-f" || $0.hasPrefix("--force-with-lease") || ($0.hasPrefix("+") && $0.count > 1) }
    }
}

/// Maps where a session runs to the app that hosts it.
public enum TerminalApps {
    public static func bundleIdentifier(for terminal: TerminalInfo) -> String? {
        switch terminal.termProgram {
        case "Apple_Terminal": return "com.apple.Terminal"
        case "iTerm.app": return "com.googlecode.iterm2"
        case "ghostty": return "com.mitchellh.ghostty"
        case "WarpTerminal": return "dev.warp.Warp-Stable"
        case "vscode":
            if let id = terminal.bundleIdentifier, id.lowercased().contains("cursor") { return id }
            return terminal.bundleIdentifier ?? "com.microsoft.VSCode"
        default:
            // tmux, screen, unknown: the app that launched the shell is the best guess.
            return terminal.bundleIdentifier
        }
    }
}
