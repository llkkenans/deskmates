import DeskmatesCore
import SwiftUI

struct IslandView: View {
    let model: IslandModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mode = model.mode
        let size = model.bodySize(mode)
        let radii = model.radii(mode)
        let shape = NotchShape(topRadius: radii.top, bottomRadius: radii.bottom)
        let open = mode == .expanded || mode == .approval
        let glow: Color = mode == .approval ? IslandPalette.waiting : .white

        ZStack(alignment: .top) {
            switch mode {
            case .hidden:
                Color.clear
            case .compact:
                IslandCompactView(model: model)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.12)),
                                            removal: .opacity.animation(.easeIn(duration: 0.1))))
            case .expanded:
                IslandListView(model: model)
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                                                .animation(.easeIn(duration: 0.14))))
            case .approval:
                if let pending = model.pending {
                    IslandApprovalView(model: model, pending: pending)
                        .id(pending.request.id)
                        .transition(.asymmetric(insertion: .identity,
                                                removal: .opacity.animation(.easeIn(duration: 0.14))))
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.horizontal, radii.top)
        .background(shape.fill(.black))
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { model.expand() }
        // The shadow sits on its own plain shape behind the island: it grows with the island,
        // fades with the opening and never redraws with the characters.
        .background {
            shape.fill(.black)
                .shadow(color: .black.opacity(open ? 0.5 : 0), radius: 18, y: 10)
                .shadow(color: glow.opacity(mode == .approval ? 0.25 : 0), radius: 30, y: 6)
        }
        .keyframeAnimator(initialValue: IslandMotion.Pulse(), trigger: model.pulseCount) { view, value in
            view.scaleEffect(value.scale, anchor: .top)
        } keyframes: { _ in
            IslandMotion.pulse()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onAppear { model.reduceMotion = reduceMotion }
        .onChange(of: reduceMotion) { _, value in model.reduceMotion = value }
    }
}



enum IslandPalette {
    static let waiting = Color(red: 1.0, green: 0.62, blue: 0.2)
    static let working = Color(red: 0.42, green: 0.86, blue: 0.5)
    static let error = Color(red: 1.0, green: 0.36, blue: 0.36)
    static let calm = Color.white.opacity(0.55)

    static func color(_ mood: Mood) -> Color {
        switch mood {
        case .waiting: waiting
        case .error: error
        case .working, .thinking: working
        case .done: Color(red: 0.55, green: 0.75, blue: 1.0)
        case .idle, .sleeping: calm
        }
    }
}

// MARK: - Characters

/// One session's pixel character. The frames are swapped straight on a CALayer by
/// `IslandSpriteTicker`, so animation never re-runs SwiftUI layout.
struct IslandCharacter: View {
    let model: IslandModel
    let session: Session
    let height: CGFloat

    var body: some View {
        let variant = model.variant(of: session)
        let still = model.frame(session, variant, 0)
        let aspect = still.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0.75
        IslandSpriteRepresentable(provider: { [model, session] elapsed in model.frame(session, variant, elapsed) },
                                  since: session.lastEventAt)
            .frame(width: height * aspect, height: height)
    }
}

private struct IslandSpriteRepresentable: NSViewRepresentable {
    let provider: (TimeInterval) -> CGImage?
    let since: Date

    func makeNSView(context: Context) -> IslandSpriteView {
        let view = IslandSpriteView()
        IslandSpriteTicker.shared.register(view)
        return view
    }

    func updateNSView(_ view: IslandSpriteView, context: Context) {
        view.provider = provider
        view.since = since
        view.redraw()
    }
}

final class IslandSpriteView: NSView {
    var provider: (TimeInterval) -> CGImage? = { _ in nil }
    var since = Date()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.contentsGravity = .resizeAspect
        layer?.actions = ["contents": NSNull()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func redraw() {
        layer?.contents = provider(max(0, Date().timeIntervalSince(since)))
    }
}

/// One 8 Hz timer for every island character, running only while someone is busy.
@MainActor
final class IslandSpriteTicker {
    static let shared = IslandSpriteTicker()
    private let views = NSHashTable<IslandSpriteView>.weakObjects()
    private var timer: Timer?

