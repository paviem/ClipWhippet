import AppKit
import ApplicationServices
import ClipWhippetCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

enum SettingsTab: String {
    case general, history, recognition
}

/// Which tab Settings shows, so other parts of the app can open it at the right place.
@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var tab: SettingsTab = .general
}

@MainActor
final class SettingsWindowController {
    private unowned let model: AppModel
    private var window: NSWindow?
    private let navigation = SettingsNavigation()

    init(model: AppModel) {
        self.model = model
    }

    func show(tab: SettingsTab? = nil) {
        if let tab { navigation.tab = tab }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model, navigation: navigation))
            let window = NSWindow(contentViewController: hosting)
            window.title = "ClipWhippet Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    let model: AppModel
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        TabView(selection: $navigation.tab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            HistorySettings(model: model, settings: model.settings)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(SettingsTab.history)
            OCRSettings(settings: model.settings)
                .tabItem { Label("Text Recognition", systemImage: "text.viewfinder") }
                .tag(SettingsTab.recognition)
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: History

private struct HistorySettings: View {
    let model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var itemCount = 0
    @State private var selectedApp: String?

    var body: some View {
        Form {
            Section {
                Picker("Keep items for", selection: $settings.retentionDays) {
                    ForEach(AppSettings.retentionChoices, id: \.self) { days in
                        Text(Self.retentionLabel(days)).tag(days)
                    }
                }
                Picker("Keep at most", selection: $settings.maxItems) {
                    ForEach(AppSettings.maxItemChoices, id: \.self) { count in
                        Text(count == 0 ? "No limit" : "\(count.formatted()) items").tag(count)
                    }
                }
                Text("Pinned items are always kept. Older items are removed automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Items in history", value: itemCount.formatted())
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.directory])
                    }
                    Spacer()
                    Button("Clear History…", role: .destructive) {
                        model.clearHistory()
                        refresh()
                    }
                }
            }

            Section {
                ExcludedAppsList(settings: settings, selection: $selectedApp)
                HStack {
                    Button {
                        addApp()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Add an app")
                    Button {
                        if let selectedApp { settings.excludedBundleIDs.removeAll { $0 == selectedApp } }
                        selectedApp = nil
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(selectedApp == nil)
                    .help("Remove the selected app")
                    Spacer()
                    Button("Restore Defaults") { settings.resetExcludedApps() }
                }
            } header: {
                Text("Never save copies from")
            } footer: {
                Text("Items that apps mark as private, such as passwords, are never saved either.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(model.$revision) { _ in refresh() }
    }

    private func refresh() {
        itemCount = (try? model.store.count()) ?? 0
    }

    static func retentionLabel(_ days: Int) -> String {
        switch days {
        case 0: "Forever"
        case 1: "1 day"
        default: "\(days) days"
        }
    }

    private func addApp() {
        let open = NSOpenPanel()
        open.title = "Choose Apps to Exclude"
        open.prompt = "Exclude"
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowedContentTypes = [.application]
        open.allowsMultipleSelection = true
        guard open.runModal() == .OK else { return }
        for url in open.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !settings.excludedBundleIDs.contains(id) {
                settings.excludedBundleIDs.append(id)
            }
        }
    }
}

private struct ExcludedAppsList: View {
    @ObservedObject var settings: AppSettings
    @Binding var selection: String?

    var body: some View {
        List(selection: $selection) {
            ForEach(settings.excludedBundleIDs.sorted(by: { Self.name(for: $0) < Self.name(for: $1) }), id: \.self) { id in
                HStack(spacing: 8) {
                    Image(nsImage: Self.icon(for: id))
                        .resizable()
                        .frame(width: 18, height: 18)
                    Text(Self.name(for: id))
                    if Self.appURL(for: id) == nil {
                        Text("not installed").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .tag(id)
            }
        }
        .frame(height: 150)
    }

    static func appURL(for id: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    /// Names for the default exclusions, for when the app isn't installed.
    private static let knownNames = [
        "com.apple.Passwords": "Passwords",
        "com.apple.keychainaccess": "Keychain Access",
        "com.1password.1password": "1Password",
        "com.agilebits.onepassword7": "1Password 7",
        "com.bitwarden.desktop": "Bitwarden",
        "org.keepassxc.keepassxc": "KeePassXC",
        "com.lastpass.LastPass": "LastPass",
        "com.dashlane.dashlanephonefinal": "Dashlane",
        "in.sinew.Enpass-Desktop": "Enpass",
        "me.proton.pass.electron": "Proton Pass",
    ]

    static func name(for id: String) -> String {
        guard let url = appURL(for: id) else { return knownNames[id] ?? id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(for id: String) -> NSImage {
        guard let url = appURL(for: id) else {
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: Text recognition

private struct OCRSettings: View {
    @ObservedObject var settings: AppSettings

    /// Supported languages with readable names, sorted by name.
    private let languages: [(code: String, name: String)] = OCRService.supportedLanguages
        .map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    var body: some View {
        Form {
            Section {
                Toggle("Read text in copied images", isOn: $settings.autoOCR)
                Text("Runs on this Mac in the background, so you can search for words inside screenshots and pictures you copy.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Edit captured text before copying", isOn: $settings.reviewCapturedText)
                Text("After you capture text from the screen, it opens in an editor so you can fix it. Press ⌘↩ to copy. When off, the text is copied right away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Language", selection: languageBinding) {
                    Text("Automatic").tag("")
                    Divider()
                    ForEach(languages, id: \.code) { language in
                        Text(language.name).tag(language.code)
                    }
                }
                Text("Automatic works for most text. Choose a language if text in it is read poorly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Text("Drop images or PDFs on the menu bar icon or the clipboard panel to read their text. PDFs are read up to \(DocumentReader.maxPDFPages) pages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var languageBinding: Binding<String> {
        Binding(
            get: { settings.ocrLanguages.first ?? "" },
            set: { settings.ocrLanguages = $0.isEmpty ? [] : [$0] }
        )
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Section("Updates") {
            Toggle("Automatically check for updates", isOn: $updater.automaticallyChecks)
            LabeledContent("Version \(updater.currentVersion)") {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        }
    }
}

private struct GeneralSettings: View {
    let model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var accessibilityGranted = Permissions.accessibility
    @State private var screenRecordingGranted = Permissions.screenRecording

    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Open clipboard panel:", name: .togglePanel)
                KeyboardShortcuts.Recorder("Capture text:", name: .captureText)
                KeyboardShortcuts.Recorder("Capture table:", name: .captureTable)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            if let updater = model.updater {
                UpdateSettings(updater: updater)
            }

            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if accessibilityGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings…") { Permissions.requestAccessibility() }
                    }
                }
                Text("Needed to paste straight into other apps. Without it, ClipWhippet copies the item and you press ⌘V.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("Screen Recording") {
                    if screenRecordingGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings…") { Permissions.requestScreenRecording() }
                    }
                }
                Text("Needed to read text on screen. Captures are processed on this Mac and never uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        accessibilityGranted = Permissions.accessibility
        screenRecordingGranted = Permissions.screenRecording
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }


    private func setLaunchAtLogin(_ enabled: Bool) {
        let isEnabled = SMAppService.mainApp.status == .enabled
        guard enabled != isEnabled else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = "Couldn't change this: \(error.localizedDescription). Move ClipWhippet to Applications and try again."
            launchAtLogin = isEnabled
        }
    }

}
