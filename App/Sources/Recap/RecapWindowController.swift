import AppKit
import DeskmatesCore
import UniformTypeIdentifiers
import os

/// Shows today's recap card with Copy, Save… and Share… buttons. The card is re-drawn
/// every time the window opens or Refresh is pressed; nothing is uploaded anywhere.
@MainActor
final class RecapWindowController: NSObject {
    private let studio: StudioController
    private let today: () -> [Deskmates.Agent: DayStats]
    private let watermark: () -> Bool
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "recap")

    private var window: NSWindow?
    private let imageView = NSImageView()
    private let shareButton = NSButton(title: String(localized: "Share…"), target: nil, action: nil)
    private var png: Data?
    private var day = ""

    init(studio: StudioController, today: @escaping () -> [Deskmates.Agent: DayStats],
         watermark: @escaping () -> Bool) {
        self.studio = studio
        self.today = today
        self.watermark = watermark
    }

    func show() {
        if window == nil { buildWindow() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Draws the card now and returns its PNG (also used by tests and the preview).
    @discardableResult
    func refresh(stats sample: [Deskmates.Agent: DayStats]? = nil) -> Data? {
        let now = Date()
        let stats = sample ?? today()
        day = StatsDay.key(for: now, calendar: .current)
        var characters: [Deskmates.Agent: (frame: CGImage?, name: String)] = [:]
        for agent in Deskmates.Agent.allCases {
            characters[agent] = (studio.idleFrame(for: agent), studio.characterName(for: agent))
        }
        let renderer = RecapRenderer(summary: RecapSummary(stats: stats), stats: stats, date: now,
                                     snapshot: studio.snapshot(now: now), characters: characters,
                                     watermark: watermark())
        guard let rep = renderer.render(), let data = rep.representation(using: .png, properties: [:]) else {
            log.error("could not render the recap card")
            png = nil
            return nil
        }
        png = data
        imageView.image = NSImage(data: data)
        log.info("recap rendered: \(rep.pixelsWide)x\(rep.pixelsHigh), \(data.count) bytes, watermark=\(renderer.watermark)")
        return data
    }

    // MARK: - Window

    private func buildWindow() {
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.setAccessibilityLabel("Today's recap card")

        func button(_ title: String, _ action: Selector, key: String = "") -> NSButton {
            let b = NSButton(title: title.loc, target: self, action: action)
            b.keyEquivalent = key
            b.bezelStyle = .rounded
            return b
        }
        shareButton.target = self
        shareButton.action = #selector(share(_:))
        shareButton.bezelStyle = .rounded
        let refresh = button("Refresh", #selector(refreshPressed))
        let copy = button("Copy", #selector(copyImage), key: "c")
        copy.keyEquivalentModifierMask = .command
        let save = button("Save…", #selector(save), key: "s")
        save.keyEquivalentModifierMask = .command

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [refresh, spacer, copy, save, shareButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [imageView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 720),
            imageView.heightAnchor.constraint(equalToConstant: 405), // 16:9, like the PNG
            buttons.widthAnchor.constraint(equalTo: imageView.widthAnchor),
        ])

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = String(localized: "Today's Recap")
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("DeskmatesRecap")
        if !window.setFrameUsingName("DeskmatesRecap") { window.center() }
        self.window = window
    }

    // MARK: - Actions

    @objc private func refreshPressed() { refresh() }

    @objc private func copyImage() {
        guard let png else { return NSSound.beep() }
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.png, .tiff], owner: nil)
        board.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        log.info("recap copied to clipboard")
    }

    @objc private func save() {
        guard let png, let window else { return NSSound.beep() }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = RecapSummary.fileName(day: day)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url, options: .atomic)
            } catch {
                self?.log.error("could not save recap: \(error.localizedDescription, privacy: .public)")
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    /// Shares a real PNG file, so Mail, Messages and AirDrop get the image itself.
    @objc private func share(_ sender: NSButton) {
        guard let png else { return NSSound.beep() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DeskmatesRecap", isDirectory: true)
        let url = folder.appendingPathComponent(RecapSummary.fileName(day: day))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
        } catch {
            log.error("could not prepare recap for sharing: \(error.localizedDescription, privacy: .public)")
            return NSSound.beep()
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }
}
