import AppKit
import DeskmatesCore
import QuartzCore
import os

/// Shows the pixel scene scaled by an integer factor with nearest-neighbour filtering.
///
/// One display link drives everything and runs only while something moves; when the room is
/// empty, everyone sleeps, or the window is hidden, it is paused and the CPU stays idle.
@MainActor
final class StudioView: NSView {
    private let sceneLayer = CALayer()
    private let label = NSTextField(labelWithString: "")
    private var link: CADisplayLink?
    private var scene = StudioScene()
    private var renderer: StudioRenderer
    private var lastFrame: StudioRenderer.Frame?
    private var hoveredDesk: Int?
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "studio")

    var scale: Int {
        didSet { invalidateIntrinsicContentSize(); needsLayout = true }
    }

    init(renderer: StudioRenderer, scale: Int) {
        self.renderer = renderer
        self.scale = scale
        super.init(frame: NSRect(x: 0, y: 0, width: StudioLayout.width * scale, height: StudioLayout.height * scale))
        wantsLayer = true
        layer?.masksToBounds = true

        sceneLayer.magnificationFilter = .nearest
        sceneLayer.minificationFilter = .nearest
        sceneLayer.contentsGravity = .resize
        sceneLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(sceneLayer)

        label.font = .monospacedSystemFont(ofSize: 9, weight: .medium)
        label.textColor = .white
        label.drawsBackground = true
        label.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        label.alignment = .center
        label.isHidden = true
        label.wantsLayer = true
        label.layer?.cornerRadius = 3
        label.layer?.masksToBounds = true
        addSubview(label)

        scene.reduceMotion = reduceMotion
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: StudioLayout.width * scale, height: StudioLayout.height * scale)
    }

    /// A seated character was clicked: its session and its rectangle on screen.
    var onActorClick: ((SessionID, NSRect) -> Void)?

    // Dragging is done by hand so clicks on characters stay clicks.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let desk = desk(at: convert(event.locationInWindow, from: nil)),
              let actor = scene.actors.first(where: { $0.desk == desk && !$0.isWalking }) else {
            window?.performDrag(with: event)
            return
        }
        // Wait for the release; a click opens the card, a drag off the character cancels.
        guard let up = window?.nextEvent(matching: [.leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true),
              self.desk(at: convert(up.locationInWindow, from: nil)) == desk else { return }
        onActorClick?(actor.id, screenRect(ofDesk: desk))
    }

    private func desk(at p: NSPoint) -> Int? {
        let sx = Int(p.x) / scale, sy = Int(bounds.height - p.y) / scale // scene y grows downward
        return (0..<StudioLayout.deskCount).first { desk in
            let x = StudioLayout.seatX(desk)
            return sx >= x + 2 && sx < x + 30 && sy >= StudioLayout.seatY + 4 && sy < StudioLayout.deskY + 22
        }
    }

    /// The character's head-to-desk area in screen coordinates (anchor for its card).
    private func screenRect(ofDesk desk: Int) -> NSRect {
        let top = CGFloat((StudioLayout.seatY + 6) * scale)
        let local = NSRect(x: CGFloat(StudioLayout.seatX(desk) * scale), y: bounds.height - top - CGFloat(28 * scale),
                           width: CGFloat(32 * scale), height: CGFloat(28 * scale))
        guard let window else { return local }
        return window.convertToScreen(convert(local, to: nil))
    }

    override func layout() {
        super.layout()
        // Whole points only: one scene pixel = `scale` points, never fractional.
        sceneLayer.frame = CGRect(x: 0, y: 0, width: StudioLayout.width * scale, height: StudioLayout.height * scale)
        positionLabel()
    }

    // MARK: - Scene

    func update(sessions: [Session]) {
        let now = Date()
        scene.sync(sessions, now: now)
        redraw(now: now, force: false)
        updateLink()
    }

    func setRenderer(_ renderer: StudioRenderer) {
        self.renderer = renderer
        redraw(now: Date(), force: true)
        updateLink()
    }

    /// Called after a sprite reload.
    func refresh() {
        redraw(now: Date(), force: true)
        updateLink()
    }

    private func redraw(now: Date, force: Bool) {
        scene.advance(now: now)
        let frame = renderer.signature(scene: scene, now: now, reduceMotion: reduceMotion)
        if !force, frame == lastFrame { return }
        lastFrame = frame
        sceneLayer.contents = renderer.render(scene: scene, now: now, reduceMotion: reduceMotion)
        if hoveredDesk != nil { updateLabel() }
    }

    private func updateLink() {
        let visible = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
        let run = visible && scene.needsAnimation
        if run, link == nil {
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            self.link = link
            log.debug("display link started")
        } else if !run, let link {
            link.invalidate()
            self.link = nil
            log.debug("display link stopped")
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        redraw(now: Date(), force: false)
        if !scene.needsAnimation { updateLink() }
    }

    var isAnimating: Bool { link != nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        refresh()
    }

    @objc private func occlusionChanged() {
        redraw(now: Date(), force: true)
        updateLink()
    }

    @objc private func accessibilityChanged() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        scene.reduceMotion = reduceMotion
        refresh()
    }

    // MARK: - Hover labels

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        // .activeAlways: the panel never becomes key, yet hover must still work.
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        setHovered(desk(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) { setHovered(nil) }

    private func setHovered(_ desk: Int?) {
        guard desk != hoveredDesk else { return }
        hoveredDesk = desk
        updateLabel()
    }

    private func updateLabel() {
        guard let desk = hoveredDesk,
              let actor = scene.actors.first(where: { $0.desk == desk && !$0.isWalking }) else {
            label.isHidden = true
            return
        }
        label.stringValue = " \(actor.projectName) "
        label.isHidden = false
        positionLabel()
    }

    private func positionLabel() {
        guard let desk = hoveredDesk, !label.isHidden else { return }
        label.sizeToFit()
        let centerX = CGFloat(StudioLayout.deskX(desk) * scale) + CGFloat(18 * scale)
        let top = CGFloat((StudioLayout.deskY + 22) * scale) + 2
        var x = (centerX - label.frame.width / 2).rounded()
        x = min(max(2, x), bounds.width - label.frame.width - 2)
        label.frame.origin = NSPoint(x: x, y: (bounds.height - top - label.frame.height).rounded())
    }
}
