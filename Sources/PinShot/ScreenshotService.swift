import AppKit
import Foundation
import SwiftUI

@MainActor
final class ScreenshotService: ObservableObject {
    @AppStorage("autoOpenAnnotator") var autoOpenAnnotator = true
    @Published var isCapturing = false

    private let store: HistoryStore
    private let clipboard: ClipboardManager
    var onOpenAnnotator: ((HistoryItem) -> Void)?

    init(store: HistoryStore, clipboard: ClipboardManager) {
        self.store = store
        self.clipboard = clipboard
    }

    func captureInteractive(fullscreen: Bool = false) {
        guard !isCapturing else { return }
        isCapturing = true

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinshot-\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = fullscreen ? ["-x", tempURL.path] : ["-i", "-x", tempURL.path]

            try? process.run()
            process.waitUntilExit()

            let data = try? Data(contentsOf: tempURL)
            try? FileManager.default.removeItem(at: tempURL)

            DispatchQueue.main.async {
                guard let self else { return }
                self.isCapturing = false
                guard let data, !data.isEmpty,
                      let item = self.store.addImageData(data, isScreenshot: true) else {
                    return
                }
                self.clipboard.copyImageDataSuppressingHistory(data)
                if self.autoOpenAnnotator {
                    self.onOpenAnnotator?(item)
                }
            }
        }
    }
}
