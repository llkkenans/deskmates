import AppKit
import SwiftUI

/// Borderless, non-activating panel for cards. Clicking a button does not take focus from
/// the terminal; only clicking into a text field makes it key (and only then).
final class FloatingCardPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Shows SwiftUI content sized to fit, placed next to `anchor` (screen coordinates).
    func present<Content: View>(_ content: Content, width: CGFloat, near anchor: CardAnchor) {
        let hosting = NSHostingView(rootView: content.frame(width: width))
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        setFrame(NSRect(origin: frame.origin, size: size), display: false)
        contentView = hosting
        setFrameOrigin(anchor.origin(for: size))
        orderFrontRegardless()
    }
}

/// Where a card goes: above (or below, if there is no room) a rectangle on screen.
struct CardAnchor {
    var rect: NSRect
    var preferAbove: Bool
    var alignRight = true

    func origin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? rect.insetBy(dx: -1000, dy: -1000)
        let gap: CGFloat = 8
        let above = rect.maxY + gap
        let below = rect.minY - gap - size.height
        var y = preferAbove ? above : below
        if preferAbove, above + size.height > visible.maxY { y = below }
        if !preferAbove, below < visible.minY { y = above }
        var x = alignRight ? rect.maxX - size.width : rect.midX - size.width / 2
        x = min(max(visible.minX + 4, x), visible.maxX - size.width - 4)
        y = min(max(visible.minY + 4, y), visible.maxY - size.height - 4)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}

/// Shared card chrome: material, 12 pt corners, hairline border.
struct CardChrome<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let palette = Theme.shared.palette
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        FigurePanel(figure: .column) {
            content
                .padding(16)
        }
        .foregroundStyle(palette.paper)
        .tint(palette.accent)
        .buttonStyle(.classic)
        .environment(\.colorScheme, .dark)
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.paper.opacity(0.16), lineWidth: 1))
    }
}
