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
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Primary 1-Button Screenshot + Clipboard Trigger
            HStack(spacing: 8) {
                Button {
                    NSApp.keyWindow?.close()
                    screenshot.captureInteractive(fullscreen: false)
                } label: {
                    Label(L("menu.screenshot_region"), systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    NSApp.keyWindow?.close()
                    screenshot.captureInteractive(fullscreen: true)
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

            Divider()

            // Recent items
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

            Divider()

            Toggle(L("menu.auto_annotator"), isOn: $autoOpenAnnotator)
                .font(.caption)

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

            Toggle(L("menu.launch_at_login"), isOn: $launchAtLogin)
                .font(.caption)
                .onChange(of: launchAtLogin) { enabled in
                    if enabled {
                        try? SMAppService.mainApp.register()
                    } else {
                        try? SMAppService.mainApp.unregister()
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

            Divider()

            HStack {
                Button(L("menu.check_updates")) {
                    Task { await updater.checkForUpdates() }
                }
                .buttonStyle(.plain)
                .font(.caption)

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
            }
        }
        .padding(12)
        .frame(width: 300)
    }
}
