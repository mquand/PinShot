import SwiftUI

@main
struct PinShotApp: App {
    @StateObject private var store: HistoryStore
    @StateObject private var clipboard: ClipboardManager
    @StateObject private var screenshot: ScreenshotService
    @StateObject private var updater = AppUpdater()
    @StateObject private var hotkeys = HotkeyManager()

    private let panelController = ClipboardPanelController()
    private let annotatorController = AnnotatorWindowController()

    init() {
        let historyStore = HistoryStore()
        let clipboardMgr = ClipboardManager(store: historyStore)
        let screenshotSvc = ScreenshotService(store: historyStore, clipboard: clipboardMgr)
        _store = StateObject(wrappedValue: historyStore)
        _clipboard = StateObject(wrappedValue: clipboardMgr)
        _screenshot = StateObject(wrappedValue: screenshotSvc)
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
                }
            )
            .environmentObject(store)
            .environmentObject(clipboard)
            .environmentObject(screenshot)
            .environmentObject(updater)
            .environmentObject(hotkeys)
            .onAppear {
                bootstrapServices()
            }
        } label: {
            Image(systemName: "camera.viewfinder")
        }
        .menuBarExtraStyle(.window)
    }

    private func bootstrapServices() {
        struct Holder { static var started = false }
        guard !Holder.started else { return }
        Holder.started = true

        clipboard.startMonitoring()
        screenshot.onOpenAnnotator = { item in
            annotatorController.open(item: item, store: store, clipboard: clipboard)
        }

        hotkeys.start(
            onClipboard: {
                panelController.toggle(store: store, clipboard: clipboard) { item in
                    annotatorController.open(item: item, store: store, clipboard: clipboard)
                }
            },
            onScreenshot: {
                screenshot.captureInteractive(fullscreen: false)
            },
            onFullscreen: {
                screenshot.captureInteractive(fullscreen: true)
            }
        )
    }
}
