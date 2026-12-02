import AppKit
import DeskmatesCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String, Hashable {
    case general, agents, characters, license, about
}

@MainActor
@Observable
final class SettingsNavigation {
    var tab: SettingsTab = .general
}

/// Everything the settings screens talk to.
@MainActor
struct SettingsContext {
    let hooks: HookManager
    let studio: StudioController
    let island: IslandController
    let license: LicenseController
    let sounds: SoundPlayer
    let usage: UsageMonitor
    let updater: Updater
    let navigation: SettingsNavigation
    /// Show in Dock changed.
    let applyDock: () -> Void
    /// Notch island switched on or off.
    let applyIsland: () -> Void
    /// Opens the first-launch tour again.
    let showTour: () -> Void
}

struct SettingsView: View {
    let context: SettingsContext
    @Bindable var navigation: SettingsNavigation

    private static let orb: NSImage? = Bundle.main.url(forResource: "orb", withExtension: "png", subdirectory: "Myth")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        let palette = Theme.shared.palette
        VStack(spacing: 0) {
            SettingsBanner()
            tabs
                // A mostly solid layer under the controls; the engraving stays a backdrop.
                .background(palette.deep.opacity(0.94), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(palette.paper)
        .tint(palette.accent)
        .environment(\.colorScheme, .dark)
        .background {
            // The engraving fills the window behind everything, fading out towards the bottom.
            // A figure per tab, standing on the right; the panel below covers its base.
            ZStack(alignment: .topTrailing) {
                palette.ink
                Group {
                    if navigation.tab == .general, let orb = Self.orb {
                        // The General tab shows the user's own orb picture as it is, not as glyphs.
                        Image(nsImage: orb)
                            .resizable()
                            .frame(width: 300, height: 300)
                            .blendMode(.screen) // its pure black melts into the window
                            .accessibilityHidden(true)
                    } else {
                        AsciiFigure(figure: navigation.tab.figure, size: 300)
                    }
                }
                    .padding(.trailing, 8)
                    .padding(.top, 6)
                    .id(navigation.tab.figure)
                    .transition(.opacity)
            }
            .ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.25), value: palette)
        .animation(.easeInOut(duration: 0.35), value: navigation.tab)
    }

    private var tabs: some View {
        TabView(selection: $navigation.tab) {
            GeneralSettingsView(context: context)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            AgentsSettingsView(hooks: context.hooks)
                .tabItem { Label("Agents", systemImage: "terminal") }
                .tag(SettingsTab.agents)
            CharactersSettingsView(studio: context.studio, license: context.license)
                .tabItem { Label("Characters", systemImage: "person.2") }
                .tag(SettingsTab.characters)
            LicenseSettingsView(license: context.license)
                .tabItem { Label("License", systemImage: "key") }
                .tag(SettingsTab.license)
            AboutSettingsView(showTour: context.showTour)
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .padding(.top, 4)
    }
}

// MARK: - Look

extension SettingsTab {
    /// A different figure behind each tab.
    var figure: Figure {
        switch self {
        case .general: .bust
        case .agents: .owl
        case .characters: .amphora
        case .license: .temple
        case .about: .laurel
        }
    }
}

/// The app name, at the top of every tab.
struct SettingsBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Deskmates")
                .font(.classicTitle(46))
            Text("Your agents, at their desks")
                .classicLabel()
                .opacity(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26)
        .padding(.top, 40) // clears the transparent title bar
        .padding(.bottom, 18)
    }
}

/// Tint of the figures' glyphs, shown as little swatches.
struct PalettePicker: View {
    var body: some View {
        let theme = Theme.shared
        HStack(spacing: 12) {
            ForEach(ThemePalette.allCases) { palette in
                Button { theme.palette = palette } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.ink)
                            Circle().fill(palette.accent).frame(width: 16, height: 16).offset(x: 10, y: 6)
                        }
                        .frame(width: 64, height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.paper.opacity(theme.palette == palette ? 0.95 : 0.2),
                                          lineWidth: theme.palette == palette ? 2 : 1))
                        Text(palette.title).classicLabel(10)
                            .opacity(theme.palette == palette ? 1 : 0.6)
                    }
                }
                .buttonStyle(.plain)
                .help("Print the art in \(palette.title.lowercased())")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Usage

private struct UsageSection: View {
    @Bindable var usage: UsageMonitor

