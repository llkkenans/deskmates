import Darwin
import Foundation
import DeskmatesCore

// deskmates-hook: called by Claude Code / Codex hooks.
//
//   deskmates-hook --agent claude|codex --event <HookEventName> [--timeout <hook timeout s>]
//
// Golden rule: never break the agent. Every path exits 0. stdout carries output only
// when the app returned a real allow/deny. stderr stays silent unless DESKMATES_DEBUG=1.
// If the app is not running, crashed or times out, we print nothing and the agent
// falls back to its own terminal prompt.

signal(SIGPIPE, SIG_IGN)

let environment = ProcessInfo.processInfo.environment
let debugEnabled = environment["DESKMATES_DEBUG"] == "1"
let startedAt = DispatchTime.now().uptimeNanoseconds

func debug(_ message: @autoclosure () -> String) {
    guard debugEnabled else { return }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
    FileHandle.standardError.write(Data("[deskmates-hook +\(String(format: "%.1f", ms))ms] \(message())\n".utf8))
}

func finish() -> Never {
    debug("exit 0")
    exit(0)
}

// MARK: Arguments

var agent: String?
var event: String?
var hookTimeoutSeconds = 300
var statusLineMode = false
var chainCommand: String?
do {
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let arg = it.next() {
        switch arg {
        case "--agent": agent = it.next()
        case "--event": event = it.next()
        case "--timeout": hookTimeoutSeconds = it.next().flatMap(Int.init) ?? hookTimeoutSeconds
        case "--statusline": statusLineMode = true
        case "--chain": chainCommand = it.next()
        case "--version":
            print("deskmates-hook protocol \(Deskmates.protocolVersion)")
            exit(0)
        default: break
        }
    }
}
if statusLineMode { runStatusLine(chain: chainCommand) }
guard let agent, let event, !agent.isEmpty, !event.isEmpty else {
    debug("missing --agent/--event")
    finish()
}

// MARK: Read stdin (capped at 1 MB)

let stdinCap = 1 << 20
var input = Data()
var truncated = false
if isatty(STDIN_FILENO) == 0 {
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
        let n = read(STDIN_FILENO, &chunk, chunk.count)
        if n < 0 { if errno == EINTR { continue } else { break } }
        if n == 0 { break }
        if input.count + n > stdinCap {
            truncated = true // keep draining so the writer never blocks, but drop the bytes
            continue
        }
        input.append(contentsOf: chunk[0..<n])
    }
}
debug("read \(input.count) bytes\(truncated ? " (truncated)" : "")")

let payload: JSONValue = truncated
    ? .object(["_deskmates_truncated": .bool(true)])
    : BridgeCodec.parsePayload(input)

// A truncated payload cannot be shown faithfully, so it is never offered for approval.
let blocking = HookEvents.isBlocking(event) && !truncated

// MARK: Environment snapshot (for "jump to terminal")

var env: [String: String] = ["ppid": String(getppid())]
for key in ["TERM_PROGRAM", "TERM_PROGRAM_VERSION", "ITERM_SESSION_ID", "TMUX", "TMUX_PANE",
            "__CFBundleIdentifier", "VSCODE_PID", "GHOSTTY_RESOURCES_DIR", "PWD",
            "CLAUDE_CODE_HOST_SESSION_ID"] {
    if let value = environment[key] { env[key] = value }
}

// MARK: Send

let request = BridgeRequest(agent: agent, event: event, blocking: blocking, payload: payload, env: env)
guard let line = try? BridgeCodec.encodeLine(request) else { finish() }

let socketPath = environment["DESKMATES_SOCKET"] ?? DeskmatesPaths().socketURL.path
guard let fd = UnixSocket.connect(path: socketPath, timeoutMs: 150) else {
    debug("app not reachable at \(socketPath)")
    finish()
}
guard UnixSocket.writeAll(fd, line, timeoutMs: 500) else {
    debug("write failed")
    close(fd)
    finish()
}
debug("sent \(event) id=\(request.id) blocking=\(blocking)")

guard blocking else {
    close(fd)
    finish()
}

// MARK: Wait for the decision (blocking events only)

let waitMs = max(1, hookTimeoutSeconds - 5) * 1000
let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(waitMs) * 1_000_000
while true {
    let now = DispatchTime.now().uptimeNanoseconds
    guard now < deadline else { debug("timed out"); break }
    let remaining = Int((deadline - now) / 1_000_000)
    guard let replyLine = UnixSocket.readLine(fd, timeoutMs: remaining) else {
        debug("no reply (timeout or socket closed)")
        break
    }
    guard let reply = try? BridgeCodec.decode(BridgeReply.self, from: replyLine) else { continue }
    guard reply.id == request.id else { continue }
    debug("decision \(reply.decision.rawValue)")
    // Answers to a question go back as the tool's input with `answers` filled in.
    let updatedInput = reply.answers.flatMap { answers in
        payload["tool_input"].flatMap { AgentQuestion.answeredInput($0, answers: answers) }
    }
    if let output = HookOutput.permissionRequest(agent: request.agentKind,
                                                 decision: reply.decision,
                                                 message: reply.message,
                                                 updatedInput: updatedInput) {
        FileHandle.standardOutput.write(Data((output + "\n").utf8))
    }
    break
}
close(fd)
finish()

// MARK: Status line mode
//
//   deskmates-hook --statusline [--chain "<the user's own status line command>"]
//
// Claude Code runs this as its status line. It forwards only `rate_limits` (plan usage) to the
// app, then runs the user's own status line with the same input and passes its output and exit
// code through, so the terminal looks exactly as before.

func readAllStdin() -> Data {
    var data = Data()
    guard isatty(STDIN_FILENO) == 0 else { return data }
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
        let n = read(STDIN_FILENO, &chunk, chunk.count)
        if n < 0 { if errno == EINTR { continue } else { break } }
        if n == 0 { break }
        if data.count < (1 << 20) { data.append(contentsOf: chunk[0..<n]) }
    }
    return data
}

func runStatusLine(chain: String?) -> Never {
    let input = readAllStdin()
    let payload = StatusLineConfig.forwardedPayload(BridgeCodec.parsePayload(input))
    if payload["rate_limits"] != nil {
        let request = BridgeRequest(agent: "claude", event: StatusLineConfig.event, blocking: false,
                                    payload: payload, env: [:])
        let socketPath = environment["DESKMATES_SOCKET"] ?? DeskmatesPaths().socketURL.path
        if let line = try? BridgeCodec.encodeLine(request),
           let fd = UnixSocket.connect(path: socketPath, timeoutMs: 100) {
            _ = UnixSocket.writeAll(fd, line, timeoutMs: 200)
            close(fd)
            debug("forwarded rate limits")
        }
    }
    guard let chain, !chain.isEmpty else { exit(0) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", chain]
    let stdin = Pipe()
    process.standardInput = stdin
    // stdout and stderr stay ours, so the chained command writes straight to Claude Code.
    do {
        try process.run()
    } catch {
        debug("chain failed: \(error)")
        exit(0)
    }
    try? stdin.fileHandleForWriting.write(contentsOf: input)
    try? stdin.fileHandleForWriting.close()
    process.waitUntilExit()
    exit(process.terminationStatus)
}
