import AppKit
import Foundation
import SwiftUI

enum ScreenshotError: LocalizedError {
    case noPermission
    case captureFailed
    case captureEmpty
    case saveFailed(Error)
    
    var errorDescription: String? {
        switch self {
        case .noPermission:
            return L("error.screenshot.permission")
        case .captureFailed:
            return L("error.screenshot.failed")
        case .captureEmpty:
            return L("error.screenshot.empty")
        case .saveFailed(let error):
            return L("error.screenshot.save") + ": \(error.localizedDescription)"
        }
    }
}

@MainActor
final class ScreenshotService: ObservableObject {
    @AppStorage("autoOpenAnnotator") var autoOpenAnnotator = true
    @Published var isCapturing = false
    @Published var lastError: ScreenshotError?
    @Published var lastScreenshot: (image: NSImage, item: HistoryItem, timestamp: Date)?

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
        lastError = nil

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinshot-\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = fullscreen ? ["-x", tempURL.path] : ["-i", "-x", tempURL.path]

            do {
                try process.run()
                process.waitUntilExit()
                
                guard process.terminationStatus == 0 else {
                    DispatchQueue.main.async {
                        self?.isCapturing = false
                        self?.lastError = .captureFailed
                    }
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                
                let data = try Data(contentsOf: tempURL)
                try FileManager.default.removeItem(at: tempURL)
                
                guard !data.isEmpty else {
                    DispatchQueue.main.async {
                        self?.isCapturing = false
                        self?.lastError = .captureEmpty
                    }
                    return
                }

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isCapturing = false
                    
                    guard let item = self.store.addImageData(data, isScreenshot: true),
                          let image = NSImage(data: data) else {
                        self.lastError = .captureFailed
                        return
                    }
                    
                    self.clipboard.copyImageDataSuppressingHistory(data)
                    
                    // Show preview
                    self.lastScreenshot = (image, item, Date())
                    
                    // Auto-hide preview after 5s if not interacted with
                    Task {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        if let last = self.lastScreenshot, 
                           Date().timeIntervalSince(last.timestamp) >= 5 {
                            self.lastScreenshot = nil
                        }
                    }
                    
                    if self.autoOpenAnnotator {
                        self.onOpenAnnotator?(item)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.isCapturing = false
                    self?.lastError = .saveFailed(error)
                }
                try? FileManager.default.removeItem(at: tempURL)
            }
        }
    }
    
    func dismissPreview() {
        lastScreenshot = nil
    }
}
