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
            header
            actionSection
            permissionSection
            errorSection
            recentSection
            preferencesSection
            shortcutsSection
            Divider()
            updateSection
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            if updater.statusMessage == nil {
                Task { await updater.checkForUpdates() }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("PinShot")
                    .font(.system(size: 13, weight: .semibold))
                Text("v\(updater.currentVersion)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if updater.hasUpdate, let version = updater.latestVersion {
                Text(version)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    .foregroundStyle(Color.accentColor)
                    .help(L("updater.download"))
            }
        }
    }

    // MARK: - Actions

    private var actionSection: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Button {
                    startCapture(fullscreen: false)
                } label: {
                    Label(L("menu.screenshot_region"), systemImage: "viewfinder")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    startCapture(fullscreen: true)
                } label: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help(L("menu.screenshot_fullscreen"))
            }

            Button {
                NSApp.keyWindow?.close()
                onOpenClipboardPanel()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 12))
                    Text(L("menu.open_clipboard"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(hotkeys.clipboardShortcut.displayString)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.primary.opacity(0.07))
                        )
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Permissions

    @ViewBuilder
    private var permissionSection: some View {
        if let warning = installWarning {
            installWarningChip(warning)
        }

        if !ScreenshotService.hasScreenPermission() || !ClipboardManager.hasAccessibilityPermission() {
            VStack(spacing: 5) {
                if !ScreenshotService.hasScreenPermission() {
                    permissionChip(
                        text: L("menu.screen_warning"),
                        action: { ScreenshotService.requestScreenPermission() },
                        settings: { ScreenshotService.openScreenSettings() }
                    )
                }
                if !ClipboardManager.hasAccessibilityPermission() {
                    permissionChip(
                        text: L("menu.accessibility_warning"),
                        action: { ClipboardManager.requestAccessibilityPermission() },
                        settings: { ClipboardManager.openAccessibilitySettings() }
                    )
                }
            }
        }
    }

    private var installWarning: String? {
        let path = Bundle.main.bundlePath
        if path.contains("/AppTranslocation/") {
            return L("menu.translocated_warning")
        }
        if !path.hasPrefix("/Applications/") {
            return L("menu.not_in_applications")
        }
        return nil
    }

    private func installWarningChip(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)

            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 4)

            Button(L("menu.open_applications")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            }
            .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.1))
        )
    }

    private func permissionChip(
        text: String,
        action: @escaping () -> Void,
        settings: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.yellow)

            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button(L("panel.grant"), action: action)
                .controlSize(.mini)

            Button(action: settings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L("menu.open_settings"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.yellow.opacity(0.1))
        )
    }

    @ViewBuilder
    private var errorSection: some View {
        if let error = screenshot.lastError, !isPermissionError(error) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.red)

                Text(error.localizedDescription)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer()

                Button {
                    screenshot.clearError()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.red.opacity(0.08))
            )
        }
    }

    // MARK: - Recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L("menu.recent"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if !store.items.isEmpty {
                    Button(L("menu.clear_unpinned")) {
                        store.clearUnpinned()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }

            let recent = Array(store.sortedItems.prefix(4))
            if recent.isEmpty {
                Text(L("menu.empty"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 2) {
                    ForEach(recent) { item in
                        RecentItemRow(
                            item: item,
                            store: store,
                            onPaste: {
                                NSApp.keyWindow?.close()
                                clipboard.pasteItem(item)
                            },
                            onAnnotate: {
                                NSApp.keyWindow?.close()
                                onOpenAnnotator(item)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Preferences

    private var preferencesSection: some View {
        DisclosureGroup(L("menu.preferences")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L("menu.auto_annotator"), isOn: $autoOpenAnnotator)
                    .font(.system(size: 11))

                HStack(spacing: 8) {
                    Text(L("menu.max_items"))
                        .font(.system(size: 11))
                    Spacer()
                    TextField("", value: $maxHistoryItems, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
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
                        .font(.system(size: 11))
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

                Toggle(L("menu.launch_at_login"), isOn: $launchAtLogin)
                    .font(.system(size: 11))
                    .onChange(of: launchAtLogin) { enabled in
                        if enabled {
                            try? SMAppService.mainApp.register()
                        } else {
                            try? SMAppService.mainApp.unregister()
                        }
                    }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 11))
    }

    private var shortcutsSection: some View {
        DisclosureGroup(L("menu.shortcuts")) {
            VStack(spacing: 6) {
                shortcutRow(L("shortcut.clipboard"), $hotkeys.clipboardShortcut)
                shortcutRow(L("shortcut.screenshot"), $hotkeys.screenshotShortcut)
                shortcutRow(L("shortcut.fullscreen"), $hotkeys.fullscreenShortcut)

                HStack {
                    Spacer()
                    Button(L("shortcut.reset")) {
                        hotkeys.resetDefaults()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 11))
    }

    private func shortcutRow(_ title: String, _ shortcut: Binding<KeyShortcut>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
            Spacer()
            ShortcutRecorderButton(shortcut: shortcut)
        }
    }

    // MARK: - Updates

    private var updateSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            if updater.hasUpdate, let version = updater.latestVersion {
                Button {
                    Task { await updater.downloadUpdate() }
                } label: {
                    Label(String(format: L("updater.download_version"), version),
                          systemImage: "arrow.down.circle")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(updater.isDownloading)
            }

            HStack(spacing: 6) {
                Button {
                    Task { await updater.checkForUpdates() }
                } label: {
                    Label(L("menu.check_updates"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(updater.isChecking)

                if updater.isChecking || updater.isDownloading {
                    ProgressView()
                        .controlSize(.mini)
                }

                Spacer()

                Button {
                    NSWorkspace.shared.open(updater.releasesPageURL)
                } label: {
                    Text(L("updater.open_releases"))
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red.opacity(0.85))
                .help(L("menu.quit"))
            }

            if let msg = updater.statusMessage {
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private func isPermissionError(_ error: ScreenshotError) -> Bool {
        if case .noPermission = error { return true }
        return false
    }

    private func startCapture(fullscreen: Bool) {
        // Keep the menu open when permission is missing so the warning chip and
        // the Grant button stay visible.
        if ScreenshotService.hasScreenPermission() {
            NSApp.keyWindow?.close()
        }
        screenshot.captureInteractive(fullscreen: fullscreen)
    }
}

// MARK: - Recent row

private struct RecentItemRow: View {
    let item: HistoryItem
    @ObservedObject var store: HistoryStore
    let onPaste: () -> Void
    let onAnnotate: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            thumbnail

            VStack(alignment: .leading, spacing: 1) {
                Text(item.singleLinePreview)
                    .font(.system(size: 11))
                    .lineLimit(1)
                if item.isPinned {
                    Text(L("panel.pinned"))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.orange)
                }
            }

            Spacer(minLength: 4)

            if item.type == .image {
                Button(action: onAnnotate) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0.35)
                .help(L("panel.edit_image"))
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.09 : 0.04))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onPaste)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if item.type == .image, let thumb = store.thumbnail(for: item) {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 30, height: 24)
                .overlay(
                    Image(systemName: item.type == .fileURLs ? "doc.on.doc" : "text.alignleft")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                )
        }
    }
}
