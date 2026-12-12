import AppKit
import Combine
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case shortcuts
    case permissions
    case updates
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("settings.tab.general")
        case .shortcuts: return L("settings.tab.shortcuts")
        case .permissions: return L("settings.tab.permissions")
        case .updates: return L("settings.tab.updates")
        case .about: return L("settings.tab.about")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .permissions: return "lock.shield"
        case .updates: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}

@MainActor
final class SettingsTabState: ObservableObject {
    @Published var tab: SettingsTab = .general
}

@MainActor
final class SettingsWindowController {
    let tabState = SettingsTabState()
    private var window: SettingsWindow?

    func show<Content: View>(tab: SettingsTab, @ViewBuilder content: () -> Content) {
        tabState.tab = tab

        if window == nil {
            let win = SettingsWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 470),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = L("settings.title")
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: AnyView(content()))
            win.center()
            window = win
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Esc closes the window through the usual responder chain.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var screenshot: ScreenshotService
    @EnvironmentObject var updater: AppUpdater
    @EnvironmentObject var hotkeys: HotkeyManager
    @EnvironmentObject var tabState: SettingsTabState

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("autoOpenAnnotator") private var autoOpenAnnotator = true
    @AppStorage("annotatorSaveToHistory") private var saveScreenshotsToHistory = true
    @AppStorage("maxHistoryItems") private var maxHistoryItems = 100

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var screenGranted = false
    @State private var accessibilityGranted = false
    @State private var showClearConfirm = false
    @State private var showUninstallConfirm = false
    @State private var uninstallError: String?

