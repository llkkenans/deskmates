import DeskmatesCore
import SwiftUI

/// Debug window: raw bridge events, with Allow / Deny for pending PermissionRequests.
struct EventLogView: View {
    @Bindable var log: EventLog
    @State private var selection: EventLog.Entry.ID?

    var body: some View {
        VSplitView {
            list
                .frame(minHeight: 180)
            detail
                .frame(minHeight: 120)
        }
        .frame(minWidth: 640, minHeight: 420)
        .toolbar {
            ToolbarItem(placement: .status) {
                Text(log.bridgeStatus.loc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ToolbarItem {
                Button("Clear") { log.clear() }
                    .disabled(log.entries.isEmpty)
            }
        }
    }

    private var list: some View {
        Table(log.entries, selection: $selection) {
            TableColumn("Time") { entry in
                Text(entry.receivedAt, format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 96, max: 110)

            TableColumn("Agent") { entry in
                Text(entry.request.agent)
                    .font(.system(.caption, design: .monospaced))
            }
            .width(min: 48, ideal: 56, max: 70)

            TableColumn("Event") { entry in
                Text(entry.request.event)
                    .font(.system(.caption, design: .monospaced))
                    .fontWeight(entry.request.blocking ? .semibold : .regular)
            }
            .width(min: 110, ideal: 140, max: 190)

            TableColumn("Detail") { entry in
                Text(entry.summary)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.summary)
            }

            TableColumn("") { entry in
                StatusCell(entry: entry, log: log)
            }
            .width(min: 130, ideal: 140, max: 160)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = selection, let entry = log.entries.first(where: { $0.id == id }) {
            ScrollView {
                Text(rawText(entry))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        } else {
            Text(log.entries.isEmpty ? "Waiting for hook events…" : "Select an event to see its payload.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rawText(_ entry: EventLog.Entry) -> String {
        let r = entry.request
        let envLines = r.env.keys.sorted().map { "  \($0) = \(r.env[$0] ?? "")" }.joined(separator: "\n")
        return """
        id: \(r.id)   v\(r.v)   blocking: \(r.blocking)   connection: \(entry.connectionID)

        payload:
        \(r.payload.prettyPrinted())

        env:
        \(envLines)
        """
    }
}

private struct StatusCell: View {
    let entry: EventLog.Entry
    let log: EventLog

    var body: some View {
        switch entry.status {
        case .info:
            EmptyView()
        case .pending:
            HStack(spacing: 6) {
                Button("Deny") { log.answer(entry.id, .deny) }
                Button("Allow") { log.answer(entry.id, .allow) }
            }
            .controlSize(.small)
        case .answered(let decision):
            Text(decision == .allow ? "Allowed" : decision == .deny ? "Denied" : "No decision")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .abandoned:
            Text("Answered elsewhere")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
