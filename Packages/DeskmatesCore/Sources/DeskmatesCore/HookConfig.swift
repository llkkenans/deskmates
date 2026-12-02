import Foundation

/// Pure (no file I/O) merge logic for the agents' hook config files.
///
/// Both files share one shape:
/// `{"hooks": {"<Event>": [{"matcher"?: "...", "hooks": [{"type":"command","command":"...","timeout":N}]}]}}`
/// Our entries are recognised by the `deskmates-hook` executable name in `command`,
/// so other tools' hooks are never touched.
public enum HookConfig {
    public static let marker = "deskmates-hook"
    public static let blockingTimeout = 300
    public static let nonBlockingTimeout = 5

    public static func events(for agent: Deskmates.Agent) -> [String] {
        switch agent {
        case .claude:
            ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
             "PermissionRequest", "Notification", "SubagentStart", "SubagentStop", "Stop",
             "StopFailure", "SessionEnd"]
        case .codex:
            ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
             "SubagentStart", "SubagentStop", "Stop", "SessionEnd"]
        }
    }

    public static func timeout(for event: String) -> Int {
        HookEvents.isBlocking(event) ? blockingTimeout : nonBlockingTimeout
    }

    /// The shell command for one event. The path is double-quoted because
    /// "Application Support" contains a space.
    public static func command(helperPath: String, agent: Deskmates.Agent, event: String) -> String {
        "\(shellQuote(helperPath)) --agent \(agent.rawValue) --event \(event)"
    }

    static func shellQuote(_ path: String) -> String {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
        return "\"\(escaped)\""
    }

    public static func isOurs(_ handler: OrderedJSON) -> Bool {
        handler["command"]?.stringValue?.contains(marker) ?? false
    }

    // MARK: Status

    public enum Status: Equatable, Sendable {
        /// File or `hooks` key absent, or none of our entries present.
        case notInstalled
        /// Every event has exactly our expected entry.
        case installed
        /// Some of our entries exist but differ (old path, missing events, old timeout).
        case outdated
    }

    public static func status(of root: OrderedJSON, helperPath: String, agent: Deskmates.Agent) -> Status {
        let ours = ourHandlers(in: root)
        if ours.isEmpty && !hasOurStatusLine(root) { return .notInstalled }
        return isExactlyInstalled(root, helperPath: helperPath, agent: agent) ? .installed : .outdated
    }

    // MARK: Install / uninstall

    public enum ConfigError: Error, CustomStringConvertible, Equatable {
        case invalidJSON(JSONParseError)
        case notAnObject(String)

        public var description: String {
            switch self {
            case .invalidJSON(let e): "The file is not valid JSON (\(e)). Deskmates will not change it."
            case .notAnObject(let what): "\(what) is not a JSON object. Deskmates will not change it."
            }
        }
    }

    /// Parses existing file text. `nil` or blank text means "no file yet" and becomes `{}`.
    public static func parseRoot(_ text: String?) throws -> OrderedJSON {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .object([])
        }
        let root: OrderedJSON
        do { root = try OrderedJSON.parse(text) } catch let e as JSONParseError { throw ConfigError.invalidJSON(e) }
        guard root.isObject else { throw ConfigError.notAnObject("The file") }
        if let hooks = root["hooks"] {
            guard hooks.isObject else { throw ConfigError.notAnObject("\"hooks\"") }
            if case .object(let events) = hooks {
                for (event, groups) in events {
                    guard groups.arrayValue != nil else {
                        throw ConfigError.notAnObject("\"hooks\".\"\(event)\" (expected a list)")
                    }
                }
            }
        }
        return root
    }

    /// Returns the new file text, or the original text unchanged when already installed.
    public static func install(into text: String?, helperPath: String, agent: Deskmates.Agent) throws -> String {
        let root = try parseRoot(text)
        if let text, isExactlyInstalled(root, helperPath: helperPath, agent: agent) { return text }

        var newRoot = removingOurs(from: root)
        var hooks = newRoot["hooks"] ?? .object([])
        for event in events(for: agent) {
            var groups = hooks[event]?.arrayValue ?? []
            groups.append(ourGroup(helperPath: helperPath, agent: agent, event: event))
            hooks.set(event, .array(groups))
        }
        newRoot.set("hooks", hooks)
        if agent == .claude { newRoot = wrappingStatusLine(newRoot, helperPath: helperPath) }
        return render(newRoot, like: text)
    }

    /// Returns the new file text with only our entries removed (the original text if none).
    public static func uninstall(from text: String?) throws -> String? {
        guard let text else { return nil }
        let root = try parseRoot(text)
        if ourHandlers(in: root).isEmpty && !hasOurStatusLine(root) { return text }
        return render(removingOurs(from: root), like: text)
    }

    // MARK: Internals

    static func ourGroup(helperPath: String, agent: Deskmates.Agent, event: String) -> OrderedJSON {
        // No "matcher": omitted means "match every tool" for both agents.
        .object([
            ("hooks", .array([
                .object([
                    ("type", .string("command")),
                    ("command", .string(command(helperPath: helperPath, agent: agent, event: event))),
                    ("timeout", .int(timeout(for: event))),
                ]),
            ])),
        ])
    }

    static func ourHandlers(in root: OrderedJSON) -> [(event: String, handler: OrderedJSON)] {
        guard case .object(let events)? = root["hooks"] else { return [] }
        var found: [(String, OrderedJSON)] = []
        for (event, groups) in events {
            for group in groups.arrayValue ?? [] {
                for handler in group["hooks"]?.arrayValue ?? [] where isOurs(handler) {
                    found.append((event, handler))
                }
            }
        }
        return found
    }

    static func isExactlyInstalled(_ root: OrderedJSON, helperPath: String, agent: Deskmates.Agent) -> Bool {
        let ours = ourHandlers(in: root)
        let expected = events(for: agent)
        guard ours.count == expected.count else { return false }
        for event in expected {
            let matches = ours.filter { $0.event == event }
            guard matches.count == 1, let handler = matches.first?.handler else { return false }
            let want = ourGroup(helperPath: helperPath, agent: agent, event: event)["hooks"]?.arrayValue?.first
            guard let want, handler.semanticallyEqual(want) else { return false }
        }
        if agent == .claude, let line = root["statusLine"], wrappable(line) {
            guard let command = line["command"]?.stringValue, StatusLineConfig.isOurs(command),
                  command == StatusLineConfig.command(helperPath: helperPath,
                                                      chain: StatusLineConfig.chain(in: command)) else { return false }
        } else if agent == .claude, root["statusLine"] == nil {
            return false
        }
        return true
    }

    // MARK: Status line (Claude only)

    /// A status line we can wrap: a command one. Any other kind is left alone.
    static func wrappable(_ line: OrderedJSON) -> Bool {
        line["type"]?.stringValue == "command" && line["command"]?.stringValue != nil
    }

    static func hasOurStatusLine(_ root: OrderedJSON) -> Bool {
        root["statusLine"]?["command"]?.stringValue.map(StatusLineConfig.isOurs) ?? false
    }

    /// Routes the status line through the helper so it can pass `rate_limits` to the app.
    /// The user's own status line command keeps running behind it (`--chain`).
    static func wrappingStatusLine(_ root: OrderedJSON, helperPath: String) -> OrderedJSON {
        var newRoot = root
        guard var line = root["statusLine"] else {
            newRoot.set("statusLine", .object([
                ("type", .string("command")),
                ("command", .string(StatusLineConfig.command(helperPath: helperPath, chain: nil))),
            ]))
            return newRoot
        }
        guard wrappable(line), let command = line["command"]?.stringValue else { return root }
        let chain = StatusLineConfig.isOurs(command) ? StatusLineConfig.chain(in: command) : command
        line.set("command", .string(StatusLineConfig.command(helperPath: helperPath, chain: chain)))
        newRoot.set("statusLine", line)
        return newRoot
    }

    /// Puts the user's own status line back, or removes the one we added.
    static func unwrappingStatusLine(_ root: OrderedJSON) -> OrderedJSON {
        guard var line = root["statusLine"], let command = line["command"]?.stringValue,
              StatusLineConfig.isOurs(command) else { return root }
        var newRoot = root
        if let chain = StatusLineConfig.chain(in: command) {
            line.set("command", .string(chain))
            newRoot.set("statusLine", line)
        } else {
            newRoot.remove("statusLine")
        }
        return newRoot
    }

    static func removingOurs(from original: OrderedJSON) -> OrderedJSON {
        let root = unwrappingStatusLine(original)
        guard case .object(let events)? = root["hooks"] else { return root }
        var newEvents: [(key: String, value: OrderedJSON)] = []
        for (event, groups) in events {
            var newGroups: [OrderedJSON] = []
            var touched = false
            for group in groups.arrayValue ?? [] {
                guard let handlers = group["hooks"]?.arrayValue, handlers.contains(where: isOurs) else {
                    newGroups.append(group)
                    continue
                }
                touched = true
                let kept = handlers.filter { !isOurs($0) }
                if kept.isEmpty { continue } // the whole group was ours
                var g = group
                g.set("hooks", .array(kept))
                newGroups.append(g)
            }
            // Drop an event key only if we emptied it; keep lists that were already empty.
            if touched && newGroups.isEmpty { continue }
            newEvents.append((event, .array(newGroups)))
        }
        var newRoot = root
        if newEvents.isEmpty, case .object(let original)? = root["hooks"], !original.isEmpty {
            newRoot.remove("hooks") // we created it; leave no empty shell behind
        } else {
            newRoot.set("hooks", .object(newEvents))
        }
        return newRoot
    }

    /// Formats like the source: keeps a trailing newline if the original had one
    /// (new files get one).
    static func render(_ root: OrderedJSON, like original: String?) -> String {
        let trailingNewline = original.map { $0.hasSuffix("\n") } ?? true
        return root.formatted() + (trailingNewline ? "\n" : "")
    }
}
