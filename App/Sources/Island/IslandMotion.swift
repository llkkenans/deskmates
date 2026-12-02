import SwiftUI

// Motion ported from my-dynamic-island's IslandKeyframes, so both islands feel the same.
//
// Opening ("soft open"), ~0.7 s:
//   0.00–0.10  anticipation: the shape squeezes in slightly, like taking a breath
//   0.10–0.70  release: spring overshoot past 1.0, then settle
//   0.00–0.25  a soft glow swells, then fades
//   content    rows fade up from a blur with a small stagger
enum IslandMotion {
    struct Stretch {
        var x: Double = 1
        var y: Double = 1
        var glow: Double = 0
    }

    @KeyframesBuilder<Stretch>
    static func open() -> some Keyframes<Stretch> {
        KeyframeTrack(\.x) {
            CubicKeyframe(0.965, duration: 0.10)
            SpringKeyframe(1.0, duration: 0.60, spring: .init(duration: 0.5, bounce: 0.35))
        }
        KeyframeTrack(\.y) {
            CubicKeyframe(0.94, duration: 0.10)
            SpringKeyframe(1.0, duration: 0.65, spring: .init(duration: 0.55, bounce: 0.42))
        }
        KeyframeTrack(\.glow) {
            CubicKeyframe(1, duration: 0.25)
            CubicKeyframe(0, duration: 0.75)
        }
    }

    struct Pulse { var scale: Double = 1 }

    /// A small "boop" when something happens (new request, someone arrives or finishes).
    @KeyframesBuilder<Pulse>
    static func pulse() -> some Keyframes<Pulse> {
        KeyframeTrack(\.scale) {
            CubicKeyframe(1.07, duration: 0.16)
            SpringKeyframe(1.0, duration: 0.5, spring: .init(duration: 0.45, bounce: 0.45))
        }
    }
}

extension Animation {
    static let islandOpen = Animation.spring(duration: 0.55, bounce: 0.3)
    static let islandClose = Animation.spring(duration: 0.42, bounce: 0.12)
    static let islandMorph = Animation.spring(duration: 0.5, bounce: 0.22)
}

/// Fades a row in from a blur once, after `delay`.
private struct IslandReveal: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    func body(content: Content) -> some View {
        let on = reduceMotion || revealed
        content
            .opacity(on ? 1 : 0)
            .blur(radius: on ? 0 : 4)
            .scaleEffect(on ? 1 : 0.98, anchor: .top)
            .offset(y: on ? 0 : -3)
            .animation(reduceMotion ? nil : .smooth(duration: 0.36).delay(delay), value: revealed)
            .onAppear { revealed = true }
    }
}

extension View {
    func islandReveal(delay: Double = 0) -> some View { modifier(IslandReveal(delay: delay)) }
}
