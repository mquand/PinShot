import AppKit
import ServiceManagement
import SwiftUI

struct MenuBarContentView: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var screenshot: ScreenshotService
    @EnvironmentObject var updater: AppUpdater
    @EnvironmentObject var hotkeys: HotkeyManager

    let onOpenClipboardPanel: () -> Void
    let onOpenAnnotator: (HistoryItem) -> Void

    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("autoOpenAnnotator") private var autoOpenAnnotator = true
    @AppStorage("maxHistoryItems") private var maxHistoryItems = 100
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            actionSection
            permissionSection
            Divider()
            recentSection
            Divider()
            preferencesSection
            Divider()
            updateSection
        }
        .padding(12)
        .frame(width: 300)
        .onAppear {
            if updater.statusMessage == nil {
                Task { await updater.checkForUpdates() }
            }
        }
    }

    // MARK: - Actions

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    startCapture(fullscreen: false)
                } label: {
                    Label(L("menu.screenshot_region"), systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    startCapture(fullscreen: true)
                } label: {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help(L("menu.screenshot_fullscreen"))
            }

            Button {
                NSApp.keyWindow?.close()
                onOpenClipboardPanel()
            } label: {
                HStack {
                    Label(L("menu.open_clipboard"), systemImage: "clipboard")
                    Spacer()
                    Text(hotkeys.clipboardShortcut.displayString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Permissions

    @ViewBuilder
    private var permissionSection: some View {
        if !ScreenshotService.hasScreenPermission() {
            permissionRow(
                text: L("menu.screen_warning"),
                action: { ScreenshotService.requestScreenPermission() },
                settings: { ScreenshotService.openScreenSettings() }
            )
        }

        if !ClipboardManager.hasAccessibilityPermission() {
            permissionRow(
                text: L("menu.accessibility_warning"),
                action: { ClipboardManager.requestAccessibilityPermission() },
                settings: { ClipboardManager.openAccessibilitySettings() }
            )
        }

        if let error = screenshot.lastError, !isPermissionError(error) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text(error.localizedDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button {
                    screenshot.clearError()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func permissionRow(
        text: String,
        action: @escaping () -> Void,
        settings: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button(L("panel.grant"), action: action)
                    .controlSize(.mini)
                Button(L("menu.open_settings"), action: settings)
                    .controlSize(.mini)
                Spacer()
                Text(L("menu.permission_restart"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("menu.recent"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !store.items.isEmpty {
                    Button(L("menu.clear_unpinned")) {
                        store.clearUnpinned()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            let recent = Array(store.sortedItems.prefix(5))
            if recent.isEmpty {
                Text(L("menu.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 4) {
                    ForEach(recent) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.type == .image ? "photo" : "doc.text")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item.singleLinePreview)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if item.type == .image {
                                Button {
                                    NSApp.keyWindow?.close()
                                    onOpenAnnotator(item)
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            NSApp.keyWindow?.close()
                            clipboard.pasteItem(item)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Preferences

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("menu.auto_annotator"), isOn: $autoOpenAnnotator)
                .font(.caption)

            shortcutsSection

            Toggle(L("menu.launch_at_login"), isOn: $launchAtLogin)
                .font(.caption)
                .onChange(of: launchAtLogin) { enabled in
                    if enabled {
                        try? SMAppService.mainApp.register()
                    } else {
                        try? SMAppService.mainApp.unregister()
                    }
                }

            HStack(spacing: 8) {
                Text(L("menu.max_items"))
                    .font(.caption)
                Spacer()
                TextField("", value: $maxHistoryItems, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 58)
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

            HStack {
                Text(L("menu.language"))
                    .font(.caption)
                Spacer()
                Picker("", selection: $appLanguage) {
                    Text(L("menu.lang_system")).tag("system")
                    Text("Tiếng Việt").tag("vi")
                    Text("English").tag("en")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 110)
            }
        }
    }

    private var shortcutsSection: some View {
        DisclosureGroup(L("menu.shortcuts")) {
            VStack(spacing: 6) {
                HStack {
                    Text(L("shortcut.clipboard"))
                        .font(.caption)
                    Spacer()
                    ShortcutRecorderButton(shortcut: $hotkeys.clipboardShortcut)
                }
                HStack {
                    Text(L("shortcut.screenshot"))
                        .font(.caption)
                    Spacer()
                    ShortcutRecorderButton(shortcut: $hotkeys.screenshotShortcut)
                }
                HStack {
                    Text(L("shortcut.fullscreen"))
                        .font(.caption)
                    Spacer()
                    ShortcutRecorderButton(shortcut: $hotkeys.fullscreenShortcut)
                }
                HStack {
                    Spacer()
                    Button(L("shortcut.reset")) {
                        hotkeys.resetDefaults()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        }
        .font(.caption)
    }

    // MARK: - Updates

    private var updateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(L("menu.check_updates")) {
                    Task { await updater.checkForUpdates() }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .disabled(updater.isChecking)

                Spacer()

                Text("v\(updater.currentVersion)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                Button(L("menu.quit")) {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.red)
            }

            if let msg = updater.statusMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            HStack(spacing: 8) {
                if updater.hasUpdate, let version = updater.latestVersion {
                    Button {
                        Task { await updater.downloadUpdate() }
                    } label: {
                        Label(String(format: L("updater.download_version"), version),
                              systemImage: "arrow.down.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(updater.isDownloading)
                }

                if updater.isDownloading {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                Button(L("updater.open_releases")) {
                    NSWorkspace.shared.open(updater.releasesPageURL)
                }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(.blue)
            }
        }
    }

    private func isPermissionError(_ error: ScreenshotError) -> Bool {
        if case .noPermission = error { return true }
        return false
    }

    private func startCapture(fullscreen: Bool) {
        // Keep the menu open when permission is missing so the warning row and
        // the Grant button stay visible.
        if ScreenshotService.hasScreenPermission() {
            NSApp.keyWindow?.close()
        }
        screenshot.captureInteractive(fullscreen: fullscreen)
    }
}
