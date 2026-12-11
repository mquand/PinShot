import SwiftUI

@main
struct PinShotApp: App {
    @StateObject private var store: HistoryStore
    @StateObject private var clipboard: ClipboardManager
    @StateObject private var screenshot: ScreenshotService
    @StateObject private var updater: AppUpdater
    @StateObject private var hotkeys: HotkeyManager

    private let panelController = ClipboardPanelController()
    private let annotatorController = AnnotatorWindowController()
    private let previewController = ScreenshotPreviewController()
    private let settingsController = SettingsWindowController()

    init() {
        let historyStore = HistoryStore()
        let clipboardMgr = ClipboardManager(store: historyStore)
        let screenshotSvc = ScreenshotService(store: historyStore, clipboard: clipboardMgr)
        let hotkeyMgr = HotkeyManager()

        _store = StateObject(wrappedValue: historyStore)
        _clipboard = StateObject(wrappedValue: clipboardMgr)
        _screenshot = StateObject(wrappedValue: screenshotSvc)
        _updater = StateObject(wrappedValue: AppUpdater())
        _hotkeys = StateObject(wrappedValue: hotkeyMgr)

        // Start background services immediately instead of waiting for the
        // menu bar window to appear, otherwise hotkeys and clipboard
        // monitoring only work after the user opens the menu once.
        let annotator = annotatorController
        let panel = panelController
        let preview = previewController

        clipboardMgr.startMonitoring()

        screenshotSvc.onOpenAnnotator = { item in
            annotator.open(item: item, store: historyStore, clipboard: clipboardMgr)
        }
        screenshotSvc.onOpenTemporaryAnnotator = { image in
            annotator.openTemporary(image: image, store: historyStore, clipboard: clipboardMgr)
        }
        screenshotSvc.onShowPreview = { image, item in
            preview.show(image: image) {
                if let item {
                    annotator.open(item: item, store: historyStore, clipboard: clipboardMgr)
                } else {
                    // Temporary capture: re-open the previewed image directly.
                    annotator.openTemporary(image: image, store: historyStore, clipboard: clipboardMgr)
                }
            }
        }

        hotkeyMgr.start(
            onClipboard: {
                panel.toggle(store: historyStore, clipboard: clipboardMgr) { item in
                    annotator.open(item: item, store: historyStore, clipboard: clipboardMgr)
                }
            },
            onScreenshot: {
                screenshotSvc.captureInteractive(fullscreen: false)
            },
            onFullscreen: {
                screenshotSvc.captureInteractive(fullscreen: true)
            },
            onTemporary: {
                screenshotSvc.captureInteractive(fullscreen: false, temporary: true)
            }
        )
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                onOpenClipboardPanel: {
                    panelController.show(store: store, clipboard: clipboard) { item in
                        annotatorController.open(item: item, store: store, clipboard: clipboard)
                    }
                },
                onOpenAnnotator: { item in
                    annotatorController.open(item: item, store: store, clipboard: clipboard)
                },
                onOpenSettings: { tab in
                    settingsController.show(tab: tab) {
                        SettingsView()
                            .environmentObject(store)
                            .environmentObject(clipboard)
                            .environmentObject(screenshot)
                            .environmentObject(updater)
                            .environmentObject(hotkeys)
                            .environmentObject(settingsController.tabState)
                    }
                }
            )
            .environmentObject(store)
            .environmentObject(clipboard)
            .environmentObject(screenshot)
            .environmentObject(updater)
            .environmentObject(hotkeys)
        } label: {
            Image(systemName: "camera.viewfinder")
        }
        .menuBarExtraStyle(.window)
    }
}
