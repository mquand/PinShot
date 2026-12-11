import AppKit
import SwiftUI

@MainActor
final class ScreenshotPreviewController {
    private var panel: NSPanel?
    private var hideTimer: DispatchWorkItem?

    func show(image: NSImage, onAnnotate: @escaping () -> Void) {
        hide()

        let view = ScreenshotPreviewView(
            image: image,
            onAnnotate: { [weak self] in
                self?.hide()
                onAnnotate()
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let hosting = NSHostingController(rootView: view)
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = [.preferredContentSize]
        }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 320),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isFloatingPanel = true
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.contentViewController = hosting

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = p.frame.size
        p.setFrameOrigin(NSPoint(
            x: max(screen.minX + 12, screen.maxX - size.width - 16),
            y: max(screen.minY + 12, screen.minY + 16)
        ))
        p.orderFrontRegardless()
        panel = p

        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        hideTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    func hide() {
        hideTimer?.cancel()
        hideTimer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct ScreenshotPreviewView: View {
    let image: NSImage
    let onAnnotate: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "camera.viewfinder")
                    .foregroundStyle(.secondary)
                Text(L("preview.title"))
                    .font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 356, height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )

            HStack {
                Text(L("preview.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("preview.annotate"), action: onAnnotate)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}
