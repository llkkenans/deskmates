import AppKit
import SwiftUI

// Ported from my-dynamic-island (same author): notch geometry, the island silhouette and the
// borderless panel that sits over the menu bar.

extension NSScreen {
    /// The built-in display (the one with the notch), falling back to the main screen.
    static var builtIn: NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return screens.first { screen in
            guard let id = screen.deviceDescription[key] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        } ?? main
    }

    var hasNotch: Bool { safeAreaInsets.top > 0 && auxiliaryTopLeftArea != nil }

    /// The notch, or a menu-bar-high pill on screens without one.
    var notchSize: CGSize {
        let menuBar = frame.maxY - visibleFrame.maxY
        if hasNotch, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea {
            // Cover the full menu bar height so no strip of it shows under the island.
            return CGSize(width: frame.width - left.width - right.width, height: max(safeAreaInsets.top, menuBar))
        }
        return CGSize(width: 185, height: max(NSStatusBar.system.thickness, 24))
    }
}

/// Concave flares where the island meets the top edge (like the hardware notch) and soft
/// continuous corners at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(topRadius, rect.width / 4)
        let bottom = max(0, min(bottomRadius, rect.height - top, (rect.width - top * 2) / 2))
        let k: CGFloat = 0.45 // cubic handle that approximates continuous corners

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
                      control1: CGPoint(x: rect.minX + top, y: rect.maxY - bottom * k),
                      control2: CGPoint(x: rect.minX + top + bottom * k, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
                      control1: CGPoint(x: rect.maxX - top - bottom * k, y: rect.maxY),
                      control2: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom * k))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Borderless, non-activating panel above the menu bar. It takes the mouse only while the
/// pointer is over the island (see `IslandController`).
final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Buttons respond to the first click even though Deskmates is never the active app.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
