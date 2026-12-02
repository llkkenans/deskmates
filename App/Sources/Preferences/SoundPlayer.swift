import AppKit
import DeskmatesCore

/// Short, soft sounds for what matters: a request, a question, a finished turn, a failure.
/// Played on state changes only. Each sound can be turned off on its own.
@MainActor
final class SoundPlayer {
    enum Sound: String, CaseIterable, Identifiable {
        case request, question, done, error, enter

        var id: String { rawValue }

        /// Shown in Settings.
        var title: String {
            switch self {
            case .request: "Needs approval".loc
            case .question: "Asks a question".loc
            case .done: "Finished".loc
            case .error: "Failed".loc
            case .enter: "Agent arrived".loc
            }
        }

        var prefKey: String { "sounds.\(rawValue).enabled" }

        /// Arrivals are off by default: the Claude app starts spare sessions on its own,
        /// and a sound for those would come out of nowhere.
        var onByDefault: Bool { self != .enter }
    }

    private var cache: [Sound: NSSound] = [:]

    private var enabled: Bool { UserDefaults.standard.object(forKey: PrefKey.soundsEnabled) as? Bool ?? true }
    private var volume: Float {
        Float(UserDefaults.standard.object(forKey: PrefKey.soundsVolume) as? Double ?? 0.5)
    }

    static func isOn(_ sound: Sound) -> Bool {
        UserDefaults.standard.object(forKey: sound.prefKey) as? Bool ?? sound.onByDefault
    }

    func handle(old: SessionsState, new: SessionsState) {
        guard enabled else { return }
        let oldRequests = Set(old.pendingRequests.map(\.1.id))
        if let (_, request) = new.pendingRequests.first(where: { !oldRequests.contains($0.1.id) }) {
            play(request.toolName == AgentQuestion.toolName ? .question : .request)
            return
        }
        for session in new.sessions {
            let before = old[session.id]
            // Only a failed turn (sticky error), not a single failed tool call that recovers.
            if session.state == .error, session.stateDeadline == nil, before?.state != .error { play(.error); return }
            if session.state == .done, let before, before.state != .done { play(.done); return }
            if before == nil, session.state == .entering { play(.enter); return }
        }
    }

    /// `force` plays it even when sounds are off (the Play buttons in Settings).
    func play(_ sound: Sound, force: Bool = false) {
        guard force || (enabled && Self.isOn(sound)) else { return }
        let player = cache[sound] ?? Bundle.main.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "Sounds")
            .flatMap { NSSound(contentsOf: $0, byReference: true) }
        guard let player else { return }
        cache[sound] = player
        player.stop()
        player.volume = volume
        player.play()
    }
}
