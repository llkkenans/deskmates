import DeskmatesCore
import Foundation
import Observation
import os

/// App-side owner of `SessionsState`. Feeds bridge traffic into the pure reducer, performs its
/// effects, and arms one one-shot timer for the next deadline (no polling; nothing is
/// scheduled when there are no sessions).
@MainActor
@Observable
final class SessionStore {
    private(set) var state = SessionsState()

    /// Called after every state change (menu bar refresh).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Sends a reply to a waiting helper.
    @ObservationIgnored var sendReply: ((BridgeReply, BridgeServer.ConnectionID) -> Void)?
    /// A pending request ended: answered in the app (decision), or released/abandoned (nil or .none).
    @ObservationIgnored var onRequestResolved: ((String, BridgeDecision?) -> Void)?
    /// Every state change with the state before it (stats, sounds).
    @ObservationIgnored var onTransition: ((_ old: SessionsState, _ new: SessionsState, _ now: Date) -> Void)?
    /// I answered a request in Deskmates (allow or deny) for this agent.
    @ObservationIgnored var onDecision: ((Deskmates.Agent, BridgeDecision) -> Void)?

    @ObservationIgnored private let env: SessionEnvironment
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var connectionByRequest: [String: BridgeServer.ConnectionID] = [:]
    @ObservationIgnored private var requestByConnection: [BridgeServer.ConnectionID: String] = [:]
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var armedFor: Date?
    @ObservationIgnored private let log = Logger(subsystem: Deskmates.logSubsystem, category: "sessions")

    init(env: SessionEnvironment = .live, clock: @escaping () -> Date = Date.init) {
        self.env = env
        self.clock = clock
    }

    func receive(_ request: BridgeRequest, connection: BridgeServer.ConnectionID) {
        if request.blocking {
            connectionByRequest[request.id] = connection
            requestByConnection[connection] = request.id
        }
        send(.hook(request))
    }

    func connectionClosed(_ connection: BridgeServer.ConnectionID) {
        guard let requestID = requestByConnection.removeValue(forKey: connection) else { return }
        connectionByRequest[requestID] = nil
        send(.connectionClosed(requestID: requestID))
        onRequestResolved?(requestID, nil)
    }

    /// Returns false if the request is not pending in any session.
    @discardableResult
    func answer(requestID: String, decision: BridgeDecision, message: String? = nil,
                answers: [String: String]? = nil) -> Bool {
        guard let request = state.sessions.lazy.flatMap(\.pendingRequests).first(where: { $0.id == requestID }) else {
            return false
        }
        // A question needs answers: a bare Allow (a hotkey, an old button) would answer nothing.
        if decision == .allow, answers == nil,
           AgentQuestion.parse(toolName: request.toolName, input: request.toolInput) != nil {
            return false
        }
        send(.answered(requestID: requestID, decision: decision, message: message, answers: answers))
        return true
    }

    // MARK: -

    private func send(_ input: SessionInput) {
        let now = clock()
        let (next, effects) = SessionReducer.reduce(state, input, now: now, env: env)
        for effect in effects { perform(effect) }
        if next != state {
            let old = state
            state = next
            onTransition?(old, next, now)
            let summary = next.sessions.map { "\($0.id)=\($0.state.label)" }.joined(separator: ", ")
            let mood = next.mood.map { "\($0)" } ?? "none"
            log.debug("mood=\(mood, privacy: .public) [\(summary, privacy: .public)]")
            onChange?()
        }
        armTimer(now: now)
    }

    private func perform(_ effect: SessionEffect) {
        switch effect {
        case .reply(let requestID, let decision, let message, let answers):
            if decision != .none,
               let session = state.sessions.first(where: { $0.pendingRequests.contains { $0.id == requestID } }) {
                onDecision?(session.agent, decision)
            }
            guard let connection = connectionByRequest.removeValue(forKey: requestID) else { return }
            requestByConnection[connection] = nil
            sendReply?(BridgeReply(id: requestID, decision: decision, message: message, answers: answers), connection)
            onRequestResolved?(requestID, decision)
        }
    }

    private func armTimer(now: Date) {
        let wake = SessionReducer.nextWake(state, now: now, env: env)
        guard wake != armedFor else { return }
        timer?.cancel()
        timer = nil
        armedFor = wake
        guard let wake else { return }

        let delay = max(0, wake.timeIntervalSince(now))
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + delay, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                self.armedFor = nil
                self.send(.tick)
            }
        }
        source.resume()
        timer = source
        log.debug("next wake in \(delay, format: .fixed(precision: 1)) s")
    }
}
