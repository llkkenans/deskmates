import Foundation

/// What a character is doing with its hands while a tool runs.
public enum ToolKind: String, Codable, Sendable, CaseIterable {
    case terminal, typing, reading, browsing, delegating, tool

    public init(toolName: String?) {
        guard let name = toolName else { self = .tool; return }
        switch name {
        case "Bash": self = .terminal
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch": self = .typing
        case "Read", "Grep", "Glob": self = .reading
        case "WebFetch", "WebSearch": self = .browsing
        case "Task", "Agent": self = .delegating
        default: self = .tool // includes mcp__*
        }
    }
}

/// Something the agent is waiting on me for.
public struct ApprovalRequest: Codable, Sendable, Equatable, Identifiable {
    /// Bridge request id (the helper waits for a reply carrying this id).
    public var id: String
    public var toolName: String?
    public var toolInput: JSONValue?
    public var receivedAt: Date
    /// False for Notification-based waits: the answer has to be given in the terminal.
    public var actionable: Bool
    public var message: String?

    public init(id: String, toolName: String?, toolInput: JSONValue?, receivedAt: Date,
                actionable: Bool, message: String? = nil) {
        self.id = id
        self.toolName = toolName
        self.toolInput = toolInput
        self.receivedAt = receivedAt
        self.actionable = actionable
        self.message = message
    }

    /// PermissionRequest carries no tool_use_id, so a later PostToolUse is matched by tool + input.
    func matches(toolName: String?, toolInput: JSONValue?) -> Bool {
        self.toolName == toolName && self.toolInput == toolInput
    }
}

public enum SessionState: Codable, Sendable, Equatable {
    case entering
    case idle
    case thinking
    case working(ToolKind)
    case waiting(ApprovalRequest)
    case done
    case error
    case sleeping
    case leaving

    /// Mascot priority: waiting > error > working > thinking > done > idle > sleeping.
    public var mood: Mood {
        switch self {
        case .waiting: .waiting
        case .error: .error
        case .working: .working
        case .thinking: .thinking
        case .done: .done
        case .idle, .entering, .leaving: .idle
        case .sleeping: .sleeping
        }
    }

    public var label: String {
        switch self {
        case .entering: String(localized: "Arriving", bundle: .main)
        case .idle: String(localized: "Idle", bundle: .main)
        case .thinking: String(localized: "Thinking", bundle: .main)
        case .working(let kind):
            switch kind {
            case .terminal: String(localized: "Running a command", bundle: .main)
            case .typing: String(localized: "Editing", bundle: .main)
            case .reading: String(localized: "Reading", bundle: .main)
            case .browsing: String(localized: "Browsing", bundle: .main)
            case .delegating: String(localized: "Delegating", bundle: .main)
            case .tool: String(localized: "Using a tool", bundle: .main)
            }
        case .waiting(let request):
            if request.toolName == AgentQuestion.toolName { String(localized: "Asking you", bundle: .main) }
            else if request.toolName == AgentPlan.toolName { String(localized: "Waiting for plan approval", bundle: .main) }
            else if request.actionable { String(localized: "Needs approval", bundle: .main) }
            else { String(localized: "Needs you in terminal", bundle: .main) }
        case .done: String(localized: "Done", bundle: .main)
        case .error: String(localized: "Error", bundle: .main)
        case .sleeping: String(localized: "Sleeping", bundle: .main)
        case .leaving: String(localized: "Leaving", bundle: .main)
        }
    }
}

/// Aggregate state shown by the menu bar icon. Ordered by priority (highest first).
public enum Mood: Int, Comparable, Sendable, CaseIterable {
    case waiting = 6, error = 5, working = 4, thinking = 3, done = 2, idle = 1, sleeping = 0

    public static func < (a: Mood, b: Mood) -> Bool { a.rawValue < b.rawValue }

    /// `nil` when there are no sessions.
    public static func aggregate<S: Sequence>(_ sessions: S) -> Mood? where S.Element == Session {
        sessions.map(\.state.mood).max()
    }
}

public struct SessionID: Hashable, Codable, Sendable, CustomStringConvertible {
    public var agent: Deskmates.Agent
    public var sessionID: String
    public init(agent: Deskmates.Agent, sessionID: String) {
        self.agent = agent
        self.sessionID = sessionID
    }
    public var description: String { "\(agent.rawValue):\(sessionID)" }
}

/// Where the agent runs, from the helper's `env`.
public struct TerminalInfo: Codable, Sendable, Equatable {
    public var termProgram: String?
    public var bundleIdentifier: String?
    public var itermSessionID: String?
    public var tmuxPane: String?
    public var ppid: Int32?
    /// The Claude desktop app's id for the conversation ("local_…"), when the agent runs there.
    public var hostSessionID: String?

    public init(env: [String: String]) {
        termProgram = env["TERM_PROGRAM"].nonEmpty
        bundleIdentifier = env["__CFBundleIdentifier"].nonEmpty
        itermSessionID = env["ITERM_SESSION_ID"].nonEmpty
        tmuxPane = env["TMUX_PANE"].nonEmpty
        ppid = env["ppid"].flatMap { Int32($0) }
        hostSessionID = env["CLAUDE_CODE_HOST_SESSION_ID"].flatMap { JumpTarget.isDesktopSessionID($0) ? $0 : nil }
    }

    public var displayName: String? {
        switch termProgram {
        case "Apple_Terminal": "Terminal"
        case "iTerm.app": "iTerm2"
        case "ghostty": "Ghostty"
        case "WarpTerminal": "Warp"
        case "vscode": bundleIdentifier?.contains("cursor") == true ? "Cursor" : "VS Code"
        case let other?: other
        case nil: bundleIdentifier == JumpTarget.claudeDesktopBundleID ? "Claude" : nil
        }
    }
}

public struct Session: Codable, Sendable, Equatable, Identifiable {
    public var id: SessionID
    public var cwd: String?
    public var terminal: TerminalInfo
    public var startedAt: Date
    public var lastEventAt: Date
    public var state: SessionState
    /// When the current timed state (entering, error, done, leaving) ends.
    public var stateDeadline: Date?
    public var currentTool: String?
    public var currentToolDetail: String?
    public var lastAssistantMessage: String?
    public var pendingRequests: [ApprovalRequest]

    public var agent: Deskmates.Agent { id.agent }

    public var projectName: String {
        guard let cwd, !cwd.isEmpty else { return String(localized: "Unknown project", bundle: .main) }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty || name == "/" ? cwd : name
    }

    public init(id: SessionID, cwd: String?, terminal: TerminalInfo, now: Date) {
        self.id = id
        self.cwd = cwd
        self.terminal = terminal
        startedAt = now
        lastEventAt = now
        state = .idle
        pendingRequests = []
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}
