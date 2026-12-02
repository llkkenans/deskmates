import SwiftUI

// Opening is one spring on the island's size with a light bounce; the rows fade in just
// behind it. No squeeze, glow or blur on top: stacked effects made it wobble.
enum IslandMotion {
    struct Pulse { var scale: Double = 1 }

    /// A small "boop" when something happens (new request, someone arrives or finishes).
    @KeyframesBuilder<Pulse>
    static func pulse() -> some Keyframes<Pulse> {
        KeyframeTrack(\.scale) {
            CubicKeyframe(1.04, duration: 0.14)
            SpringKeyframe(1.0, duration: 0.4, spring: .init(duration: 0.35, bounce: 0.2))
        }
    }
}

extension Animation {
    static let islandOpen = Animation.spring(duration: 0.42, bounce: 0.16)
    static let islandClose = Animation.spring(duration: 0.32, bounce: 0)
    static let islandMorph = Animation.spring(duration: 0.4, bounce: 0.1)
}

/// Fades a row in once, after `delay`, as the island finishes growing.
private struct IslandReveal: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    func body(content: Content) -> some View {
        let on = reduceMotion || revealed
        content
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : -4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22).delay(delay), value: revealed)
            .onAppear { revealed = true }
    }
}

extension View {
    func islandReveal(delay: Double = 0) -> some View { modifier(IslandReveal(delay: delay)) }
}
