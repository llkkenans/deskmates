import Foundation
import DeskmatesCore

// deskmates-hook — called by Claude Code / Codex hooks.
//
// Golden rule: never break the agent. Whatever happens, exit 0, print nothing
// to stdout unless we have a real decision, and nothing to stderr unless
// DESKMATES_DEBUG=1.
//
// M0: skeleton only. Drains stdin and exits. The bridge lands in M1.

let arguments = CommandLine.arguments.dropFirst()

if arguments.contains("--version") {
    print("deskmates-hook \(Deskmates.protocolVersion)")
    exit(0)
}

_ = FileHandle.standardInput.readDataToEndOfFile()
exit(0)