    private let permissionTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                content
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 600, height: 470)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { refreshPermissions() }
        .onReceive(permissionTimer) { _ in
            screenGranted = ScreenshotService.hasScreenPermission()
            accessibilityGranted = ClipboardManager.hasAccessibilityPermission()
        }
        .alert(L("settings.clear_history"), isPresented: $showClearConfirm) {
            Button(L("common.cancel"), role: .cancel) {}
            Button(L("settings.clear_history_confirm"), role: .destructive) {
                store.clearAll()
            }
        } message: {
            Text(L("settings.clear_history_detail"))
        }
        .alert(L("settings.uninstall"), isPresented: $showUninstallConfirm) {
            Button(L("common.cancel"), role: .cancel) {}
            Button(L("settings.uninstall_confirm"), role: .destructive) {
                performUninstall()
            }
        } message: {
            Text(L("settings.uninstall_message"))
        }
        .alert(
            L("settings.uninstall_failed"),
            isPresented: Binding(
                get: { uninstallError != nil },
                set: { if !$0 { uninstallError = nil } }
            )
        ) {
            Button("OK") { uninstallError = nil }
        } message: {
            Text(uninstallError ?? "")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsTab.allCases) { tab in
                Button {
                    tabState.tab = tab
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.icon)
                            .frame(width: 16)
                        Text(tab.title)
                            .font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tabState.tab == tab ? Color.accentColor.opacity(0.15) : Color.clear)
                    )
                    .foregroundStyle(tabState.tab == tab ? Color.accentColor : Color.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(10)
        .frame(width: 160)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch tabState.tab {
        case .general: generalTab
        case .shortcuts: shortcutsTab
        case .permissions: permissionsTab
        case .updates: updatesTab
        case .about: aboutTab
        }
    }

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(L("settings.tab.general"))

            Toggle(L("menu.auto_annotator"), isOn: $autoOpenAnnotator)
                .font(.system(size: 12))

            Toggle(L("settings.save_to_history"), isOn: $saveScreenshotsToHistory)
                .font(.system(size: 12))

            Toggle(L("menu.launch_at_login"), isOn: $launchAtLogin)
                .font(.system(size: 12))
                .onChange(of: launchAtLogin) { enabled in
                    if enabled {
                        try? SMAppService.mainApp.register()
                    } else {
                        try? SMAppService.mainApp.unregister()
                    }
                }

            Divider()

            HStack(spacing: 8) {
                Text(L("menu.max_items"))
                    .font(.system(size: 12))
                Spacer()
                TextField("", value: $maxHistoryItems, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                Stepper("", value: $maxHistoryItems, in: 5...2000, step: 5)
                    .labelsHidden()
            }
            .onChange(of: maxHistoryItems) { newValue in
                let clamped = min(2000, max(5, newValue))
                if clamped != newValue {
                    maxHistoryItems = clamped
                } else {
                    store.applyHistoryLimit()
                }
            }

            HStack(spacing: 8) {
                Text(L("menu.language"))
                    .font(.system(size: 12))
                Spacer()
                Picker("", selection: $appLanguage) {
                    Text(L("menu.lang_system")).tag("system")
                    Text("Tiếng Việt").tag("vi")
                    Text("English").tag("en")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 120)
            }

            Divider()

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("settings.clear_history"))
                        .font(.system(size: 12, weight: .medium))
                    Text(L("settings.clear_history_hint"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("settings.clear_history")) { showClearConfirm = true }
                    .controlSize(.small)
            }
        }
    }

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(L("settings.tab.shortcuts"))

            shortcutRow(L("shortcut.clipboard"), shortcut: $hotkeys.clipboardShortcut)
            shortcutRow(L("shortcut.screenshot"), shortcut: $hotkeys.screenshotShortcut)
            shortcutRow(L("shortcut.fullscreen"), shortcut: $hotkeys.fullscreenShortcut)
            shortcutRow(L("shortcut.temp_screenshot"), shortcut: $hotkeys.temporaryShortcut)

            Text(L("settings.shortcut_hint"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = hotkeys.registrationError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(L("shortcut.reset")) {
                hotkeys.resetDefaults()
            }
            .controlSize(.small)
        }
    }

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(L("settings.tab.permissions"))

            if !isInApplications || isTranslocated {
                locationCard
            }

            permissionCard(
                icon: "camera.viewfinder",
                title: L("settings.permission_screen"),
                detail: L("settings.screen_detail"),
                granted: screenGranted,
                action: { ScreenshotService.requestScreenPermission() },
                openSettings: { ScreenshotService.openScreenSettings() }
            )

            permissionCard(
                icon: "hand.raised",
                title: L("settings.permission_accessibility"),
                detail: L("settings.ax_detail"),
                granted: accessibilityGranted,
                action: { ClipboardManager.requestAccessibilityPermission() },
                openSettings: { ClipboardManager.openAccessibilitySettings() }
            )

            Text(L("settings.relaunch_note"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(L("settings.refresh")) {
                    refreshPermissions()
                }
                .controlSize(.small)

                Button(L("settings.open_data_folder")) {
                    NSWorkspace.shared.open(appSupportURL)
                }
                .controlSize(.small)
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var updatesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(L("settings.tab.updates"))

            Text(L("settings.update_note"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(L("settings.current_version"))
                    .font(.system(size: 12))
                Spacer()
                Text("v\(updater.currentVersion)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
            }

            Divider()

            if updater.hasUpdate, let version = updater.latestVersion {
                Button {
                    Task { await updater.downloadUpdate() }
                } label: {
                    Label(String(format: L("updater.download_version"), version),
                          systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(updater.isBusy)
            } else {
                HStack(spacing: 8) {
                    Button(L("menu.check_updates")) {
                        Task { await updater.checkForUpdates() }
                    }
                    .disabled(updater.isBusy)
                    .controlSize(.small)

                    if updater.isChecking {
                        ProgressView().controlSize(.small)
                    }

                    Spacer()

                    Button(L("updater.open_releases")) {
                        NSWorkspace.shared.open(updater.releasesPageURL)
                    }
                    .controlSize(.small)
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }

            if let message = updater.statusMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if updater.isDownloading || updater.isInstalling {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(updater.isInstalling ? L("updater.installing") : L("updater.downloading"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(L("settings.tab.about"))

            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("PinShot")
                        .font(.system(size: 14, weight: .semibold))
                    Text("v\(updater.currentVersion) · MIT")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Text(L("settings.app_description"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(L("settings.github")) {
                    NSWorkspace.shared.open(URL(string: "https://github.com/mquand/PinShot")!)
                }
                .controlSize(.small)

                Button(L("settings.website")) {
                    NSWorkspace.shared.open(URL(string: "https://mquand.github.io/PinShot/")!)
                }
                .controlSize(.small)

                Button(L("updater.open_releases")) {
                    NSWorkspace.shared.open(updater.releasesPageURL)
                }
                .controlSize(.small)
            }

            Divider()

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("settings.uninstall"))
                        .font(.system(size: 12, weight: .medium))
                    Text(L("settings.uninstall_detail"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(L("settings.uninstall")) {
                    showUninstallConfirm = true
                }
                .controlSize(.small)
                .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Components

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }

    private func shortcutRow(_ title: String, shortcut: Binding<KeyShortcut>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
            Spacer()
            ShortcutRecorderButton(shortcut: shortcut)
        }
    }

    private func permissionCard(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        action: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(granted ? Color.green : Color.orange)
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(granted ? L("settings.permission_granted") : L("settings.permission_missing"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(granted ? Color.green : Color.orange)
            }

            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !granted {
                HStack(spacing: 8) {
                    Button(L("panel.grant"), action: action)
                        .controlSize(.mini)
                    Button(L("menu.open_settings"), action: openSettings)
                        .controlSize(.mini)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(granted ? Color.green.opacity(0.07) : Color.orange.opacity(0.09))
        )
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Text(L("settings.install_warning_title"))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button(L("menu.open_applications")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                }
                .controlSize(.mini)
            }

            Text(isTranslocated ? L("menu.translocated_warning") : L("menu.not_in_applications"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(Bundle.main.bundlePath)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.09))
        )
    }

    // MARK: - Install helpers

    private func refreshPermissions() {
        screenGranted = ScreenshotService.hasScreenPermission()
        accessibilityGranted = ClipboardManager.hasAccessibilityPermission()
    }

    private var bundlePath: String { Bundle.main.bundlePath }
    private var isTranslocated: Bool { bundlePath.contains("/AppTranslocation/") }
    private var isInApplications: Bool { bundlePath.contains("/Applications/") }

    private var appSupportURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PinShot", isDirectory: true)
    }

    private func performUninstall() {
        try? SMAppService.mainApp.unregister()

        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        try? FileManager.default.removeItem(at: appSupportURL)

        // Trash last: while the bundle is running its files stay mapped, so do
        // it right before terminating.
        do {
            try FileManager.default.trashItem(
                at: URL(fileURLWithPath: bundlePath),
                resultingItemURL: nil
            )
        } catch {
            uninstallError = error.localizedDescription
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }
}
