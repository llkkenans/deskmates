import DeskmatesCore
import SwiftUI

struct AgentsSettingsView: View {
    @Bindable var hooks: HookManager
    @State private var proposal: HookManager.Proposal?
    @State private var errorMessage: String?
    @State private var revision = 0

    var body: some View {
        Form {
            ForEach(Deskmates.Agent.allCases, id: \.self) { agent in
                Section {
                    Toggle("Track \(agent.displayName) sessions", isOn: enabledBinding(agent))
                    AgentRow(agent: agent,
                             status: hooks.statuses[agent] ?? .notFound,
                             fileURL: hooks.store(for: agent).url,
                             onInstall: { open(.install, agent) },
                             onUninstall: { open(.uninstall, agent) },
                             onTest: { hooks.sendTestEvent(for: agent) })
                    if agent == .codex && hooks.showCodexTrustHint {
                        CodexTrustHint { hooks.showCodexTrustHint = false }
                    }
                } header: {
                    Text(agent.displayName)
                }
            }

            Section {
                Text("Sessions that are already running pick up hook changes after you restart them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let result = hooks.lastResult {
                    Text(result.loc)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { hooks.refresh() }
        .sheet(item: $proposal) { proposal in
            ConsentSheet(proposal: proposal,
                         onCancel: { self.proposal = nil },
                         onConfirm: { confirm(proposal) })
        }
        .alert("Deskmates could not change the file",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// Off: Deskmates ignores this agent's events (approval requests go straight back to the
    /// terminal). The hooks stay installed.
    private func enabledBinding(_ agent: Deskmates.Agent) -> Binding<Bool> {
        Binding(get: { _ = revision; return UserDefaults.standard.object(forKey: PrefKey.agentEnabled(agent)) as? Bool ?? true },
                set: { UserDefaults.standard.set($0, forKey: PrefKey.agentEnabled(agent)); revision += 1 })
    }

    private func open(_ action: HookManager.Proposal.Action, _ agent: Deskmates.Agent) {
        do {
            proposal = try hooks.propose(action, for: agent)
        } catch {
            errorMessage = String(describing: error)
            hooks.refresh()
        }
    }

    private func confirm(_ proposal: HookManager.Proposal) {
        self.proposal = nil
        do { try hooks.apply(proposal) } catch {
            errorMessage = error.localizedDescription
            hooks.refresh()
        }
    }
}

private struct AgentRow: View {
    let agent: Deskmates.Agent
    let status: HookManager.AgentStatus
    let fileURL: URL
    let onInstall: () -> Void
    let onUninstall: () -> Void
    let onTest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(statusText)
                    }
                    Text(abbreviated(fileURL.path))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                buttons
            }
            if case .problem(let message) = status {
                Text(message.loc)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var buttons: some View {
        switch status {
        case .notFound, .notInstalled:
            Button("Install Hooks…", action: onInstall)
        case .outdated:
            Button("Remove…", action: onUninstall)
            Button("Update Hooks…", action: onInstall)
        case .installed:
            Button("Send Test Event", action: onTest)
            Button("Remove…", action: onUninstall)
        case .problem:
            EmptyView()
        }
    }

    private var statusText: String {
        switch status {
        case .notFound: String(localized: "\(agent.displayName) not found on this Mac")
        case .notInstalled: String(localized: "Hooks not installed")
        case .installed: agent == .codex ? String(localized: "Installed – needs trust in Codex /hooks") : String(localized: "Installed")
        case .outdated: String(localized: "Hooks need an update")
        case .problem: String(localized: "Cannot read the hook file")
        }
    }

    private var statusColor: Color {
        switch status {
        case .installed: .green
        case .outdated, .problem: .orange
        case .notFound, .notInstalled: .secondary.opacity(0.5)
        }
    }
}

private struct CodexTrustHint: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("One more step in Codex")
                .font(.headline)
            Text("Open Codex and run **/hooks**, then trust the Deskmates hooks. Codex skips untrusted hooks.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done", action: onDismiss)
            }
        }
        .padding(.vertical, 4)
    }
}

func abbreviated(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

extension Deskmates.Agent {
    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }
}
