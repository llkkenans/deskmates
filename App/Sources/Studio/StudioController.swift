import AppKit
import DeskmatesCore

/// Studio preferences, shared by the menu and Settings (same UserDefaults keys).
@MainActor
enum StudioPreferences {
    private static let defaults = UserDefaults.standard

    static var visible: Bool {
        get { defaults.object(forKey: "studio.visible") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "studio.visible") }
    }
    static var alwaysOnTop: Bool {
        get { defaults.object(forKey: "studio.alwaysOnTop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "studio.alwaysOnTop") }
    }
    static var sticker: Bool {
        get { defaults.bool(forKey: "studio.sticker") }
        set { defaults.set(newValue, forKey: "studio.sticker") }
    }
    static var scale: Int {
        get { [2, 3, 4].contains(defaults.integer(forKey: "studio.scale")) ? defaults.integer(forKey: "studio.scale") : 2 }
        set { defaults.set(newValue, forKey: "studio.scale") }
    }
    static func character(for agent: Deskmates.Agent) -> String {
        defaults.string(forKey: "character.\(agent.rawValue)") ?? "\(agent.rawValue)-default"
    }
    static func setCharacter(_ name: String, for agent: Deskmates.Agent) {
        defaults.set(name, forKey: "character.\(agent.rawValue)")
    }
    static func origin(for screen: NSScreen) -> NSPoint? {
        guard let s = defaults.string(forKey: "studio.origin.\(screen.displayKey)") else { return nil }
        let parts = s.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? NSPoint(x: parts[0], y: parts[1]) : nil
    }
    static func setOrigin(_ origin: NSPoint, for screen: NSScreen) {
        defaults.set("\(origin.x),\(origin.y)", forKey: "studio.origin.\(screen.displayKey)")
    }
}

private extension NSScreen {
    var displayKey: String {
        let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return id.map { "\($0.uint32Value)" } ?? localizedName
    }
}

/// Borderless, non-activating, never key: clicks and hovers work but the terminal keeps focus.
final class StudioPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class StudioController: NSObject, NSMenuDelegate {
    private let sessions: SessionStore
    private var panel: StudioPanel?
    private var studioView: StudioView?

    private let toggleItem = NSMenuItem(title: String(localized: "Show Studio"), action: nil, keyEquivalent: "")
    private let studioMenuItem = NSMenuItem(title: String(localized: "Studio"), action: nil, keyEquivalent: "")
    private let charactersMenuItem = NSMenuItem(title: String(localized: "Characters"), action: nil, keyEquivalent: "")

    /// A character was clicked (session, its rect on screen).
    var onActorClick: ((SessionID, NSRect) -> Void)?
    /// Shown, hidden, moved or resized: cards anchored to the studio follow.
    var onFrameChange: (() -> Void)?

    /// Free Mode shows one session; nil means no limit.
    var sessionLimit: Int? { didSet { if sessionLimit != oldValue { sessionsChanged() } } }
    /// Free Mode uses the default characters.
    var allowCharacterSelection = true { didSet { if allowCharacterSelection != oldValue { studioView?.refresh() } } }
    let library: SpriteLibrary

    /// The studio's frame on screen while it is visible.
    var visibleFrame: NSRect? { isVisible ? panel?.frame : nil }

    init(sessions: SessionStore, library: SpriteLibrary) {
        self.sessions = sessions
        self.library = library
        super.init()
        library.onReload = { [weak self] in self?.studioView?.refresh() }
        NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.layoutContent()
                self?.studioView?.refresh()
            }
        }
        if StudioPreferences.visible { show() }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func sessionsChanged() {
        studioView?.update(sessions: shownSessions)
    }

    var shownSessions: [Session] {
        let all = sessions.state.sessions
        guard let sessionLimit else { return all }
        return Array(all.prefix(sessionLimit))
    }

    func characterName(for agent: Deskmates.Agent) -> String {
        allowCharacterSelection ? StudioPreferences.character(for: agent) : "\(agent.rawValue)-default"
    }

    /// A still of the studio for the recap card: everyone already seated, no bubble pulse.
    /// Works whether or not the studio window is open.
    func snapshot(now: Date = Date()) -> CGImage? {
        var scene = StudioScene(reduceMotion: true)
        scene.sync(shownSessions, now: now)
        scene.advance(now: now)
        return makeRenderer().render(scene: scene, now: now, reduceMotion: true)
    }

    /// The chosen character's standing frame, for the recap card.
    func idleFrame(for agent: Deskmates.Agent) -> CGImage? {
        library.character(named: characterName(for: agent), agent: agent)?
            .frame(variant: 0, candidates: ["idle"], elapsed: 0)
    }

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    func show() {
        StudioPreferences.visible = true
        if panel == nil { buildPanel() }
        guard let panel else { return }
        applyLevel()
        panel.orderFrontRegardless()
        studioView?.update(sessions: shownSessions)
        onFrameChange?()
    }

    func hide() {
        StudioPreferences.visible = false
        panel?.orderOut(nil)
        studioView?.refresh() // stops the display link
        onFrameChange?()
    }

    // MARK: - Panel

    private func makeRenderer() -> StudioRenderer {
        StudioRenderer(library: library, characterName: { [weak self] agent in
            self?.characterName(for: agent) ?? "\(agent.rawValue)-default"
        })
    }

    private func buildPanel() {
        let scale = StudioPreferences.scale
        let view = StudioView(renderer: makeRenderer(), scale: scale)
        view.onActorClick = { [weak self] id, rect in self?.onActorClick?(id, rect) }
        let panel = StudioPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = false // StudioView drags by hand
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.setAccessibilityLabel("Deskmates studio")
        self.panel = panel
        self.studioView = view
        layoutContent()
        placeOnScreen()
        NotificationCenter.default.addObserver(self, selector: #selector(panelMoved),
                                               name: NSWindow.didMoveNotification, object: panel)
    }

    /// Rebuilds the chrome around the scene (material container or bare sticker).
    private func layoutContent() {
        guard let panel, let view = studioView else { return }
        let sceneSize = NSSize(width: StudioLayout.width * view.scale, height: StudioLayout.height * view.scale)
        view.removeFromSuperview()

        let content: NSView
        if StudioPreferences.sticker {
            view.frame = NSRect(origin: .zero, size: sceneSize)
            view.layer?.cornerRadius = 0
            content = NSView(frame: view.frame)
            content.addSubview(view)
            panel.hasShadow = false
        } else {
            // Classical frame: solid ink with a hairline of paper, like a printed plate.
            let palette = Theme.shared.palette
            let padding: CGFloat = 8
            let frame = NSView(frame: NSRect(x: 0, y: 0, width: sceneSize.width + padding * 2,
                                             height: sceneSize.height + padding * 2))
            frame.wantsLayer = true
            frame.layer?.backgroundColor = palette.nsInk.cgColor
            frame.layer?.cornerRadius = 10
            frame.layer?.borderWidth = 1
            frame.layer?.borderColor = palette.nsPaper.withAlphaComponent(0.22).cgColor
            frame.layer?.masksToBounds = true
            view.frame = NSRect(origin: NSPoint(x: padding, y: padding), size: sceneSize)
            view.layer?.cornerRadius = 4
            frame.addSubview(view)
            content = frame
            panel.hasShadow = true
        }
        // Size the window first: assigning contentView resizes the view to the window.
        let size = content.frame.size
        panel.setFrame(NSRect(origin: panel.frame.origin, size: size), display: false)
        panel.contentView = content
        panel.invalidateShadow()
    }

    private func placeOnScreen() {
        guard let panel else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        var origin = StudioPreferences.origin(for: screen)
            ?? NSPoint(x: visible.maxX - panel.frame.width - 24, y: visible.minY + 24)
        // Keep it on screen if the display shrank or the saved spot is gone.
        origin.x = min(max(visible.minX, origin.x), visible.maxX - panel.frame.width)
        origin.y = min(max(visible.minY, origin.y), visible.maxY - panel.frame.height)
        panel.setFrameOrigin(NSPoint(x: origin.x.rounded(), y: origin.y.rounded()))
    }

    @objc private func panelMoved() {
        guard let panel, let screen = panel.screen else { return }
        StudioPreferences.setOrigin(panel.frame.origin, for: screen)
        onFrameChange?()
    }

    private func applyLevel() {
        panel?.level = StudioPreferences.alwaysOnTop ? .floating : .normal
    }

    // MARK: - Menu

    /// Items for the status menu. States are refreshed in `menuNeedsUpdate`.
    func menuItems() -> [NSMenuItem] {
        toggleItem.target = self
        toggleItem.action = #selector(toggleFromMenu)

        let studioMenu = NSMenu()
        studioMenu.delegate = self
        studioMenuItem.submenu = studioMenu

        let charactersMenu = NSMenu()
        charactersMenu.delegate = self
        charactersMenuItem.submenu = charactersMenu
        return [toggleItem, studioMenuItem, charactersMenuItem]
    }

    func refreshMenuState() {
        toggleItem.state = isVisible ? .on : .off
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === studioMenuItem.submenu { fillStudioMenu(menu) } else { fillCharactersMenu(menu) }
    }

    private func fillStudioMenu(_ menu: NSMenu) {
        let top = NSMenuItem(title: String(localized: "Always on Top"), action: #selector(toggleOnTop), keyEquivalent: "")
        top.target = self
        top.state = StudioPreferences.alwaysOnTop ? .on : .off
        menu.addItem(top)
        let sticker = NSMenuItem(title: String(localized: "Sticker Mode"), action: #selector(toggleSticker), keyEquivalent: "")
        sticker.target = self
        sticker.state = StudioPreferences.sticker ? .on : .off
        menu.addItem(sticker)
        menu.addItem(.separator())
        for scale in [2, 3, 4] {
            let item = NSMenuItem(title: String(localized: "\(scale)× Size"), action: #selector(scaleFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = scale
            item.state = StudioPreferences.scale == scale ? .on : .off
            menu.addItem(item)
        }
    }

    private func fillCharactersMenu(_ menu: NSMenu) {
        for agent in Deskmates.Agent.allCases {
            let header = NSMenuItem(title: agent == .claude ? "Claude Code" : "Codex", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            let current = StudioPreferences.character(for: agent)
            for name in library.characterNames {
                let item = NSMenuItem(title: name, action: #selector(pickCharacter(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = allowCharacterSelection
                item.representedObject = [agent.rawValue, name]
                item.state = name == current ? .on : .off
                item.indentationLevel = 1
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        if !allowCharacterSelection {
            let note = NSMenuItem(title: String(localized: "Choosing characters is a Pro feature"), action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        let open = NSMenuItem(title: String(localized: "Open Characters Folder"), action: #selector(openFolder), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let reload = NSMenuItem(title: String(localized: "Reload Characters"), action: #selector(reloadCharacters), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)
        if !library.problems.isEmpty {
            menu.addItem(.separator())
            for problem in library.problems.prefix(5) {
                let item = NSMenuItem(title: "⚠︎ " + problem.loc, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
        }
    }

    @objc private func toggleFromMenu() { toggle() }

    @objc private func toggleOnTop() { setAlwaysOnTop(!StudioPreferences.alwaysOnTop) }
    @objc private func toggleSticker() { setSticker(!StudioPreferences.sticker) }
    @objc private func scaleFromMenu(_ sender: NSMenuItem) { setScale(sender.tag) }

    // MARK: - Settings API (also used by the menu)

    func setVisible(_ visible: Bool) { if visible { show() } else { hide() } }

    func setAlwaysOnTop(_ on: Bool) {
        StudioPreferences.alwaysOnTop = on
        applyLevel()
    }

    func setSticker(_ on: Bool) {
        StudioPreferences.sticker = on
        layoutContent()
        onFrameChange?()
    }

    func setCharacter(_ name: String, for agent: Deskmates.Agent) {
        StudioPreferences.setCharacter(name, for: agent)
        studioView?.refresh()
    }

    func setScale(_ scale: Int) {
        guard [2, 3, 4].contains(scale) else { return }
        StudioPreferences.scale = scale
        guard let panel, let view = studioView else { return }
        let top = panel.frame.maxY
        view.scale = scale
        layoutContent()
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        placeOnScreenKeepingFrame()
        view.refresh()
    }

    private func placeOnScreenKeepingFrame() {
        guard let panel, let visible = panel.screen?.visibleFrame else { return }
        var origin = panel.frame.origin
        origin.x = min(max(visible.minX, origin.x), visible.maxX - panel.frame.width)
        origin.y = min(max(visible.minY, origin.y), visible.maxY - panel.frame.height)
        panel.setFrameOrigin(origin)
    }

    @objc private func pickCharacter(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let agent = Deskmates.Agent(rawValue: pair[0]) else { return }
        setCharacter(pair[1], for: agent)
    }

    @objc private func openFolder() {
        NSWorkspace.shared.open(library.prepareUserFolder())
    }

    @objc private func reloadCharacters() { library.reload() }

    func openCharactersFolder() { openFolder() }
}
