import Foundation

/// Fixed logical geometry of the studio, in scene pixels (scaled by an integer factor on screen).
public enum StudioLayout {
    public static let width = 192
    public static let height = 108
    public static let deskCount = 4

    public static let wallBottom = 58      // skirting runs 58..<61, floor below
    public static let floorTop = 61
    public static let deskY = 47           // desk tile top (its surface is 6 px lower)
    public static let seatY = 30           // character frame top while seated
    public static let walkY = 43           // character frame top while walking
    public static let doorX = 156, doorY = 29, doorWidth = 22
    public static let windowX = 64, windowY = 6
    public static let plantX = 179, plantY = 41
    public static let youX = 72, youY = 80
    public static let characterSize = 32
    public static let walkSpeed: Double = 40 // px per second

    public static func deskX(_ desk: Int) -> Int { 4 + desk * 37 }
    public static func seatX(_ desk: Int) -> Int { deskX(desk) + 2 }
    /// Character frame x when standing in the doorway.
    public static var doorCharacterX: Int { doorX + doorWidth / 2 - characterSize / 2 }
    public static var youCenterX: Int { youX + characterSize / 2 }
}

/// One character on screen. Outlives its session while it walks out.
public struct StudioActor: Sendable, Equatable, Identifiable {
    public enum Phase: Sendable, Equatable { case walkingIn, seated, walkingOut }

    public var id: SessionID
    public var variant: Int
    public var desk: Int
    public var phase: Phase
    public var phaseStart: Date
    public var fromX: Int
    public var state: SessionState
    public var stateSince: Date
    public var projectName: String

    public var agent: Deskmates.Agent { id.agent }
    public var isWalking: Bool { phase != .seated }

    var targetX: Int {
        phase == .walkingOut ? StudioLayout.doorCharacterX : StudioLayout.seatX(desk)
    }

    /// Whole-pixel position (sprites never sit on sub-pixels).
    public func position(at now: Date) -> (x: Int, y: Int) {
        guard isWalking else { return (StudioLayout.seatX(desk), StudioLayout.seatY) }
        let distance = targetX - fromX
        let travelled = Int((max(0, now.timeIntervalSince(phaseStart)) * StudioLayout.walkSpeed).rounded(.down))
        let step = min(abs(distance), travelled)
        return (fromX + (distance < 0 ? -step : step), StudioLayout.walkY)
    }

    func arrival() -> Date {
        phaseStart.addingTimeInterval(Double(abs(targetX - fromX)) / StudioLayout.walkSpeed)
    }

    /// Animation names to try right now.
    public var animationCandidates: [String] {
        switch phase {
        case .walkingIn: AnimationChoice.walkingIn
        case .walkingOut: AnimationChoice.walkingOut
        case .seated: AnimationChoice.candidates(for: state)
        }
    }

    /// When the current animation started (loops restart from frame 0 on a change).
    public var animationStart: Date { isWalking ? phaseStart : max(stateSince, phaseStart) }
}

/// Pure choreography: who sits where, who walks in or out. Time only enters through `now`.
public struct StudioScene: Sendable {
    public private(set) var actors: [StudioActor] = []
    /// Live sessions that have no free desk.
    public private(set) var overflow = 0
    /// Reduce Motion: characters appear at their desk and vanish instead of walking.
    public var reduceMotion = false

    private var lastSessions: [Session] = []

    public init(reduceMotion: Bool = false) { self.reduceMotion = reduceMotion }

    public mutating func sync(_ sessions: [Session], now: Date) {
        lastSessions = sessions.sorted { $0.startedAt < $1.startedAt }
        let live = Dictionary(lastSessions.filter { $0.state != .leaving }.map { ($0.id, $0) },
                              uniquingKeysWith: { a, _ in a })

        for index in actors.indices.reversed() {
            var actor = actors[index]
            if let session = live[actor.id], actor.phase != .walkingOut {
                if actor.state != session.state {
                    actor.state = session.state
                    actor.stateSince = now
                }
                actor.projectName = session.projectName
                actors[index] = actor
            } else if actor.phase != .walkingOut {
                if reduceMotion { actors.remove(at: index); continue }
                actor.fromX = actor.position(at: now).x
                actor.phase = .walkingOut
                actor.phaseStart = now
                actors[index] = actor
            }
        }
        admit(now: now)
    }

    /// Moves time forward: walkers arrive, leavers disappear, queued sessions take freed desks.
    public mutating func advance(now: Date) {
        var changed = false
        for index in actors.indices.reversed() where actors[index].isWalking && actors[index].arrival() <= now {
            if actors[index].phase == .walkingOut {
                actors.remove(at: index)
            } else {
                actors[index].phaseStart = actors[index].arrival()
                actors[index].phase = .seated
            }
            changed = true
        }
        if changed { admit(now: now) }
    }

    /// True while something on screen moves. False when the room is empty or everyone sleeps,
    /// which lets the renderer stop its display link completely.
    public var needsAnimation: Bool {
        actors.contains { $0.isWalking || $0.state != .sleeping }
    }

    /// Next moment `advance` changes something (a walker arrives).
    public var nextArrival: Date? {
        actors.filter(\.isWalking).map { $0.arrival() }.min()
    }

    public func isDoorOpen(at now: Date) -> Bool {
        actors.contains { $0.isWalking && abs($0.position(at: now).x - StudioLayout.doorCharacterX) <= 12 }
    }

    /// Where "you" look: toward the seated character waiting longest, or straight ahead.
    public func youFacing() -> Int {
        let waiting = actors.filter { actor in
            if actor.phase == .seated, case .waiting = actor.state { return true }
            return false
        }
        guard let target = waiting.min(by: { $0.stateSince < $1.stateSince }) else { return 0 }
        let center = StudioLayout.seatX(target.desk) + StudioLayout.characterSize / 2
        if center < StudioLayout.youCenterX - 8 { return -1 }
        if center > StudioLayout.youCenterX + 8 { return 1 }
        return 0
    }

    // MARK: -

    private mutating func admit(now: Date) {
        let liveSessions = lastSessions.filter { $0.state != .leaving }
        var queued = 0
        for session in liveSessions where !actors.contains(where: { $0.id == session.id }) {
            let used = Set(actors.map(\.desk))
            guard let desk = (0..<StudioLayout.deskCount).first(where: { !used.contains($0) }) else {
                queued += 1
                continue
            }
            let usedVariants = Set(actors.filter { $0.agent == session.agent }.map(\.variant))
            let variant = (0...).first { !usedVariants.contains($0) }!
            actors.append(StudioActor(id: session.id, variant: variant, desk: desk,
                                phase: reduceMotion ? .seated : .walkingIn, phaseStart: now,
                                fromX: StudioLayout.doorCharacterX, state: session.state, stateSince: now,
                                projectName: session.projectName))
        }
        overflow = queued
    }
}
