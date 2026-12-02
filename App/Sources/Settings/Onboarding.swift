import AppKit
import DeskmatesCore
import SwiftUI

/// The first-launch tour: welcome, connect the agents, pick where deskmates show up, a few
/// extras, done. Everything it sets is also in Settings; nothing is written without a click.
@MainActor
final class OnboardingController {
    static let doneKey = "onboarding.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    private let context: SettingsContext
    private let onFinish: () -> Void
    private let openSettings: () -> Void
    private var window: NSWindow?
    private let model = OnboardingModel()

    init(context: SettingsContext, openSettings: @escaping () -> Void, onFinish: @escaping () -> Void) {
        self.context = context
        self.openSettings = openSettings
        self.onFinish = onFinish
    }

    func show(step: OnboardingModel.Step = .welcome) {
        model.step = step
        if window == nil {
            let view = OnboardingView(context: context, model: model,
                                      finish: { [weak self] in self?.finish() },
                                      openSettings: { [weak self] in
                                          self?.finish()
                                          DispatchQueue.main.async { self?.openSettings() }
                                      })
            let host = NSHostingController(rootView: view.frame(width: 700, height: 500))
            let window = NSWindow(contentViewController: host)
            window.title = String(localized: "Welcome to Deskmates")
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = Theme.shared.palette.nsInk
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closed() }
            }
            self.window = window
        }
        context.hooks.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        window?.close()
    }

    /// Closing the window early counts as done too: the tour never nags twice.
    private func closed() {
        let first = !Self.isDone
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        if first { onFinish() }
    }

    #if DEBUG
    /// For screenshots: the window's number.
    var windowNumber: Int? { window?.windowNumber }
    #endif
}

@MainActor
@Observable
final class OnboardingModel {
    enum Step: Int, CaseIterable {
        case welcome, agents, look, extras, done

        init?(name: String) {
            guard let step = Self.allCases.first(where: { "\($0)" == name }) else { return nil }
            self = step
        }
    }

    var step: Step = .welcome
    var forward = true

    func go(_ step: Step) {
        forward = step.rawValue > self.step.rawValue
        withAnimation(.easeInOut(duration: 0.3)) { self.step = step }
    }

    func next() { Step(rawValue: step.rawValue + 1).map(go) }
    func back() { Step(rawValue: step.rawValue - 1).map(go) }
}

struct OnboardingView: View {
    let context: SettingsContext
    @Bindable var model: OnboardingModel
    let finish: () -> Void
    let openSettings: () -> Void

    var body: some View {
        let palette = Theme.shared.palette
        ZStack(alignment: .topTrailing) {
            palette.ink.ignoresSafeArea()
            AsciiFigure(figure: figure, size: 250)
                .opacity(0.5)
                .padding(.trailing, 6)
                .padding(.top, 70)
                .id(figure)
                .transition(.opacity)

            VStack(alignment: .leading, spacing: 0) {
                StepDots(current: model.step)
                    .padding(.top, 44)
                    .padding(.bottom, 26)
                Group {
                    switch model.step {
                    case .welcome: WelcomeStep()
                    case .agents: AgentsStep(hooks: context.hooks)
                    case .look: LookStep(context: context)
                    case .extras: ExtrasStep(usage: context.usage)
                    case .done: DoneStep()
                    }
                }
                .id(model.step)
                .transition(.asymmetric(insertion: .move(edge: model.forward ? .trailing : .leading).combined(with: .opacity),
                                        removal: .opacity))
                .frame(maxWidth: 390, alignment: .leading)
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 28)
        }
        .foregroundStyle(palette.paper)
        .tint(palette.accent)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.3), value: figure)
    }

    private var figure: Figure {
        switch model.step {
        case .welcome: .bust
        case .agents: .owl
        case .look: .temple
        case .extras: .amphora
        case .done: .laurel
        }
    }

    private var footer: some View {
        HStack {
            if model.step != .welcome {
                Button("Back") { model.back() }
                    .buttonStyle(.classic(.quiet))
            }
            Spacer()
            if model.step == .done {
                Button("Open Settings", action: openSettings)
                .buttonStyle(.classic(.secondary))
                Button("Finish", action: finish)
                    .buttonStyle(.classic(.primary))
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(model.step == .welcome ? "Get started" : "Continue") { model.next() }
                    .buttonStyle(.classic(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Pieces

private struct StepDots: View {
    let current: OnboardingModel.Step

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingModel.Step.allCases, id: \.self) { step in
                Capsule()
                    .fill(Theme.shared.palette.paper.opacity(step == current ? 0.9 : 0.2))
                    .frame(width: step == current ? 22 : 6, height: 6)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: current)
    }
}

private struct StepHeader: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.classicTitle(34))
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(.classicBody(14))
                .opacity(0.72)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 22)
    }
}

/// A rounded row on a slightly lighter panel.
private struct OptionRow<Accessory: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .frame(width: 24)
                .opacity(0.8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.classicBody(13, weight: .semibold))
                Text(detail).font(.classicBody(11)).opacity(0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.shared.palette.deep.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        StepHeader(title: "Welcome to Deskmates",
                   text: "Your coding agents get a desk of their own. Each Claude Code or Codex session shows up as a little character next to your notch, and when one needs you, you can answer right there.")
        VStack(alignment: .leading, spacing: 8) {
            Label("See every session at a glance", systemImage: "eye")
            Label("Allow, deny or answer without switching windows", systemImage: "checkmark.bubble")
            Label("Nothing leaves your Mac", systemImage: "lock")
        }
        .font(.classicBody(13))
        .opacity(0.85)
    }
}

