import AppKit
import DeskmatesCore

/// Optional, short, soft sounds (off by default). Played on state changes only.
@MainActor
final class SoundPlayer {
    enum Sound: String, CaseIterable { case request, done, enter }

    private var cache: [Sound: NSSound] = [:]

    private var enabled: Bool { UserDefaults.standard.bool(forKey: PrefKey.soundsEnabled) }
    private var volume: Float {
        Float(UserDefaults.standard.object(forKey: PrefKey.soundsVolume) as? Double ?? 0.5)
    }

    func handle(old: SessionsState, new: SessionsState) {
        guard enabled else { return }
        let oldRequests = Set(old.pendingRequests.map(\.1.id))
        if new.pendingRequests.contains(where: { !oldRequests.contains($0.1.id) }) {
            play(.request)
            return
        }
        for session in new.sessions {
            let before = old[session.id]
            if before == nil, session.state == .entering { play(.enter); return }
            if session.state == .done, let before, before.state != .done { play(.done); return }
        }
    }

    func play(_ sound: Sound, force: Bool = false) {
        guard force || enabled else { return }
        let player = cache[sound] ?? Bundle.main.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "Sounds")
            .flatMap { NSSound(contentsOf: $0, byReference: true) }
        guard let player else { return }
        cache[sound] = player
        player.stop()
        player.volume = volume
        player.play()
    }
}
