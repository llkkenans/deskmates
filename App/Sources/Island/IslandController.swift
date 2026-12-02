import AppKit
import DeskmatesCore
import os
import SwiftUI

enum IslandPreferences {
    static let enabledKey = "island.enabled"
    /// On by default.
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    /// The author's separate notch app; both draw in the same place.
    static let otherIslandBundleID = "com.kenan.dynamicisland"

    static var otherIslandRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: otherIslandBundleID).isEmpty
    }
}

/// Owns the notch panel: keeps it on the built-in screen, feeds it sessions, and lets it take
/// the mouse only while the pointer is over the island. With no sessions it draws nothing but
/// still watches the pointer, so moving onto the notch opens it.
@MainActor
final class IslandController {
    private let sessions: SessionStore
    private let studio: StudioController
    private let usage: UsageMonitor
    private let model = IslandModel()
    private var panel: IslandPanel?
    private var monitors: [Any] = []
    private var fallbackTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "island")

    init(sessions: SessionStore, studio: StudioController, usage: UsageMonitor,
         answer: @escaping (String, BridgeDecision) -> Void,
         jump: @escaping (Session) -> Void,
         showDetails: @escaping () -> Void) {
        self.sessions = sessions
        self.studio = studio
        self.usage = usage
        let log = log
        model.answer = { id, decision in
            let event = NSApp.currentEvent
            let kind = event.map { "\($0.type.rawValue)" } ?? "none"
            let mouse = NSStringFromPoint(NSEvent.mouseLocation)
            log.info("island answered \(id, privacy: .public): \(String(describing: decision), privacy: .public) event=\(kind, privacy: .public) mouse=\(mouse, privacy: .public)")
            answer(id, decision)
        }
        model.answerQuestion = { [weak sessions] id, answers in
            let kind = NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "none"
            log.info("island answered question \(id, privacy: .public) event=\(kind, privacy: .public)")
            sessions?.answer(requestID: id, decision: .allow, answers: answers)
        }
        model.jump = jump
        model.showDetails = showDetails
        model.frame = { [weak studio] session, variant, elapsed in
            guard let studio else { return nil }
            return studio.library.character(named: studio.characterName(for: session.agent), agent: session.agent)?
                .frame(variant: variant, candidates: AnimationChoice.candidates(for: session.state), elapsed: elapsed)
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        update()
    }

    var enabled = IslandPreferences.enabled {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: IslandPreferences.enabledKey)
            update()
        }
    }

    /// Free Mode: requests show, but Allow / Deny stay in the terminal.
    var approvalsInApp = true {
        didSet { model.approvalsInApp = approvalsInApp }
    }

    /// True while the island is drawn (so other alerts can stay quiet).
    var isShowing: Bool { enabled && panel?.isVisible == true && model.mode != .hidden }
    /// Where the island's black body is on screen right now (nil when not drawn).
    var bodyFrame: NSRect? {
        guard isShowing, let frame = panel?.frame else { return nil }
        let size = model.bodySize(model.mode)
        return NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// True while the island shows approvals itself (the floating card then waits for "Details").
    var handlesApprovals: Bool { enabled }

    func update() {
        guard enabled else { tearDown(); return }
        let visible = studio.shownSessions.filter { if case .leaving = $0.state { false } else { true } }
        var pending: IslandModel.Pending?
        let requests = sessions.state.pendingRequests
        if let (id, request) = requests.first, let session = sessions.state[id] {
            pending = .init(session: session, request: request, presentation: RequestPresentation(request))
        }
        model.usage = usage.current()
        model.update(sessions: visible, pending: pending, total: requests.count)
        IslandSpriteTicker.shared.running = model.mode != .hidden && model.hasMotion

        showPanel()
        startTracking()
        if model.mode == .hidden { panel?.ignoresMouseEvents = true }
    }

    // MARK: Panel

    private func showPanel() {
        if panel == nil {
            let panel = IslandPanel()
            self.panel = panel
            reposition()
            // The SwiftUI view sits inside a plain container with autoresizing, so its ideal size
            // never feeds back into the window (that loop crashed AppKit's constraint pass).
            let container = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
            container.autoresizesSubviews = true
            let host = IslandHostingView(rootView: IslandView(model: model))
            host.sizingOptions = []
            host.translatesAutoresizingMaskIntoConstraints = true
            host.autoresizingMask = [.width, .height]
            host.frame = container.bounds
            container.addSubview(host)
            panel.contentView = container
            log.info("island shown (notch: \(NSScreen.builtIn?.hasNotch == true))")
        }
        panel?.orderFrontRegardless()
    }

    private func reposition() {
        guard let panel, let screen = NSScreen.builtIn else { return }
        model.notch = screen.notchSize
        let size = model.panelSize
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        log.debug("island frame \(NSStringFromRect(panel.frame), privacy: .public) on screen \(NSStringFromRect(screen.frame), privacy: .public)")
    }

    private func tearDown() {
        IslandSpriteTicker.shared.running = false
        stopTracking()
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: Mouse

    private func startTracking() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.trackMouse() }
            return event
        }) { monitors.append(local) }
        // Catches moments the monitors miss, such as leaving the screen edge quickly.
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
    }

    private func stopTracking() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        model.setHovering(false)
    }

    private func trackMouse() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let inside = panel.frame.contains(mouse) && model.hitRect(in: panel.frame).contains(mouse)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        model.setHovering(inside)
    }
}
