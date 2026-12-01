import Foundation
import Testing
@testable import DeskmatesCore

private let helper = "/Users/me/Library/Application Support/Deskmates/bin/deskmates-hook"

/// Shaped like a real ~/.claude/settings.json with another tool's hooks.
private let claudeFixture = """
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Read|WebFetch|WebSearch|Bash|mcp__.*",
        "hooks": [
          {
            "type": "command",
            "command": "python3 /opt/other-tool/after.py"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "Bash|WebFetch|mcp__.*",
        "hooks": [
          {
            "type": "command",
            "command": "python3 /opt/other-tool/before.py",
            "timeout": 30
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "say \\"done\\" \\u00e9"
          }
        ]
      }
    ]
  },
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline.sh",
    "padding": 0
  },
  "enabledPlugins": {
    "zeta@market": true,
    "alpha@market": false
  },
  "ratio": 1.50,
  "big": 1e3,
  "emptyList": [],
  "emptyObject": {},
  "theme": "dark"
}

"""

@Suite struct OrderedJSONTests {
    @Test func roundTripsFormattedFileByteForByte() throws {
        let parsed = try OrderedJSON.parse(claudeFixture)
        #expect(parsed.formatted() + "\n" == claudeFixture)
    }

    @Test func keepsKeyOrderAndRawLiterals() throws {
        let parsed = try OrderedJSON.parse(#"{"z":1.50,"a":"\#u{5C}u00e9","m":[true,null]}"#)
        guard case .object(let pairs) = parsed else { Issue.record("not object"); return }
        #expect(pairs.map(\.key) == ["z", "a", "m"])
        #expect(parsed.formatted().contains("1.50"))
        #expect(parsed.formatted().contains(#""\#u{5C}u00e9""#))
        #expect(parsed["a"]?.stringValue == "é")
    }

    @Test(arguments: ["", "{", #"{"a":}"#, #"{"a":1,}"#, "[1 2]", #"{"a":"x"} trailing"#, "nul", "01x"])
    func rejectsInvalidJSON(_ text: String) {
        #expect(throws: JSONParseError.self) { try OrderedJSON.parse(text) }
    }

    @Test func semanticEqualityIgnoresKeyOrderOnly() throws {
        let a = try OrderedJSON.parse(#"{"a":1,"b":[1,2]}"#)
        let b = try OrderedJSON.parse(#"{"b":[1,2],"a":1.0}"#)
        let c = try OrderedJSON.parse(#"{"b":[2,1],"a":1}"#)
        #expect(a.semanticallyEqual(b))
        #expect(!a.semanticallyEqual(c))
    }
}

@Suite struct HookConfigTests {
    @Test func installThenUninstallIsSemanticallyIdentical() throws {
        let installed = try HookConfig.install(into: claudeFixture, helperPath: helper, agent: .claude)
        #expect(installed != claudeFixture)
        let restored = try #require(try HookConfig.uninstall(from: installed))
        #expect(try OrderedJSON.parse(restored).semanticallyEqual(try OrderedJSON.parse(claudeFixture)))
        // In practice it is byte-identical too (apart from the extra blank line we normalise).
        let expected = try OrderedJSON.parse(claudeFixture).formatted() + "\n"
        #expect(restored == expected)
    }

    @Test func installTwiceProducesNoDiff() throws {
        let once = try HookConfig.install(into: claudeFixture, helperPath: helper, agent: .claude)
        let twice = try HookConfig.install(into: once, helperPath: helper, agent: .claude)
        #expect(once == twice)
        #expect(HookConfig.status(of: try OrderedJSON.parse(once), helperPath: helper, agent: .claude) == .installed)
    }

    @Test func preservesForeignHooksAndKeyOrder() throws {
        let installed = try HookConfig.install(into: claudeFixture, helperPath: helper, agent: .claude)
        let root = try OrderedJSON.parse(installed)
        guard case .object(let top) = root else { Issue.record("not object"); return }
        #expect(top.map(\.key) == ["hooks", "statusLine", "enabledPlugins", "ratio", "big", "emptyList", "emptyObject", "theme"])
        #expect(installed.contains(#""ratio": 1.50"#))
        #expect(installed.contains(#""command": "say \"done\" \#u{5C}u00e9""#))

        let pre = try #require(root["hooks"]?["PreToolUse"]?.arrayValue)
        #expect(pre.count == 2)
        #expect(pre[0]["hooks"]?.arrayValue?.first?["command"]?.stringValue == "python3 /opt/other-tool/before.py")
        #expect(pre[1]["matcher"] == nil)
        let ours = try #require(pre[1]["hooks"]?.arrayValue?.first)
        #expect(ours["command"]?.stringValue == "\"\(helper)\" --agent claude --event PreToolUse")
        #expect(ours["timeout"] == .int(5))
    }

    @Test func registersEveryEventWithRightTimeouts() throws {
        for agent in [Deskmates.Agent.claude, .codex] {
            let root = try OrderedJSON.parse(try HookConfig.install(into: nil, helperPath: helper, agent: agent))
            for event in HookConfig.events(for: agent) {
                let handler = root["hooks"]?[event]?.arrayValue?.last?["hooks"]?.arrayValue?.first
                #expect(handler?["timeout"] == .int(event == "PermissionRequest" ? 300 : 5))
                #expect(handler?["command"]?.stringValue?.hasSuffix("--agent \(agent.rawValue) --event \(event)") == true)
            }
        }
        #expect(HookConfig.events(for: .claude).count == 12)
        #expect(HookConfig.events(for: .codex).count == 9)
    }

    @Test func invalidJSONIsRefused() {
        #expect(throws: HookConfig.ConfigError.self) {
            try HookConfig.install(into: #"{"hooks": {"#, helperPath: helper, agent: .claude)
        }
        #expect(throws: HookConfig.ConfigError.self) {
            try HookConfig.install(into: "[1, 2]", helperPath: helper, agent: .claude)
        }
        #expect(throws: HookConfig.ConfigError.self) {
            try HookConfig.install(into: #"{"hooks": []}"#, helperPath: helper, agent: .claude)
        }
        #expect(throws: HookConfig.ConfigError.self) {
            try HookConfig.uninstall(from: "not json")
        }
    }

    @Test func missingFileGetsCreatedAndUninstallLeavesEmptyObject() throws {
        let created = try HookConfig.install(into: nil, helperPath: helper, agent: .codex)
        #expect(created.hasSuffix("}\n"))
        #expect(try HookConfig.uninstall(from: created) == "{}\n")
        #expect(try HookConfig.uninstall(from: nil) == nil)
    }

    @Test func movedHelperIsOutdatedAndReinstallReplacesOldEntries() throws {
        let old = try HookConfig.install(into: claudeFixture, helperPath: "/old/deskmates-hook", agent: .claude)
        #expect(HookConfig.status(of: try OrderedJSON.parse(old), helperPath: helper, agent: .claude) == .outdated)
        let new = try HookConfig.install(into: old, helperPath: helper, agent: .claude)
        #expect(!new.contains("/old/deskmates-hook"))
        #expect(HookConfig.status(of: try OrderedJSON.parse(new), helperPath: helper, agent: .claude) == .installed)
    }

    @Test func uninstallKeepsForeignHandlerSharingOurGroup() throws {
        let text = """
        {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"x/deskmates-hook --agent claude --event Stop"},{"type":"command","command":"other"}]}]}}
        """
        let out = try #require(try HookConfig.uninstall(from: text))
        let handlers = try OrderedJSON.parse(out)["hooks"]?["Stop"]?.arrayValue?.first?["hooks"]?.arrayValue
        #expect(handlers?.count == 1)
        #expect(handlers?.first?["command"]?.stringValue == "other")
    }

    @Test func uninstallWithoutOurEntriesReturnsTextUnchanged() throws {
        #expect(try HookConfig.uninstall(from: claudeFixture) == claudeFixture)
    }

    @Test func shellQuoting() {
        #expect(HookConfig.shellQuote("/a b/c") == "\"/a b/c\"")
        #expect(HookConfig.shellQuote("/a$b`c\"d") == "\"/a\\$b\\`c\\\"d\"")
    }

    /// Read-only, in memory: the user's real settings file round-trips.
    @Test func realSettingsFilesRoundTrip() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for store in [HookFileStore.claude(home: home), HookFileStore.codex(home: home, environment: [:])] {
            guard let text = try? store.read() else { continue }
            guard (try? OrderedJSON.parse(text)) != nil else { continue }
            let installed = try HookConfig.install(into: text, helperPath: helper, agent: .claude)
            #expect(try HookConfig.install(into: installed, helperPath: helper, agent: .claude) == installed)
            let restored = try #require(try HookConfig.uninstall(from: installed))
            // The real file may already hold Deskmates hooks; uninstall removes those too.
            let baseline = try HookConfig.uninstall(from: text) ?? text
            #expect(try OrderedJSON.parse(restored).semanticallyEqual(try OrderedJSON.parse(baseline)))
        }
    }
}

@Suite struct LineDiffTests {
    @Test func marksAddedAndRemovedLines() {
        let lines = LineDiff.diff("a\nb\nc\n", "a\nx\nc\nd\n")
        #expect(lines.map(\.kind) == [.same, .added, .removed, .same, .added])
        #expect(lines.filter { $0.kind == .added }.map(\.text) == ["x", "d"])
    }
}

@Suite struct HookFileStoreTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "dm-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func writesBackupAndOneTimeOriginal() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HookFileStore(url: dir.appending(path: "settings.json"))
        try "{\"a\": 1}\n".write(to: store.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try #require(try store.write("{\"a\": 2}\n", now: date))
        #expect(first.originalCopyURL?.lastPathComponent == "settings.json.deskmates-original")
        #expect(first.backupURL?.lastPathComponent.hasPrefix("settings.json.deskmates-backup-") == true)
        #expect(try String(contentsOf: first.backupURL!, encoding: .utf8) == "{\"a\": 1}\n")

        let second = try #require(try store.write("{\"a\": 3}\n", now: date.addingTimeInterval(1)))
        #expect(second.originalCopyURL == nil) // only once
        #expect(try String(contentsOf: dir.appending(path: "settings.json.deskmates-original"), encoding: .utf8) == "{\"a\": 1}\n")
        let perms = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        // Same text again: no write, no backup.
        #expect(try store.write("{\"a\": 3}\n") == nil)
    }

    @Test func createsMissingFileWithoutBackup() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HookFileStore(url: dir.appending(path: "sub/hooks.json"))
        #expect(try store.read() == nil)
        let result = try #require(try store.write("{}\n"))
        #expect(result.backupURL == nil && result.originalCopyURL == nil)
        #expect(try store.read() == "{}\n")
    }

    @Test func refusesReadOnlyFile() throws {
        let dir = try tempDir()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dir.appending(path: "settings.json").path)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = HookFileStore(url: dir.appending(path: "settings.json"))
        try "{}\n".write(to: store.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: store.url.path)
        #expect(throws: HookFileStore.StoreError.self) { try store.write("{\"a\": 1}\n") }
        #expect(try store.read() == "{}\n")
    }

    @Test func followsSymlinkAndKeepsIt() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appending(path: "dotfiles-settings.json")
        try "{}\n".write(to: real, atomically: true, encoding: .utf8)
        let link = dir.appending(path: "settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try HookFileStore(url: link).write("{\"a\": 1}\n")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil)
        #expect(try String(contentsOf: real, encoding: .utf8) == "{\"a\": 1}\n")
    }

    @Test func codexHomeIsRespected() {
        let store = HookFileStore.codex(home: URL(fileURLWithPath: "/Users/x"), environment: ["CODEX_HOME": "/tmp/ch"])
        #expect(store.url.path == "/tmp/ch/hooks.json")
        #expect(HookFileStore.codex(home: URL(fileURLWithPath: "/Users/x"), environment: [:]).url.path == "/Users/x/.codex/hooks.json")
    }
}
