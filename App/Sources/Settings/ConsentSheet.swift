import DeskmatesCore
import SwiftUI

/// Shows exactly what will change in the agent's config file before anything is written.
struct ConsentSheet: View {
    let proposal: HookManager.Proposal
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var isInstall: Bool { proposal.action == .install }
    private var fileName: String { proposal.fileURL.lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                (isInstall ? Text("Add Deskmates hooks to \(proposal.agent.displayName)?")
                           : Text("Remove Deskmates hooks from \(proposal.agent.displayName)?"))
                    .font(.title3.weight(.semibold))
                Text(explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Text(abbreviated(proposal.fileURL.path))
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Spacer()
                Text("+\(proposal.addedLines)").foregroundStyle(.green)
                Text("−\(proposal.removedLines)").foregroundStyle(.red)
            }
            .font(.callout.monospacedDigit())

            DiffView(lines: proposal.diff)
                .frame(minHeight: 240, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                if proposal.fileExists {
                    Text("A backup is saved next to it first (\(fileName).deskmates-backup-…). Other tools' settings are left as they are.")
                } else {
                    Text("The file does not exist yet, so Deskmates will create it.")
                }
                if isInstall {
                    Text("If Deskmates is not running, the hooks do nothing and \(proposal.agent.displayName) asks in the terminal as usual.")
                }
                Text("Sessions that are already running pick up the change after you restart them.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(isInstall ? String(localized: "Install") : String(localized: "Remove"), action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 600)
    }

    private var explanation: String {
        let events = HookConfig.events(for: proposal.agent).count
        return isInstall
            ? String(localized: "Deskmates adds \(events) hook entries so it can see what \(proposal.agent.displayName) is doing and answer permission requests when you ask it to. It never approves anything on its own.")
            : String(localized: "Only the entries that point to deskmates-hook are removed. Everything else stays.")
    }
}

/// Unified diff with long unchanged stretches folded.
private struct DiffView: View {
    let lines: [LineDiff.Line]

    private enum Row: Identifiable {
        case line(LineDiff.Line)
        case fold(id: Int, count: Int)
        var id: Int {
            switch self {
            case .line(let l): l.id
            case .fold(let id, _): -1 - id
            }
        }
    }

    private var rows: [Row] {
        let context = 3
        let changed = lines.indices.filter { lines[$0].kind != .same }
        var keep = Set<Int>()
        for i in changed { for j in max(0, i - context)...min(lines.count - 1, i + context) { keep.insert(j) } }
        var rows: [Row] = []
        var hidden = 0
        for (i, line) in lines.enumerated() {
            if keep.contains(i) {
                if hidden > 0 { rows.append(.fold(id: i, count: hidden)); hidden = 0 }
                rows.append(.line(line))
            } else {
                hidden += 1
            }
        }
        if hidden > 0 { rows.append(.fold(id: lines.count, count: hidden)) }
        return rows
    }

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    switch row {
                    case .line(let line):
                        HStack(spacing: 8) {
                            Text(symbol(line.kind))
                                .foregroundStyle(color(line.kind))
                                .frame(width: 10, alignment: .center)
                            Text(line.text.isEmpty ? " " : line.text)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(background(line.kind))
                    case .fold(_, let count):
                        Text(count == 1 ? String(localized: "1 unchanged line") : String(localized: "\(count) unchanged lines"))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 3)
                    }
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }

    private func symbol(_ kind: LineDiff.Kind) -> String {
        switch kind { case .same: " "; case .added: "+"; case .removed: "−" }
    }

    private func color(_ kind: LineDiff.Kind) -> Color {
        switch kind { case .same: .secondary; case .added: .green; case .removed: .red }
    }

    private func background(_ kind: LineDiff.Kind) -> Color {
        switch kind {
        case .same: .clear
        case .added: .green.opacity(0.12)
        case .removed: .red.opacity(0.12)
        }
    }
}
