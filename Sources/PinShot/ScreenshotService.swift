import AppKit
import CoreGraphics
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
    @Published var isCapturing = false
    @Published var lastError: ScreenshotError?

    private let store: HistoryStore
    private let clipboard: ClipboardManager
    var onOpenAnnotator: ((HistoryItem) -> Void)?
    var onShowPreview: ((NSImage, HistoryItem?) -> Void)?
    /// Temporary captures never enter history, so the annotator gets the
    /// image directly instead of a store-backed item.
    var onOpenTemporaryAnnotator: ((NSImage) -> Void)?

    init(store: HistoryStore, clipboard: ClipboardManager) {
        self.store = store
        self.clipboard = clipboard
    }

    private var shouldOpenAnnotator: Bool {
        UserDefaults.standard.object(forKey: "autoOpenAnnotator") as? Bool ?? true
    }

    static func hasScreenPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenPermission() {
        // Triggers the system prompt once; macOS finishes granting after a relaunch.
        _ = CGRequestScreenCaptureAccess()
    }

    static func openScreenSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    func captureInteractive(fullscreen: Bool = false, temporary: Bool = false) {
        guard !isCapturing else { return }
        guard Self.hasScreenPermission() else {
            lastError = .noPermission
            return
        }
        isCapturing = true
        lastError = nil

        // Hide PinShot's own windows (clipboard panel, settings, annotator,
        // preview) so they don't get pulled into the capture. They are
        // restored on the main queue once screencapture finishes.
        let hiddenWindows = NSApp.windows.filter(\.isVisible)
        for window in hiddenWindows {
            window.orderOut(nil)
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinshot-\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Give the window server a beat to actually remove the windows
            // before the screen contents are read.
            Thread.sleep(forTimeInterval: 0.15)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = fullscreen ? ["-x", tempURL.path] : ["-i", "-x", tempURL.path]

            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                DispatchQueue.main.async {
                    for window in hiddenWindows {
                        window.orderFront(nil)
                    }
                    self?.isCapturing = false
                    self?.lastError = .saveFailed(error)
                }
                return
            }

            let data = try? Data(contentsOf: tempURL)
            try? FileManager.default.removeItem(at: tempURL)

            DispatchQueue.main.async {
                for window in hiddenWindows {
                    window.orderFront(nil)
                }
                guard let self else { return }
                self.isCapturing = false

                // The user pressed Esc or cancelled the selection: no file is
                // produced and we should not report an error.
                guard process.terminationStatus == 0 else { return }
                guard let data, !data.isEmpty else {
                    self.lastError = .captureEmpty
                    return
                }
                guard let image = NSImage(data: data) else {
                    self.lastError = .captureFailed
                    return
                }

                self.clipboard.copyImageData(data)

                if temporary {
                    if self.shouldOpenAnnotator {
                        self.onOpenTemporaryAnnotator?(image)
                    } else {
                        self.onShowPreview?(image, nil)
                    }
                    return
                }

                guard let item = self.store.addImageData(data, isScreenshot: true) else {
                    self.lastError = .captureFailed
                    return
                }

                if self.shouldOpenAnnotator {
                    self.onOpenAnnotator?(item)
                } else {
                    self.onShowPreview?(image, item)
                }
            }
        }
    }

    func clearError() {
        lastError = nil
    }
}
