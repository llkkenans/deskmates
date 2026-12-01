import DeskmatesCore
import Foundation
import Observation

/// Debug model behind the Event Log window: every raw bridge request, newest first.
@MainActor
@Observable
final class EventLog {
    enum Status: Equatable {
        case info
        case pending
        case answered(BridgeDecision)
        /// The helper hung up before we answered (answered in terminal, timed out, killed).
        case abandoned
    }

    struct Entry: Identifiable {
        let id = UUID()
        let receivedAt: Date
        let request: BridgeRequest
        let connectionID: BridgeServer.ConnectionID
        var status: Status

        var summary: String {
            let payload = request.payload
            if let tool = payload["tool_name"]?.stringValue {
                if let command = payload["tool_input"]?["command"]?.stringValue {
                    return "\(tool): \(command)"
                }
                if let path = payload["tool_input"]?["file_path"]?.stringValue {
                    return "\(tool): \(path)"
                }
                return tool
            }
            if let message = payload["message"]?.stringValue { return message }
            if let prompt = payload["prompt"]?.stringValue { return prompt }
            if let cwd = payload["cwd"]?.stringValue { return cwd }
            return ""
        }
    }

    static let capacity = 500

    private(set) var entries: [Entry] = []
    var bridgeStatus = "Starting…"

    /// Wired by the app delegate; used to answer blocking requests.
    var sendReply: ((BridgeReply, BridgeServer.ConnectionID) -> Void)?
    /// Routes an answer through the session store. Returns false if the store does not know
    /// the request (e.g. a payload without session_id); then we reply directly.
    var answerThroughSessions: ((String, BridgeDecision, String?) -> Bool)?

    var pendingCount: Int { entries.filter { $0.status == .pending }.count }

    func receive(_ request: BridgeRequest, connection: BridgeServer.ConnectionID) {
        let entry = Entry(receivedAt: Date(), request: request, connectionID: connection,
                          status: request.blocking ? .pending : .info)
        entries.insert(entry, at: 0)
        trim()
    }

    func connectionClosed(_ connection: BridgeServer.ConnectionID) {
        for index in entries.indices where entries[index].connectionID == connection
            && entries[index].status == .pending {
            entries[index].status = .abandoned
        }
    }

    func answer(_ entryID: Entry.ID, _ decision: BridgeDecision, message: String? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }),
              entries[index].status == .pending else { return }
        let entry = entries[index]
        entries[index].status = .answered(decision)
        if answerThroughSessions?(entry.request.id, decision, message) == true { return }
        sendReply?(BridgeReply(id: entry.request.id, decision: decision, message: message), entry.connectionID)
    }

    /// The session store answered or released a request (card, hotkey, or Stop/SessionEnd).
    func markResolved(requestID: String, decision: BridgeDecision?) {
        for index in entries.indices where entries[index].request.id == requestID
            && entries[index].status == .pending {
            entries[index].status = decision.map { $0 == .none ? .abandoned : .answered($0) } ?? .abandoned
        }
    }

    func clear() {
        // Keep pending requests: dropping them would leave a helper waiting with no UI.
        entries.removeAll { $0.status != .pending }
    }

    private func trim() {
        guard entries.count > Self.capacity else { return }
        // Never evict a pending request.
        var excess = entries.count - Self.capacity
        var index = entries.count - 1
        while excess > 0 && index >= 0 {
            if entries[index].status != .pending { entries.remove(at: index); excess -= 1 }
            index -= 1
        }
    }
}
