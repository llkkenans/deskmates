import Foundation
import Testing
@testable import DeskmatesCore

private let helper = "/Users/me/Library/Application Support/Deskmates/bin/deskmates-hook"

@Suite struct UsageTests {
    @Test func parsesStatusLineLimits() throws {
        let json = BridgeCodec.parsePayload(Data(#"""
        {"session_id":"s","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},
         "seven_day":{"used_percentage":41.2,"resets_at":1738857600}}}
        """#.utf8))
        let limits = try #require(UsageLimits.fromStatusLine(json, now: Date(timeIntervalSince1970: 0)))
        #expect(limits.fiveHour == .init(usedPercent: 23.5, resetsAt: Date(timeIntervalSince1970: 1738425600)))
        #expect(limits.sevenDay?.usedPercent == 41.2)
        #expect(limits.source == .statusLine)
        #expect(UsageLimits.fromStatusLine(.object(["session_id": .string("s")]), now: Date()) == nil)
    }

    @Test func parsesAccountUsage() throws {
        let json = BridgeCodec.parsePayload(Data(#"""
        {"five_hour":{"utilization":12.0,"resets_at":"2026-12-02T14:00:00.123456+00:00"},
         "seven_day":{"utilization":55,"resets_at":"2026-12-05T09:00:00Z"},"seven_day_opus":null}
        """#.utf8))
        let limits = try #require(UsageLimits.fromAccountUsage(json, now: Date()))
        #expect(limits.fiveHour?.usedPercent == 12)
        let fiveReset = try #require(limits.fiveHour?.resetsAt)
        #expect(abs(fiveReset.timeIntervalSince(ISO8601DateFormatter().date(from: "2026-12-02T14:00:00Z")!) - 0.123) < 0.001)
        #expect(limits.sevenDay?.resetsAt == ISO8601DateFormatter().date(from: "2026-12-05T09:00:00Z"))
        #expect(UsageLimits.fromAccountUsage(.object(["five_hour": .null]), now: Date()) == nil)
    }

    @Test func passedResetsDropOut() {
        let now = Date()
        let limits = UsageLimits(fiveHour: .init(usedPercent: 90, resetsAt: now.addingTimeInterval(-1)),
                                 sevenDay: .init(usedPercent: 10, resetsAt: now.addingTimeInterval(100)),
                                 source: .account, fetchedAt: now)
        #expect(limits.current(at: now)?.fiveHour == nil)
        #expect(limits.current(at: now)?.sevenDay?.usedPercent == 10)
        #expect(limits.current(at: now.addingTimeInterval(200)) == nil)
    }

    @Test func parsesCredentials() throws {
        let data = Data(#"{"claudeAiOauth":{"accessToken":"tok","refreshToken":"r","expiresAt":2000000000000}}"#.utf8)
        let c = try #require(ClaudeCredentials.parse(data))
        #expect(c.accessToken == "tok")
        #expect(c.isUsable(at: Date(timeIntervalSince1970: 1_999_999_000)))
        #expect(!c.isUsable(at: Date(timeIntervalSince1970: 2_000_000_001)))
        #expect(ClaudeCredentials.parse(Data("{}".utf8)) == nil)
    }

    @Test func refreshRewritesOnlyClaudeTokens() throws {
        let item = Data(#"""
        {"mcpOAuth":{"x|1":{"accessToken":"mcp","n":7}},
         "claudeAiOauth":{"accessToken":"old","refreshToken":"r1","expiresAt":1000,
          "scopes":["user:inference","user:profile"],"subscriptionType":"pro"}}
        """#.utf8)
        let creds = try #require(ClaudeCredentials.parse(item))
        let body = try #require(creds.refreshBody())
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(sent == ["grant_type": "refresh_token", "refresh_token": "r1",
                         "client_id": ClaudeCredentials.clientID, "scope": "user:inference user:profile"])

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let reply = Data(#"{"access_token":"new","refresh_token":"r2","expires_in":28800,"token_type":"Bearer"}"#.utf8)
        let (newItem, newCreds) = try #require(ClaudeCredentials.refreshedItem(item, response: reply, now: now))
        #expect(newCreds.accessToken == "new")
        #expect(newCreds.refreshToken == "r2")
        #expect(newCreds.expiresAt == now.addingTimeInterval(28800))
        let root = try #require(try JSONSerialization.jsonObject(with: newItem) as? [String: Any])
        let mcp = (root["mcpOAuth"] as? [String: Any])?["x|1"] as? [String: Any]
        #expect(mcp?["accessToken"] as? String == "mcp")
        #expect((mcp?["n"] as? NSNumber)?.intValue == 7)
        let oauth = try #require(root["claudeAiOauth"] as? [String: Any])
        #expect(oauth["subscriptionType"] as? String == "pro")
        #expect((oauth["expiresAt"] as? NSNumber)?.int64Value == 2_000_028_800_000)
        // Without a new refresh token the old one stays.
        let noRotate = Data(#"{"access_token":"n2","expires_in":60}"#.utf8)
        #expect(ClaudeCredentials.refreshedItem(item, response: noRotate, now: now)?.credentials.refreshToken == "r1")
        #expect(ClaudeCredentials.refreshedItem(item, response: Data(#"{"error":"invalid_grant"}"#.utf8), now: now) == nil)
    }

    @Test func statusLineCommandRoundTripsTheChain() {
        let original = #"bash ~/.claude/my "line".sh $HOME `x` \n"#
        let command = StatusLineConfig.command(helperPath: helper, chain: original)
        #expect(StatusLineConfig.isOurs(command))
        #expect(StatusLineConfig.chain(in: command) == original)
        #expect(StatusLineConfig.chain(in: StatusLineConfig.command(helperPath: helper, chain: nil)) == nil)
        #expect(!StatusLineConfig.isOurs("bash ~/.claude/statusline.sh"))
    }

    @Test func forwardedPayloadKeepsOnlyLimits() {
        let input: JSONValue = .object(["session_id": .string("s"), "cwd": .string("/secret"),
                                        "rate_limits": .object([:]), "transcript_path": .string("/t")])
        #expect(StatusLineConfig.forwardedPayload(input) == .object(["session_id": .string("s"), "rate_limits": .object([:])]))
    }

    @Test func installWrapsTheUsersStatusLineAndUninstallRestoresIt() throws {
        let text = """
        {
          "statusLine": {
            "type": "command",
            "command": "bash ~/.claude/statusline-command.sh",
            "padding": 0
          }
        }

        """
        let installed = try HookConfig.install(into: text, helperPath: helper, agent: .claude)
        let root = try OrderedJSON.parse(installed)
        let command = try #require(root["statusLine"]?["command"]?.stringValue)
        #expect(command == "\"\(helper)\" --statusline --chain \"bash ~/.claude/statusline-command.sh\"")
        #expect(root["statusLine"]?["padding"] != nil)
        #expect(HookConfig.status(of: root, helperPath: helper, agent: .claude) == .installed)
        // Installing again changes nothing, and a moved helper re-wraps the same original.
        #expect(try HookConfig.install(into: installed, helperPath: helper, agent: .claude) == installed)
        #expect(HookConfig.status(of: root, helperPath: "/other/deskmates-hook", agent: .claude) == .outdated)
        let moved = try HookConfig.install(into: installed, helperPath: "/other/deskmates-hook", agent: .claude)
        #expect(StatusLineConfig.chain(in: try OrderedJSON.parse(moved)["statusLine"]?["command"]?.stringValue ?? "")
                == "bash ~/.claude/statusline-command.sh")

        let restored = try #require(try HookConfig.uninstall(from: installed))
        #expect(restored == text)
    }

    @Test func noStatusLineGetsOursAndUninstallRemovesIt() throws {
        let installed = try HookConfig.install(into: "{}\n", helperPath: helper, agent: .claude)
        let root = try OrderedJSON.parse(installed)
        #expect(root["statusLine"]?["command"]?.stringValue == "\"\(helper)\" --statusline")
        let restored = try #require(try HookConfig.uninstall(from: installed))
        #expect(try OrderedJSON.parse(restored)["statusLine"] == nil)
    }

    @Test func oldInstallWithoutStatusLineIsOutdated() throws {
        // Hooks from an earlier version, status line untouched.
        let installed = try HookConfig.install(into: "{}\n", helperPath: helper, agent: .claude)
        var root = try OrderedJSON.parse(installed)
        root.set("statusLine", .object([("type", .string("command")), ("command", .string("mine.sh"))]))
        #expect(HookConfig.status(of: root, helperPath: helper, agent: .claude) == .outdated)
    }

    @Test func codexIsNotTouched() throws {
        let installed = try HookConfig.install(into: nil, helperPath: helper, agent: .codex)
        #expect(try OrderedJSON.parse(installed)["statusLine"] == nil)
    }
}
