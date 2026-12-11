import AppKit
import Combine
import SwiftUI

struct MenuBarContentView: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var screenshot: ScreenshotService
    @EnvironmentObject var updater: AppUpdater
    @EnvironmentObject var hotkeys: HotkeyManager

    let onOpenClipboardPanel: () -> Void
    let onOpenAnnotator: (HistoryItem) -> Void
    let onOpenSettings: (SettingsTab) -> Void

    @State private var screenGranted = false
    @State private var accessibilityGranted = false

    private let permissionTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            actionSection
            permissionSection
            errorSection
            recentSection
            updateSection
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 300)
        .onAppear {
            refreshPermissions()
            if updater.statusMessage == nil {
                Task { await updater.checkForUpdates() }
            }
        }
        .onReceive(permissionTimer) { _ in
            refreshPermissions()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 14, weight: .semibold))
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
        if !screenGranted {
            permissionChip(
                text: L("menu.screen_warning"),
                icon: "camera.viewfinder"
            )
        } else if !accessibilityGranted {
            permissionChip(
                text: L("menu.accessibility_warning"),
                icon: "hand.raised"
            )
        }
    }

    private func permissionChip(text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.orange)

            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button(L("menu.fix_permissions")) {
                NSApp.keyWindow?.close()
                onOpenSettings(.permissions)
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

    // MARK: - Updates

    private var updateSection: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                .disabled(updater.isBusy)
            }

            if updater.isDownloading || updater.isInstalling {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(updater.statusMessage ?? "")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if let message = updater.statusMessage, !updater.hasUpdate, !updater.isDownloading, !updater.isInstalling {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                NSApp.keyWindow?.close()
                onOpenSettings(.general)
            } label: {
                Label(L("menu.settings"), systemImage: "gearshape")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                Task { await updater.checkForUpdates() }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(updater.isChecking)
            .help(L("menu.check_updates"))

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
    }

    // MARK: - Helpers

    private func refreshPermissions() {
        screenGranted = ScreenshotService.hasScreenPermission()
        accessibilityGranted = ClipboardManager.hasAccessibilityPermission()
    }

    private func isPermissionError(_ error: ScreenshotError) -> Bool {
        if case .noPermission = error { return true }
        return false
    }

    private func startCapture(fullscreen: Bool) {
        // Keep the menu open when permission is missing so the warning chip and
        // the settings shortcut stay visible.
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
