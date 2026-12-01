import DeskmatesCore
import Foundation
import Observation
import os

/// Install / uninstall state for each agent's hook file. Nothing is written until the
/// user confirms a `Proposal` in the consent sheet.
@MainActor
@Observable
final class HookManager {
    enum AgentStatus: Equatable {
        case notFound
        case notInstalled
        case installed
        case outdated
        case problem(String)
    }

    struct Proposal: Identifiable {
        enum Action { case install, uninstall }
        let id = UUID()
        let agent: Deskmates.Agent
        let action: Action
        let fileURL: URL
        let fileExists: Bool
        let oldText: String?
        let newText: String
        let diff: [LineDiff.Line]
        var addedLines: Int { diff.filter { $0.kind == .added }.count }
        var removedLines: Int { diff.filter { $0.kind == .removed }.count }
    }

    private(set) var statuses: [Deskmates.Agent: AgentStatus] = [:]
    /// Shown once after a Codex install, until dismissed.
    var showCodexTrustHint = false
    var lastResult: String?

    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "hooks")
    private let paths: DeskmatesPaths

    init(paths: DeskmatesPaths = DeskmatesPaths()) {
        self.paths = paths
        refresh()
    }

    var helperPath: String { paths.installedHookURL.path }

    func store(for agent: Deskmates.Agent) -> HookFileStore {
        switch agent {
        case .claude: .claude()
        case .codex: .codex()
        }
    }

    func refresh() {
        for agent in Deskmates.Agent.allCases {
            statuses[agent] = computeStatus(agent)
        }
    }

    private func computeStatus(_ agent: Deskmates.Agent) -> AgentStatus {
        let store = store(for: agent)
        guard store.agentDirectoryExists else { return .notFound }
        do {
            let root = try HookConfig.parseRoot(try store.read())
            switch HookConfig.status(of: root, helperPath: helperPath, agent: agent) {
            case .notInstalled: return .notInstalled
            case .installed:
                return FileManager.default.isExecutableFile(atPath: helperPath) ? .installed : .outdated
            case .outdated: return .outdated
            }
        } catch {
            return .problem(String(describing: error))
        }
    }

    /// Builds the change without writing anything. Throws for invalid JSON etc.
    func propose(_ action: Proposal.Action, for agent: Deskmates.Agent) throws -> Proposal {
        let store = store(for: agent)
        let old = try store.read()
        let new: String
        switch action {
        case .install:
            new = try HookConfig.install(into: old, helperPath: helperPath, agent: agent)
        case .uninstall:
            new = try HookConfig.uninstall(from: old) ?? ""
        }
        return Proposal(agent: agent, action: action, fileURL: store.url, fileExists: old != nil,
                        oldText: old, newText: new, diff: LineDiff.diff(old ?? "", new))
    }

    /// Writes a confirmed proposal. Re-reads the file first and refuses if it changed
    /// since the user looked at the diff.
    func apply(_ proposal: Proposal) throws {
        let store = store(for: proposal.agent)
        guard try store.read() == proposal.oldText else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey:
                "\(proposal.fileURL.lastPathComponent) changed while this sheet was open. Nothing was written; please try again."])
        }
        if proposal.action == .install {
            try HelperInstaller.installOrUpdate(paths)
        }
        let result = try store.write(proposal.newText)
        if let backup = result?.backupURL {
            lastResult = "Backup saved as \(backup.lastPathComponent)."
        } else {
            lastResult = nil
        }
        if proposal.action == .install && proposal.agent == .codex { showCodexTrustHint = true }
        log.info("\(proposal.action == .install ? "installed" : "removed", privacy: .public) hooks for \(proposal.agent.rawValue, privacy: .public)")
        refresh()
    }

    /// Runs the installed helper with a harmless Notification event so the user can see
    /// it arrive in the Event Log.
    func sendTestEvent(for agent: Deskmates.Agent) {
        let helper = helperPath
        let payload = #"{"hook_event_name":"Notification","session_id":"deskmates-test","message":"Test event from Deskmates Settings"}"#
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: helper)
            process.arguments = ["--agent", agent.rawValue, "--event", "Notification"]
            let stdin = Pipe()
            process.standardInput = stdin
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                stdin.fileHandleForWriting.write(Data(payload.utf8))
                try stdin.fileHandleForWriting.close()
                process.waitUntilExit()
            } catch {}
        }
    }
}
