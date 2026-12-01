import Foundation
import Testing
@testable import DeskmatesCore

@Suite struct BridgeProtocolTests {
    let samplePayload = #"{"session_id":"t1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls\nls -la"},"n":3,"ok":true,"x":null}"#

    @Test func requestRoundTripsAsSingleLine() throws {
        let payload = BridgeCodec.parsePayload(Data(samplePayload.utf8))
        let request = BridgeRequest(id: "abc", agent: "claude", event: "PreToolUse", blocking: false,
                                    payload: payload, env: ["TERM_PROGRAM": "ghostty", "ppid": "42"])
        let line = try BridgeCodec.encodeLine(request)

        #expect(line.last == 0x0A)
        #expect(line.dropLast().contains(0x0A) == false, "newlines inside strings must be escaped")

        let decoded = try BridgeCodec.decode(BridgeRequest.self, from: line.dropLast())
        #expect(decoded == request)
        #expect(decoded.payload["tool_input"]?["command"]?.stringValue == "ls\nls -la")
        #expect(decoded.payload["ok"]?.boolValue == true)
        #expect(decoded.payload["x"] == .null)
        #expect(decoded.agentKind == .claude)
    }

    @Test func wireFormatHasExpectedKeys() throws {
        let request = BridgeRequest(id: "abc", agent: "codex", event: "PermissionRequest", blocking: true,
                                    payload: .object([:]), env: [:])
        let line = try BridgeCodec.encodeLine(request)
        let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(object["v"] as? Int == 1)
        #expect(object["id"] as? String == "abc")
        #expect(object["agent"] as? String == "codex")
        #expect(object["event"] as? String == "PermissionRequest")
        #expect(object["blocking"] as? Bool == true)
        #expect(object["payload"] is [String: Any])
        #expect(object["env"] is [String: Any])
    }

    @Test func invalidPayloadIsKeptAsRawText() {
        let payload = BridgeCodec.parsePayload(Data("not json".utf8))
        #expect(payload["_raw"]?.stringValue == "not json")
        #expect(BridgeCodec.parsePayload(Data()) == .object([:]))
    }

    @Test func replyDecoding() throws {
        let allow = try BridgeCodec.decode(BridgeReply.self, from: Data(#"{"id":"a","decision":"allow"}"#.utf8))
        #expect(allow == BridgeReply(id: "a", decision: .allow))

        let deny = try BridgeCodec.decode(BridgeReply.self,
                                          from: Data(#"{"id":"a","decision":"deny","message":"no"}"#.utf8))
        #expect(deny.decision == .deny && deny.message == "no")

        let weird = try BridgeCodec.decode(BridgeReply.self, from: Data(#"{"id":"a","decision":"maybe"}"#.utf8))
        #expect(weird.decision == BridgeDecision.none, "unknown decisions must never become allow")

        let reencoded = try BridgeCodec.encodeLine(deny)
        #expect(try BridgeCodec.decode(BridgeReply.self, from: reencoded.dropLast()) == deny)
    }

    @Test func onlyPermissionRequestBlocks() {
        #expect(HookEvents.isBlocking("PermissionRequest"))
        for event in ["PreToolUse", "PostToolUse", "Notification", "Stop", "SessionStart", "permissionrequest"] {
            #expect(HookEvents.isBlocking(event) == false)
        }
    }

    @Test func claudeAllowOutputIsExact() {
        #expect(HookOutput.permissionRequest(agent: .claude, decision: .allow, message: nil)
                == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#)
    }

    @Test func denyOutputIsExactAndEscaped() throws {
        #expect(HookOutput.permissionRequest(agent: .claude, decision: .deny, message: nil)
                == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Deskmates"}}}"#)

        let tricky = "Say \"no\"\nand C:\\path /tmp"
        let out = try #require(HookOutput.permissionRequest(agent: .codex, decision: .deny, message: tricky))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
        let hso = try #require(object["hookSpecificOutput"] as? [String: Any])
        let decision = try #require(hso["decision"] as? [String: Any])
        #expect(decision["message"] as? String == tricky)
        #expect(decision.keys.sorted() == ["behavior", "message"], "no updatedInput/interrupt for Codex")
    }

    @Test func noneProducesNoOutput() {
        #expect(HookOutput.permissionRequest(agent: .claude, decision: .none, message: "x") == nil)
    }

    @Test func lineBufferSplitsAcrossChunks() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("{\"a\":".utf8)).isEmpty)
        let lines = buffer.append(Data("1}\n{\"b\":2}\n{\"c\"".utf8))
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == [#"{"a":1}"#, #"{"b":2}"#])
        #expect(buffer.append(Data(":3}\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == [#"{"c":3}"#])
    }

    @Test func lineBufferDropsOversizedLines() {
        var buffer = LineBuffer(maxLineLength: 8)
        let lines = buffer.append(Data("0123456789abc\nok\n".utf8))
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["ok"])
        #expect(buffer.droppedLines == 1)
    }

    @Test func socketAddressRejectsLongPaths() {
        #expect(UnixSocket.address(for: "/tmp/x.sock") != nil)
        #expect(UnixSocket.address(for: "/" + String(repeating: "a", count: 200)) == nil)
    }
}
