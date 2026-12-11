import SwiftUI

@main
struct PinShotApp: App {
    @StateObject private var store: HistoryStore
    @StateObject private var clipboard: ClipboardManager
    @StateObject private var screenshot: ScreenshotService
    @StateObject private var updater = AppUpdater()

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

        let handleKey: (NSEvent) -> Void = { event in
            let mods = event.modifierFlags.intersection([.option, .command, .shift, .control])
            // ⌥V (keyCode 9) -> Toggle Clipboard History Panel
            if event.keyCode == 9 && mods == [.option] {
                Task { @MainActor in
                    panelController.toggle(store: store, clipboard: clipboard) { item in
                        annotatorController.open(item: item, store: store, clipboard: clipboard)
                    }
                }
            }
            // ⌥⇧S (keyCode 1) -> 1-Button Screenshot
            if event.keyCode == 1 && mods == [.option, .shift] {
                Task { @MainActor in
                    screenshot.captureInteractive(fullscreen: false)
                }
            }
        }

        NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handleKey)
    }
}
