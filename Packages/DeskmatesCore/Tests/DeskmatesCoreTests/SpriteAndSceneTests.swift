import Foundation
import Testing
@testable import DeskmatesCore

@Suite struct SpriteManifestTests {
    func load(_ json: String, width: Int = 128, height: Int = 32) throws -> SpriteCharacter {
        try SpriteCharacter(manifest: SpriteManifest.decode(Data(json.utf8)), fallbackName: "folder",
                            imageWidth: width, imageHeight: height)
    }

    @Test func ownFormatSlicesGrid() throws {
        let c = try load("""
        {"name":"claude-default","frameSize":[32,32],"image":"c.png",
         "animations":{"idle":{"frames":[0,1,2,1],"fps":4,"loop":true},"enter":{"frames":[3],"fps":8,"loop":false}}}
        """)
        #expect(c.name == "claude-default")
        #expect(c.frameRects.count == 4)
        #expect(c.frameRects[3] == PixelRect(x: 96, y: 0, w: 32, h: 32))
        #expect(c.animations["enter"]?.loop == false)
        #expect(c.warnings.isEmpty)
    }

    @Test func idleOnlySheetFallsBackToIdle() throws {
        let c = try load(#"{"frameSize":[32,32],"image":"c.png","animations":{"idle":{"frames":[0]}}}"#)
        #expect(c.name == "folder")
        #expect(c.animation(["typing"]).name == "idle")
        #expect(c.animation(AnimationChoice.candidates(for: .working(.terminal))).name == "idle")
        #expect(c.animations["idle"]?.fps == 4, "fps defaults to 4")
    }

    @Test func invalidAnimationsAreDroppedNotFatal() throws {
        let c = try load(#"{"frameSize":[32,32],"image":"c.png","animations":{"idle":{"frames":[0]},"typing":{"frames":[0,9],"fps":8},"done":{"frames":[],"fps":2},"error":{"frames":[1],"fps":0}}}"#)
        #expect(Set(c.animations.keys) == ["idle"])
        #expect(c.warnings.count == 3)
    }

    @Test func rejectsBrokenManifests() {
        #expect(throws: SpriteCharacter.Problem.noIdle) {
            try load(#"{"frameSize":[32,32],"image":"c.png","animations":{"typing":{"frames":[0]}}}"#)
        }
        #expect(throws: SpriteCharacter.Problem.missingImage) {
            try load(#"{"frameSize":[32,32],"animations":{"idle":{"frames":[0]}}}"#)
        }
        #expect(throws: SpriteCharacter.Problem.missingFrameLayout) {
            try load(#"{"image":"c.png","animations":{"idle":{"frames":[0]}}}"#)
        }
        #expect(throws: SpriteCharacter.Problem.badFrameSize) {
            try load(#"{"frameSize":[64,64],"image":"c.png","animations":{"idle":{"frames":[0]}}}"#)
        }
    }

    @Test func asepriteJsonArrayExportWithTags() throws {
        let c = try load("""
        {"frames":[
          {"filename":"c 0.aseprite","frame":{"x":0,"y":0,"w":32,"h":32},"duration":250},
          {"filename":"c 1.aseprite","frame":{"x":32,"y":0,"w":32,"h":32},"duration":250},
          {"filename":"c 2.aseprite","frame":{"x":64,"y":0,"w":32,"h":32},"duration":125},
          {"filename":"c 3.aseprite","frame":{"x":96,"y":0,"w":32,"h":32},"duration":125},
          {"filename":"c 4.aseprite","frame":{"x":0,"y":0,"w":32,"h":32},"duration":100}
         ],
         "meta":{"app":"https://www.aseprite.org/","image":"c.png","size":{"w":128,"h":32},
           "frameTags":[{"name":"idle","from":0,"to":1,"direction":"forward"},
                        {"name":"typing","from":2,"to":3,"direction":"pingpong"},
                        {"name":"enter","from":3,"to":4,"direction":"reverse"}]}}
        """)
        #expect(c.image == "c.png")
        #expect(c.animations["idle"] == SpriteAnimation(frames: [0, 1], fps: 4, loop: true))
        #expect(c.animations["typing"]?.frames == [2, 3])
        #expect(c.animations["typing"]?.fps == 8)
        #expect(c.animations["enter"]?.frames == [4, 3])
        #expect(c.animations["enter"]?.loop == false)
    }

    @Test func frameIndexLoopsOrHolds() {
        let loop = SpriteAnimation(frames: [5, 6, 7], fps: 2, loop: true)
        #expect(loop.frameIndex(elapsed: 0) == 5)
        #expect(loop.frameIndex(elapsed: 0.49) == 5)
        #expect(loop.frameIndex(elapsed: 0.5) == 6)
        #expect(loop.frameIndex(elapsed: 1.5) == 5)
        let once = SpriteAnimation(frames: [1, 2], fps: 10, loop: false)
        #expect(once.frameIndex(elapsed: 5) == 2)
    }

    @Test func bundledPlaceholdersAreValid() throws {
        // Package lives at Packages/DeskmatesCore; sprites at App/Resources/Sprites.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Resources/Sprites").standardized
        for name in ["claude-default", "codex-default", "you"] {
            let data = try Data(contentsOf: root.appendingPathComponent("\(name)/\(name).json"))
            let manifest = try SpriteManifest.decode(data)
            let c = try SpriteCharacter(manifest: manifest, fallbackName: name, imageWidth: 256, imageHeight: 128)
            #expect(c.warnings.isEmpty, "\(name): \(c.warnings)")
        }
        let claude = try SpriteManifest.decode(Data(contentsOf: root.appendingPathComponent("claude-default/claude-default.json")))
        for name in ["idle", "thinking", "typing", "terminal", "reading", "browsing", "waiting", "done", "error", "sleeping", "enter", "leave"] {
            #expect(claude.animations?[name] != nil, "missing \(name)")
        }
        let room = try JSONDecoder().decode(TileAtlasManifest.self,
                                            from: Data(contentsOf: root.appendingPathComponent("room/room.json")))
        for tile in ["wall", "skirting", "floor", "window", "door", "doorOpen", "plant", "desk", "deskEmpty", "chair", "bubble", "bubbleBig"] {
            #expect(room.rect(tile) != nil, "missing tile \(tile)")
        }
    }
}

@Suite struct StudioSceneTests {
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func session(_ id: String, _ agent: Deskmates.Agent = .claude, at offset: TimeInterval = 0,
                 state: SessionState = .idle) -> Session {
        var s = Session(id: SessionID(agent: agent, sessionID: id), cwd: "/x/\(id)",
                        terminal: TerminalInfo(env: [:]), now: t0.addingTimeInterval(offset))
        s.state = state
        return s
    }

    @Test func newSessionWalksFromDoorToFirstDesk() {
        var scene = StudioScene()
        scene.sync([session("a")], now: t0)
        let actor = scene.actors[0]
        #expect(actor.desk == 0)
        #expect(actor.phase == .walkingIn)
        #expect(actor.position(at: t0).x == StudioLayout.doorCharacterX)
        #expect(actor.position(at: t0).y == StudioLayout.walkY)
        #expect(actor.animationCandidates == AnimationChoice.walkingIn)

        let mid = actor.position(at: t0.addingTimeInterval(1)).x
        #expect(mid == StudioLayout.doorCharacterX - 40)

        let distance = Double(StudioLayout.doorCharacterX - StudioLayout.seatX(0))
        scene.advance(now: t0.addingTimeInterval(distance / StudioLayout.walkSpeed - 0.01))
        #expect(scene.actors[0].phase == .walkingIn)
        scene.advance(now: t0.addingTimeInterval(distance / StudioLayout.walkSpeed))
        #expect(scene.actors[0].phase == .seated)
        #expect(scene.actors[0].position(at: t0.addingTimeInterval(99)) == (StudioLayout.seatX(0), StudioLayout.seatY))
    }

    @Test func positionsAreWholePixelsAndNeverOvershoot() {
        var scene = StudioScene()
        scene.sync([session("a")], now: t0)
        let target = StudioLayout.seatX(0)
        for ms in stride(from: 0, to: 6000, by: 7) {
            let x = scene.actors[0].position(at: t0.addingTimeInterval(Double(ms) / 1000)).x
            #expect(x >= target && x <= StudioLayout.doorCharacterX)
        }
    }

    @Test func desksFillInArrivalOrderAndOverflowQueues() {
        var scene = StudioScene(reduceMotion: true)
        let sessions = (0..<6).map { session("s\($0)", at: Double($0)) }
        scene.sync(sessions, now: t0)
        #expect(scene.actors.map(\.desk) == [0, 1, 2, 3])
        #expect(scene.actors.map(\.id.sessionID) == ["s0", "s1", "s2", "s3"])
        #expect(scene.overflow == 2)

        // s1 leaves: its desk goes to the next queued session.
        scene.sync(sessions.filter { $0.id.sessionID != "s1" }, now: t0)
        #expect(scene.actors.first { $0.id.sessionID == "s4" }?.desk == 1)
        #expect(scene.overflow == 1)
    }

    @Test func leavingWalksOutThenDisappearsAndFreesDesk() {
        var scene = StudioScene()
        scene.sync([session("a")], now: t0)
        scene.advance(now: t0.addingTimeInterval(10))
        #expect(scene.actors[0].phase == .seated)

        let leaving = t0.addingTimeInterval(20)
        scene.sync([session("a", state: .leaving), session("b", at: 1)], now: leaving)
        #expect(scene.actors.first { $0.id.sessionID == "a" }?.phase == .walkingOut)
        #expect(scene.actors.first { $0.id.sessionID == "b" }?.desk == 1, "desk 0 is busy until a is gone")

        // Session removed by the reducer before the walk ends: the actor keeps walking.
        scene.sync([session("b", at: 1)], now: leaving.addingTimeInterval(1))
        #expect(scene.actors.count == 2)
        scene.advance(now: leaving.addingTimeInterval(10))
        #expect(scene.actors.map(\.id.sessionID) == ["b"])
    }

    @Test func leavingWhileWalkingInTurnsAround() {
        var scene = StudioScene()
        scene.sync([session("a")], now: t0)
        scene.sync([], now: t0.addingTimeInterval(1))
        let actor = scene.actors[0]
        #expect(actor.phase == .walkingOut)
        #expect(actor.fromX == StudioLayout.doorCharacterX - 40)
        scene.advance(now: t0.addingTimeInterval(2.01))
        #expect(scene.actors.isEmpty)
    }

    @Test func reduceMotionSkipsWalking() {
        var scene = StudioScene(reduceMotion: true)
        scene.sync([session("a")], now: t0)
        #expect(scene.actors[0].phase == .seated)
        scene.sync([], now: t0)
        #expect(scene.actors.isEmpty)
    }

    @Test func sameAgentGetsDistinctVariants() {
        var scene = StudioScene(reduceMotion: true)
        scene.sync([session("a"), session("b", at: 1), session("c", .codex, at: 2)], now: t0)
        #expect(scene.actors.map(\.variant) == [0, 1, 0])
        scene.sync([session("b", at: 1), session("c", .codex, at: 2), session("d", at: 3)], now: t0)
        #expect(scene.actors.first { $0.id.sessionID == "d" }?.variant == 0, "freed variant is reused")
    }

    @Test func stateChangesRestartAnimation() {
        var scene = StudioScene(reduceMotion: true)
        scene.sync([session("a", state: .thinking)], now: t0)
        let later = t0.addingTimeInterval(5)
        scene.sync([session("a", state: .working(.terminal))], now: later)
        #expect(scene.actors[0].animationStart == later)
        #expect(scene.actors[0].animationCandidates == ["terminal", "typing"])
        scene.sync([session("a", state: .working(.terminal))], now: later.addingTimeInterval(3))
        #expect(scene.actors[0].animationStart == later)
    }

    @Test func animationStopsWhenEveryoneSleeps() {
        var scene = StudioScene(reduceMotion: true)
        #expect(scene.needsAnimation == false)
        scene.sync([session("a", state: .sleeping), session("b", at: 1, state: .idle)], now: t0)
        #expect(scene.needsAnimation)
        scene.sync([session("a", state: .sleeping), session("b", at: 1, state: .sleeping)], now: t0)
        #expect(scene.needsAnimation == false)

        var walking = StudioScene()
        walking.sync([session("a", state: .sleeping)], now: t0)
        #expect(walking.needsAnimation, "a sleeping character still walks in")
    }

    @Test func youLookTowardTheWaitingCharacter() {
        var scene = StudioScene(reduceMotion: true)
        let ask = ApprovalRequest(id: "r", toolName: "Bash", toolInput: nil, receivedAt: t0, actionable: true)
        scene.sync([session("a", state: .waiting(ask))], now: t0)
        #expect(scene.youFacing() == -1) // desk 0 is left of you
        scene.sync([session("a"), session("b", at: 1), session("c", at: 2), session("d", at: 3, state: .waiting(ask))], now: t0)
        #expect(scene.youFacing() == 1)  // desk 3 is right of you
        scene.sync([session("a")], now: t0)
        #expect(scene.youFacing() == 0)
    }

    @Test func doorOpensOnlyNearWalkers() {
        var scene = StudioScene()
        #expect(scene.isDoorOpen(at: t0) == false)
        scene.sync([session("a")], now: t0)
        #expect(scene.isDoorOpen(at: t0))
        #expect(scene.isDoorOpen(at: t0.addingTimeInterval(1)) == false)
    }
}
