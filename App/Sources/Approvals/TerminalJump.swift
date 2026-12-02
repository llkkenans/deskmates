import AppKit
import DeskmatesCore
import os

/// Brings a session's own window forward: the Claude desktop conversation, the iTerm2 or
/// Terminal tab, the tmux pane, the editor window with the project. Falls back to the app.
@MainActor
protocol TerminalFocuser {
    /// Returns false when it could not find anything to bring forward.
    func focus(_ session: Session) -> Bool
}

@MainActor
struct AppActivationFocuser: TerminalFocuser {
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "jump")

    func focus(_ session: Session) -> Bool {
        guard let target = JumpTarget.plan(for: session) else {
            log.info("no window known for \(session.id.description, privacy: .public)")
            return false
        }
        log.info("jump \(session.id.description, privacy: .public) -> \(String(describing: target), privacy: .public)")
        switch target {
        case .claudeDesktop(let url):
            return NSWorkspace.shared.open(url)
        case .iTerm(let id):
            return runScript(JumpTarget.iTermScript(sessionID: id)) || activate("com.googlecode.iterm2")
        case .terminalTab(let ppid):
            if let tty = Self.tty(of: ppid), let script = JumpTarget.terminalScript(tty: tty), runScript(script) {
                return true
            }
            return activate("com.apple.Terminal")
        case .tmux(let pane, let host):
            Self.selectTmuxPane(pane)
            return host.map(activate) ?? true
        case .editor(let bundleID, let folder):
            // Opening the folder with the editor brings the window that has it open forward.
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: app, configuration: configuration)
            return true
        case .app(let bundleID):
            return activate(bundleID)
        }
    }

    private func activate(_ bundleID: String) -> Bool {
        // openApplication activates reliably from a background (menu bar) app on macOS 14+,
        // where NSRunningApplication.activate() is only a polite request.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            log.info("app \(bundleID, privacy: .public) is not installed")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return true
    }

    /// True if the script ran and returned true. The first run asks for Automation permission.
    private func runScript(_ source: String) -> Bool {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            log.info("jump script failed: \(error[NSAppleScript.errorMessage] as? String ?? "?", privacy: .public)")
            return false
        }
        return result?.booleanValue ?? false
    }

    /// The controlling terminal of the agent process, like "/dev/ttys003".
    private static func tty(of pid: Int32) -> String? {
        guard let output = run("/bin/ps", ["-o", "tty=", "-p", String(pid)]) else { return nil }
        let name = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "??" else { return nil }
        return "/dev/" + name
    }

    private static func selectTmuxPane(_ pane: String) {
        let candidates = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
        guard let tmux = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        _ = run(tmux, ["switch-client", "-t", pane])
        _ = run(tmux, ["select-window", "-t", pane])
        _ = run(tmux, ["select-pane", "-t", pane])
    }

    @discardableResult
    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