    var body: some View {
        Section("Claude usage") {
            Toggle("Show Claude plan usage in the notch", isOn: $usage.accountEnabled)
            Text("Deskmates reads Claude Code's sign-in from your keychain to ask Anthropic how much of your 5-hour and weekly limits you have used. macOS asks you once. Terminal sessions also send it through the status line, without asking.")
                .font(.caption)
                .foregroundStyle(.secondary)
            switch usage.accountStatus {
            case .denied:
                HStack {
                    Label("Keychain access was refused.", systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Try again") { usage.retry() }
                }
            case .signedOut:
                Label("No Claude Code sign-in found. Run claude once and sign in.", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.caption).foregroundStyle(.secondary)
            case .failed:
                HStack {
                    Label("Could not reach Anthropic.", systemImage: "wifi.exclamationmark")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try again") { usage.retry() }
                }
            case .off, .idle, .ok:
                EmptyView()
            }
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    let context: SettingsContext

    @AppStorage(PrefKey.showInDock) private var showInDock = true
    @AppStorage("studio.visible") private var studioVisible = true
    @AppStorage("studio.scale") private var scale = 2
    @AppStorage("studio.alwaysOnTop") private var alwaysOnTop = true
    @AppStorage("studio.sticker") private var sticker = false
    @AppStorage(PrefKey.notifications) private var notifications = true
    @AppStorage(IslandPreferences.enabledKey) private var islandEnabled = true
    @State private var otherIslandRunning = IslandPreferences.otherIslandRunning
    @AppStorage(PrefKey.soundsEnabled) private var soundsEnabled = true
    @AppStorage(PrefKey.soundsVolume) private var volume = 0.5

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginStatus = LoginItem.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Look") {
                PalettePicker()
            }

            Section("App") {
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                loginNote
                Toggle("Show in Dock", isOn: $showInDock)
                    .onChange(of: showInDock) { context.applyDock() }
            }

            Section("Studio") {
                Toggle("Show studio", isOn: $studioVisible)
                    .onChange(of: studioVisible) { context.studio.setVisible(studioVisible) }
                Picker("Size", selection: $scale) {
                    Text("2×").tag(2)
                    Text("3×").tag(3)
                    Text("4×").tag(4)
                }
                .pickerStyle(.segmented)
                .onChange(of: scale) { context.studio.setScale(scale) }
                Toggle("Always on top", isOn: $alwaysOnTop)
                    .onChange(of: alwaysOnTop) { context.studio.setAlwaysOnTop(alwaysOnTop) }
                Toggle("Sticker mode (no window background)", isOn: $sticker)
                    .onChange(of: sticker) { context.studio.setSticker(sticker) }
            }

            Section("Notch") {
                Toggle("Show deskmates in the notch", isOn: $islandEnabled)
                    .onChange(of: islandEnabled) {
                        context.island.enabled = islandEnabled
                        context.applyIsland()
                    }
                Text("Your sessions sit next to the notch. Hover to see them all; approval requests open there with Allow and Deny.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if islandEnabled && otherIslandRunning {
                    Label("DynamicIsland is running too. Both draw on the notch, so quit one of them.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .onAppear { otherIslandRunning = IslandPreferences.otherIslandRunning }

            UsageSection(usage: context.usage)

            Section("Alerts") {
                Toggle("Notify me when an agent needs approval and the studio is hidden", isOn: $notifications)
                Toggle("Sounds", isOn: $soundsEnabled)
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(value: $volume, in: 0...1) { Text("Volume") }
                        .labelsHidden()
                        .accessibilityLabel("Sound volume")
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .disabled(!soundsEnabled)
                ForEach(SoundPlayer.Sound.allCases) { sound in
                    SoundRow(sound: sound, player: context.sounds)
                }
                .disabled(!soundsEnabled)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshLogin)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshLogin() }
    }

    @ViewBuilder private var loginNote: some View {
        if let loginError {
            Text(loginError.loc).font(.callout).foregroundStyle(.red)
        } else if loginStatus == .requiresApproval {
            HStack {
                Text("macOS needs your OK in System Settings > General > Login Items.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items") { LoginItem.openSystemSettings() }
            }
        } else if !LoginItem.isInApplications {
            Text("Move Deskmates to the Applications folder first; launch at login points at this copy of the app.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            loginError = nil
        } catch {
            loginError = "Could not change launch at login: \(error.localizedDescription)"
        }
        refreshLogin()
    }

    private func refreshLogin() {
        loginStatus = LoginItem.status
        launchAtLogin = loginStatus == .enabled || loginStatus == .requiresApproval
    }
}

// MARK: - Characters

struct CharactersSettingsView: View {
    let studio: StudioController
    let license: LicenseController
    @State private var revision = 0

    var body: some View {
        let allowed = license.features.characterSelection
        Form {
            Section {
                ForEach(Deskmates.Agent.allCases, id: \.self) { agent in
                    Picker(agent.displayName, selection: binding(for: agent)) {
                        ForEach(studio.library.characterNames, id: \.self) { Text($0).tag($0) }
                    }
                    .disabled(!allowed)
                }
                if !allowed {
                    Text("Free Mode uses the default characters. Pro lets you pick any character, including your own.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Character per agent")
            }

            Section {
                HStack {
                    Button("Open Characters Folder") { studio.openCharactersFolder() }
                    Button("Reload") {
                        studio.library.reload()
                        revision += 1
                    }
                    Spacer()
                }
                Text("Drop a folder with sheet.png and sheet.json here. Changes show up in the studio right away.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(studio.library.problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
            } header: {
                Text("Your characters")
            }
        }
        .formStyle(.grouped)
        .id(revision)
    }

    private func binding(for agent: Deskmates.Agent) -> Binding<String> {
        Binding(get: { StudioPreferences.character(for: agent) },
                set: { studio.setCharacter($0, for: agent); revision += 1 })
    }
}

// MARK: - License

struct LicenseSettingsView: View {
    @Bindable var license: LicenseController
    @State private var key = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    Text(license.entitlement.summary).fontWeight(.medium)
                }
                if let record = license.record {
                    LabeledContent("Key", value: record.maskedKey)
                    if let last = record.lastValidatedAt {
                        LabeledContent("Last checked", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if record.rejected {
                        Text("The license server no longer accepts this key.").foregroundStyle(.red)
                    }
                    HStack {
                        Spacer()
                        Button("Deactivate This Mac") { Task { await license.deactivate() } }
                            .disabled(license.busy)
                    }
                } else {
                    HStack {
                        TextField("License key", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit(activate)
                        Button("Activate", action: activate)
                            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || license.busy)
                    }
                    HStack {
                        Link("Buy Deskmates", destination: LicenseConfig.purchaseURL)
                        Spacer()
                        if license.busy { ProgressView().controlSize(.small) }
                    }
                }
                if let message = license.message {
                    Text(message.loc).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } header: {
                Text("License")
            }

            Section("Free and Pro") {
                featureRow("Studio with your agents", free: "1 session", pro: "All sessions")
                featureRow("Notifications and Today stats", free: "Yes", pro: "Yes")
                featureRow("Approve or deny from Deskmates", free: "—", pro: "Yes")
                featureRow("Hotkeys ⌥⌘Y / ⌥⌘N / ⌥⌘J", free: "—", pro: "Yes")
                featureRow("Pick characters", free: "—", pro: "Yes")
                Text("The first 2 days include everything. The key is checked at most once a day; offline you keep Pro for 14 days.")
                    .font(.callout).foregroundStyle(.secondary)
                if LicenseConfig.useSandbox {
                    Text("Using the Polar sandbox (license.sandbox).").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func activate() {
        let value = key
        Task {
            await license.activate(key: value)
            if license.record != nil { key = "" }
        }
    }

    private func featureRow(_ title: String, free: String, pro: String) -> some View {
        HStack {
            Text(title.loc)
            Spacer()
            Text(free.loc).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
            Text(pro.loc).frame(width: 80, alignment: .trailing)
        }
        .font(.callout)
    }
}

// MARK: - Updates

private struct UpdatesSection: View {
    let updater: Updater
    @State private var automatic = false

    var body: some View {
        Section("Updates") {
            if let reason = updater.unavailableReason {
                Text(reason.loc).foregroundStyle(.secondary)
            } else {
                Toggle("Check for updates automatically", isOn: $automatic)
                    .onChange(of: automatic) { updater.automaticallyChecks = automatic }
                HStack {
                    Button("Check Now") { updater.checkForUpdates() }
                    Spacer()
                    if let last = updater.lastCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Updates are signed and checked before they install. Deskmates must be in Applications.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { automatic = updater.automaticallyChecks }
    }
}

// MARK: - About

struct AboutSettingsView: View {
    let showTour: () -> Void
    private let logCommand = #"log stream --level debug --predicate 'subsystem == "app.deskmates"'"#

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: PixelIcon.face(mood: .idle, pointsPerPixel: 5, withBadge: false))
                        .interpolation(.none)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Deskmates").font(.title2.weight(.semibold))
                        Text("Version \(version)").foregroundStyle(.secondary).textSelection(.enabled)
                        Link("Website", destination: URL(string: "https://llkkenans.github.io/deskmates/")!)
                    }
                    Spacer()
                    Button("Show Welcome Tour", action: showTour)
                }
                .padding(.vertical, 4)
            }
            Section("Logs") {
                Text("Deskmates logs with os.Logger, subsystem app.deskmates. Open Console and search for it, or run:")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Text(logCommand)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(logCommand, forType: .string)
                    }
                }
                HStack {
                    Button("Open Console") {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Console") {
                            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                    Button("Show Data Folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([DeskmatesPaths().supportDirectory])
                    }
                    Spacer()
                }
            }
            Section {
                Text("Everything stays on this Mac. The only network calls are the license check and the daily update check.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}


/// One sound in Settings: on/off plus a Play button to hear it.
private struct SoundRow: View {
    let sound: SoundPlayer.Sound
    let player: SoundPlayer
    @AppStorage private var isOn: Bool

    init(sound: SoundPlayer.Sound, player: SoundPlayer) {
        self.sound = sound
        self.player = player
        _isOn = AppStorage(wrappedValue: sound.onByDefault, sound.prefKey)
    }

    var body: some View {
        HStack {
            Toggle(sound.title, isOn: $isOn)
            Spacer()
            Button {
                player.play(sound, force: true)
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .help("Play")
            .accessibilityLabel("Play \(sound.title)")
        }
    }
}