    var running = false {
        didSet {
            guard running != oldValue else { return }
            timer?.invalidate()
            timer = nil
            guard running else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 8, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer?.tolerance = 0.02
        }
    }

    func register(_ view: IslandSpriteView) { views.add(view) }

    private func tick() {
        for view in views.allObjects where view.window != nil { view.redraw() }
    }
}

// MARK: - Compact

struct IslandCompactView: View {
    let model: IslandModel

    var body: some View {
        HStack(spacing: 0) {
            IslandPulseGlyph(model: model)
                .frame(width: model.wing, alignment: .leading)
                .padding(.leading, 10)
            Spacer(minLength: model.notch.width)
            IslandStatus(model: model)
                .frame(width: model.wing, alignment: .trailing)
                .padding(.trailing, 10)
        }
        .frame(height: model.notch.height)
    }
}

/// Left wing: a small text-mode indicator. A braille spinner while agents work, `!` when one
/// waits for you, `z` when everyone sleeps. Frames are swapped on a layer by the shared ticker.
struct IslandPulseGlyph: View {
    let model: IslandModel

    var body: some View {
        let mood = Mood.aggregate(model.sessions) ?? .idle
        let color = NSColor(IslandPalette.color(mood))
        let size = model.notch.height * 0.5
        IslandSpriteRepresentable(provider: { elapsed in GlyphFrames.image(mood: mood, color: color, size: size, elapsed: elapsed) },
                                  since: .distantPast)
            .frame(width: size, height: size)
    }
}

/// Renders single glyphs to small images once, then reuses them.
@MainActor
enum GlyphFrames {
    static let spinner = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
    private static var cache: [String: CGImage] = [:]