private struct AgentsStep: View {
    @Bindable var hooks: HookManager
    @State private var proposal: HookManager.Proposal?
    @State private var errorMessage: String?

    var body: some View {
        StepHeader(title: "Connect your agents",
                   text: "Deskmates listens through hooks in each agent's settings file. You see the exact change before anything is written, and you can remove it any time.")
        VStack(spacing: 8) {
            ForEach(Deskmates.Agent.allCases, id: \.self) { agent in
                OptionRow(symbol: "terminal", title: LocalizedStringKey(agent.displayName), detail: detail(agent)) {
                    accessory(agent)
                }
            }
        }
        if let errorMessage {
            Text(errorMessage).font(.caption).foregroundStyle(.orange).padding(.top, 8)
        }
        Text("Sessions that are already running pick up hook changes after you restart them.")
            .font(.classicBody(11))
            .opacity(0.5)
            .padding(.top, 12)
            .fixedSize(horizontal: false, vertical: true)
        Color.clear.frame(height: 0)
            .sheet(item: $proposal) { proposal in
                ConsentSheet(proposal: proposal,
                             onCancel: { self.proposal = nil },
                             onConfirm: { confirm(proposal) })
            }
    }

    private func detail(_ agent: Deskmates.Agent) -> LocalizedStringKey {
        switch hooks.statuses[agent] ?? .notFound {
        case .notFound: "Not found on this Mac"
        case .notInstalled: "Not connected yet"
        case .installed: "Connected"
        case .outdated: "Connected, needs an update"
        case .problem: "Its settings file could not be read"
        }
    }

    @ViewBuilder
    private func accessory(_ agent: Deskmates.Agent) -> some View {
        switch hooks.statuses[agent] ?? .notFound {
        case .notFound, .problem:
            EmptyView()
        case .installed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color(red: 0.42, green: 0.86, blue: 0.5))
        case .notInstalled:
            Button("Connect…") { open(agent) }.buttonStyle(.classic(.primary))
        case .outdated:
            Button("Update…") { open(agent) }.buttonStyle(.classic(.secondary))
        }
    }

    private func open(_ agent: Deskmates.Agent) {
        do {
            errorMessage = nil
            proposal = try hooks.propose(.install, for: agent)
        } catch {
            errorMessage = String(describing: error)
            hooks.refresh()
        }
    }

    private func confirm(_ proposal: HookManager.Proposal) {
        self.proposal = nil
        do { try hooks.apply(proposal) } catch {
            errorMessage = error.localizedDescription
            hooks.refresh()
        }
    }
}

private struct LookStep: View {
    let context: SettingsContext
    @AppStorage(IslandPreferences.enabledKey) private var islandEnabled = true
    @AppStorage("studio.visible") private var studioVisible = true

    var body: some View {
        StepHeader(title: "Where should they sit?",
                   text: "Pick one or both. You can change this later in Settings.")
        VStack(spacing: 8) {
            OptionRow(symbol: "rectangle.topthird.inset.filled", title: "Notch island",
                      detail: "Small and always there. Hover the notch to see everyone; requests open in it.") {
                Toggle("", isOn: $islandEnabled).toggleStyle(.switch).labelsHidden()
            }
            OptionRow(symbol: "macwindow", title: "Studio window",
                      detail: "A pixel room where everyone has a desk. Toggle it with ⌥⌘J.") {
                Toggle("", isOn: $studioVisible).toggleStyle(.switch).labelsHidden()
            }
        }
        .onChange(of: islandEnabled) {
            context.island.enabled = islandEnabled
            context.applyIsland()
        }
        .onChange(of: studioVisible) { context.studio.setVisible(studioVisible) }
    }
}

private struct ExtrasStep: View {
    @Bindable var usage: UsageMonitor
    @AppStorage(PrefKey.soundsEnabled) private var soundsEnabled = true
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        StepHeader(title: "A few extras",
                   text: "All optional, all in Settings later.")
        VStack(spacing: 8) {
            OptionRow(symbol: "power", title: "Open at login",
                      detail: "So your deskmates are there when you start working.") {
                Toggle("", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            OptionRow(symbol: "gauge.with.dots.needle.50percent", title: "Claude plan usage",
                      detail: "Your 5-hour and weekly limits under the list. macOS asks once to let Deskmates read Claude Code's sign-in.") {
                Toggle("", isOn: $usage.accountEnabled).toggleStyle(.switch).labelsHidden()
            }
            OptionRow(symbol: "speaker.wave.2", title: "Sounds",
                      detail: "A soft chime when an agent needs you or finishes.") {
                Toggle("", isOn: $soundsEnabled).toggleStyle(.switch).labelsHidden()
            }
        }
        if let loginError {
            Text(loginError).font(.caption).foregroundStyle(.orange).padding(.top, 8)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = LoginItem.isEnabled
    }
}

private struct DoneStep: View {
    var body: some View {
        StepHeader(title: "You're all set",
                   text: "Start a new Claude Code or Codex session and its deskmate walks in. When it asks for something, the notch opens with the question.")
        VStack(alignment: .leading, spacing: 8) {
            Label("Hover the notch to see every session", systemImage: "cursorarrow.motionlines")
            Label("Click a session to jump to its window", systemImage: "arrow.up.forward.app")
            Label("Deskmates lives in the menu bar", systemImage: "menubar.rectangle")
        }
        .font(.classicBody(13))
        .opacity(0.85)
    }
}