    static func image(mood: Mood, color: NSColor, size: CGFloat, elapsed: TimeInterval) -> CGImage? {
        let glyph: Character
        switch mood {
        case .working, .thinking: glyph = spinner[Int(elapsed * 8) % spinner.count]
        case .waiting: glyph = "!"
        case .error: glyph = "×"
        case .done: glyph = "✓"
        case .sleeping: glyph = "z"
        case .idle: glyph = "·"
        }
        let key = "\(glyph)-\(color.description)-\(size)"
        if let hit = cache[key] { return hit }
        let scale: CGFloat = 2
        let px = Int(size * scale)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let font = NSFont.monospacedSystemFont(ofSize: size * scale * 0.9, weight: .bold)
        let text = NSAttributedString(string: String(glyph), attributes: [.font: font, .foregroundColor: color])
        let bounds = text.size()
        text.draw(at: NSPoint(x: (CGFloat(px) - bounds.width) / 2, y: (CGFloat(px) - bounds.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        let image = ctx.makeImage()
        cache[key] = image
        return image
    }
}

/// Right wing: the most urgent thing at a glance.
struct IslandStatus: View {
    let model: IslandModel
    @State private var blink = false

    var body: some View {
        let mood = Mood.aggregate(model.sessions) ?? .idle
        let busy = model.sessions.filter { [.working, .thinking].contains($0.state.mood) }.count
        HStack(spacing: 5) {
            switch mood {
            case .sleeping:
                EmptyView() // the left wing already shows "z"
            case .done where busy == 0:
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(IslandPalette.color(.done))
            default:
                Circle()
                    .fill(IslandPalette.color(mood))
                    .frame(width: 7, height: 7)
                    .opacity(mood == .waiting && blink ? 0.3 : 1)
                    .animation(mood == .waiting ? .easeInOut(duration: 0.6).repeatForever() : .default, value: blink)
                    .onAppear { blink = true }
                Text("\(busy > 0 ? busy : model.sessions.count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(busy > 0 ? 0.9 : 0.5))
                    .contentTransition(.numericText())
            }
        }
    }
}

// MARK: - Expanded list

struct IslandListView: View {
    let model: IslandModel

    var body: some View {
        VStack(spacing: 4) {
            if model.sessions.isEmpty {
                Text("No agents running")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(height: 40)
                    .islandReveal(delay: 0.12)
            }
            ForEach(Array(model.sessions.prefix(IslandModel.maxRows).enumerated()), id: \.element.id) { index, session in
                IslandRow(model: model, session: session)
                    .islandReveal(delay: 0.12 + Double(index) * 0.03)
            }
            if let usage = model.usage {
                IslandUsageRow(usage: usage)
                    .islandReveal(delay: 0.12 + Double(min(model.sessions.count, IslandModel.maxRows)) * 0.03)
            }
        }
        .padding(.top, model.notch.height + 10)
        .padding(.horizontal, 14)
    }
}

/// Claude plan usage: the 5-hour window and the weekly one, each with a thin bar.
struct IslandUsageRow: View {
    let usage: UsageLimits

    var body: some View {
        HStack(spacing: 14) {
            if let w = usage.fiveHour { gauge(title: "5 hours".loc, window: w) }
            if let w = usage.sevenDay { gauge(title: "Week".loc, window: w) }
        }
        .padding(.horizontal, 8)
        .frame(height: IslandModel.usageHeight - 4)
        .padding(.top, 4)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 8) }
        .help("Claude plan usage".loc)
    }

    private func gauge(title: String, window: UsageLimits.Window) -> some View {
        let used = min(max(window.usedPercent, 0), 100)
        let color: Color = used >= 90 ? IslandPalette.error : used >= 70 ? IslandPalette.waiting : .white.opacity(0.75)
        return HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(color).frame(width: max(3, geo.size.width * used / 100))
                }
            }
            .frame(height: 4)
            Text("\(Int(used.rounded()))%")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
            if let reset = window.resetsAt {
                Text(Self.resetText(reset))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// "2h 14m" for the 5-hour window, "Fri 14:00" for the week.
    static func resetText(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        if seconds < 24 * 3600 {
            let f = DateComponentsFormatter()
            f.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
            f.unitsStyle = .abbreviated
            f.maximumUnitCount = 2
            return f.string(from: seconds) ?? ""
        }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE HH:mm")
        return f.string(from: date)
    }
}

struct IslandRow: View {
    let model: IslandModel
    let session: Session
    @State private var hovered = false

    var body: some View {
        let color = IslandPalette.color(session.state.mood)
        Button { model.jump(session) } label: {
            HStack(spacing: 10) {
                IslandCharacter(model: model, session: session, height: 30)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.projectName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("\(session.agent == .claude ? "Claude Code" : "Codex") · \(session.state.label.loc)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Circle().fill(color).frame(width: 7, height: 7)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(hovered ? 0.9 : 0.35))
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(.white.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Bring this session's terminal to the front")
    }
}

// MARK: - Approval

struct IslandApprovalView: View {
    let model: IslandModel
    let pending: IslandModel.Pending
    /// Allow / Deny take clicks only after the island has settled, so a click meant for
    /// something else cannot land on a request that just popped up under the pointer.
    @State private var armed = false
    static let armDelay = 0.8

    var body: some View {
        let p = pending.presentation
        VStack(alignment: .leading, spacing: 10) {
            // Header row hugs the notch: character on the left wing, count on the right.
            HStack(alignment: .center) {
                IslandCharacter(model: model, session: pending.session, height: 34)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.questions != nil ? "Claude asks".loc : p.plan != nil ? "Claude's plan".loc : p.toolName)
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(pending.session.agent == .claude ? "Claude Code" : "Codex") · \(pending.session.projectName)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
                if model.pendingTotal > 1 {
                    Text("1 of \(model.pendingTotal)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .islandReveal(delay: 0.12)

            if let questions = p.questions {
                questionContent(questions)
            } else if let plan = p.plan {
                planContent(plan)
            } else {
                commandContent(p)
            }
        }
        .padding(.top, model.notch.height + 8)
        .padding(.horizontal, 16)
        .task(id: pending.request.id) {
            armed = false
            try? await Task.sleep(for: .seconds(Self.armDelay))
            if !Task.isCancelled { armed = true }
        }
    }

    @ViewBuilder
    private func planContent(_ plan: String) -> some View {
        ScrollView(.vertical) {
            PlanText(markdown: plan, baseSize: 11.5)
                .padding(10)
        }
        .frame(height: IslandModel.planHeight)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .islandReveal(delay: 0.15)
        HStack(spacing: 8) {
            IslandButton(title: "Terminal", style: .quiet) { model.jump(pending.session) }
            if model.approvalsInApp {
                IslandButton(title: "Details", style: .quiet) { model.showDetails() }
            }
            Spacer(minLength: 4)
            if model.approvalsInApp {
                IslandButton(title: "Keep planning", style: .secondary, enabled: armed) { model.answer(pending.request.id, .deny) }
                IslandButton(title: "Approve", style: .primary, enabled: armed) { model.answer(pending.request.id, .allow) }
            } else {
                Text("Answer in the terminal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .islandReveal(delay: 0.12)
    }

    @ViewBuilder
    private func questionContent(_ questions: [AgentQuestion]) -> some View {
        if model.approvalsInApp {
            QuestionPicker(questions: questions, armed: armed) { answers in
                model.answerQuestion(pending.request.id, answers)
            }
            .id(pending.request.id)
            .islandReveal(delay: 0.15)
        } else {
            Text(questions.map(\.question).joined(separator: "\n"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 8) {
            IslandButton(title: "Terminal", style: .quiet) { model.jump(pending.session) }
            Spacer()
            if !model.approvalsInApp {
                Text("Answer in the terminal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .islandReveal(delay: 0.12)
    }

    @ViewBuilder
    private func commandContent(_ p: RequestPresentation) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                if let subject = p.subject {
                    Text(subject)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text(p.body)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.92))
            }
            .font(.system(size: 11.5, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .islandReveal(delay: 0.15)

            buttons(p)
                .islandReveal(delay: 0.12)
    }

    @ViewBuilder
    private func buttons(_ p: RequestPresentation) -> some View {
        HStack(spacing: 8) {
            IslandButton(title: "Terminal", style: .quiet) { model.jump(pending.session) }
            if model.approvalsInApp {
                IslandButton(title: "Details", style: .quiet) { model.showDetails() }
            }
            if let danger = p.danger {
                Label(danger, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandPalette.error)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.approvalsInApp {
                IslandButton(title: "Deny", style: .secondary, enabled: armed) { model.answer(pending.request.id, .deny) }
                IslandButton(title: "Allow", style: p.danger == nil ? .primary : .danger, enabled: armed) {
                    model.answer(pending.request.id, .allow)
                }
            } else {
                Text("Answer in the terminal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}

struct IslandButton: View {
    enum Style { case primary, secondary, quiet, danger }
    let title: String
    let style: Style
    var enabled = true
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button { if enabled { action() } } label: {
            Text(title.loc)
                .font(.system(size: 12, weight: style == .quiet ? .medium : .semibold))
                .padding(.horizontal, style == .quiet ? 10 : 16)
                .frame(height: 28)
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .contentShape(Capsule())
                .scaleEffect(hovered ? 1.04 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.4), value: hovered)
                .opacity(enabled ? 1 : 0.45)
                .animation(.easeOut(duration: 0.2), value: enabled)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .onHover { hovered = $0 }
    }

    private var foreground: Color {
        switch style {
        case .primary: .black
        case .secondary: .white
        case .quiet: .white.opacity(hovered ? 0.95 : 0.65)
        case .danger: .white
        }
    }

    private var background: Color {
        switch style {
        case .primary: .white.opacity(hovered ? 1 : 0.92)
        case .secondary: .white.opacity(hovered ? 0.22 : 0.14)
        case .quiet: .white.opacity(hovered ? 0.1 : 0)
        case .danger: IslandPalette.error.opacity(hovered ? 0.95 : 0.8)
        }
    }
}
