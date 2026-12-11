import AppKit
import SwiftUI

@MainActor
final class ClipboardPanelController {
    private var panel: NSPanel?

    func toggle(
        store: HistoryStore,
        clipboard: ClipboardManager,
        onAnnotate: @escaping (HistoryItem) -> Void
    ) {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        show(store: store, clipboard: clipboard, onAnnotate: onAnnotate)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func show(
        store: HistoryStore,
        clipboard: ClipboardManager,
        onAnnotate: @escaping (HistoryItem) -> Void
    ) {
        let contentView = ClipboardPanelView(
            store: store,
            clipboard: clipboard,
            onClose: { [weak self] in self?.hide() },
            onAnnotate: { [weak self] item in
                self?.hide()
                onAnnotate(item)
            }
        )

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 480),
                styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isFloatingPanel = true
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            panel = p
        }

        guard let panel else { return }
        panel.contentViewController = NSHostingController(rootView: contentView)

        // Position near mouse cursor, clamped inside active screen
        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let w: CGFloat = 400
        let h: CGFloat = 480
        var x = mouse.x - w / 2
        var y = mouse.y - h + 24
        x = max(screenFrame.minX + 12, min(x, screenFrame.maxX - w - 12))
        y = max(screenFrame.minY + 12, min(y, screenFrame.maxY - h - 12))

        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        panel.orderFrontRegardless()
    }
}

private enum PanelFilter: String, CaseIterable {
    case all
    case text
    case image
}

struct ClipboardPanelView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var clipboard: ClipboardManager
    let onClose: () -> Void
    let onAnnotate: (HistoryItem) -> Void

    @State private var searchText = ""
    @State private var filter: PanelFilter = .all
    @State private var selectedIDs: [UUID] = []

    private var filteredItems: [HistoryItem] {
        store.sortedItems.filter { item in
            switch filter {
            case .all: break
            case .text: if item.type != .text { return false }
            case .image: if item.type != .image { return false }
            }
            if searchText.isEmpty { return true }
            if item.type == .text {
                return (item.text ?? "").localizedCaseInsensitiveContains(searchText)
            }
            return item.singleLinePreview.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header + Search
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "clipboard")
                        .foregroundStyle(.secondary)
                    Text(L("panel.title"))
                        .font(.headline)
                    Spacer()
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                }

                TextField(L("panel.search_placeholder"), text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Picker("", selection: $filter) {
                    Text(L("panel.filter.all")).tag(PanelFilter.all)
                    Text(L("panel.filter.text")).tag(PanelFilter.text)
                    Text(L("panel.filter.image")).tag(PanelFilter.image)
                }
                .pickerStyle(.segmented)
            }
            .padding(12)

            if !ClipboardManager.hasAccessibilityPermission() {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(L("panel.accessibility_hint"))
                        .font(.caption)
                    Spacer()
                    Button(L("panel.grant")) {
                        ClipboardManager.requestAccessibilityPermission()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.yellow.opacity(0.12))
            }

            Divider()

            if filteredItems.isEmpty {
                Spacer()
                Text(L("panel.empty"))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredItems) { item in
                            ClipboardItemRow(
                                item: item,
                                store: store,
                                isSelected: selectedIDs.contains(item.id),
                                onToggleSelect: { toggleSelection(item.id) },
                                onPaste: {
                                    clipboard.pasteItem(item, onBeforePaste: onClose)
                                },
                                onAnnotate: { onAnnotate(item) }
                            )
                        }
                    }
                    .padding(10)
                }
            }

            if !selectedIDs.isEmpty {
                Divider()
                HStack {
                    Button(L("panel.clear_selection")) {
                        selectedIDs.removeAll()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        let chosen = selectedIDs.compactMap { id in
                            store.items.first(where: { $0.id == id })
                        }
                        selectedIDs.removeAll()
                        clipboard.pasteMultiple(chosen, onBeforePaste: onClose)
                    } label: {
                        Label(String(format: L("panel.paste_selected"), selectedIDs.count), systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
        }
        .frame(width: 400, height: 480)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func toggleSelection(_ id: UUID) {
        if let idx = selectedIDs.firstIndex(of: id) {
            selectedIDs.remove(at: idx)
        } else {
            selectedIDs.append(id)
        }
    }
}

private struct ClipboardItemRow: View {
    let item: HistoryItem
    @ObservedObject var store: HistoryStore
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onPaste: () -> Void
    let onAnnotate: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            Group {
                if item.type == .image, let thumb = store.thumbnail(for: item) {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 46, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: "doc.text")
                        .frame(width: 28, height: 28)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.singleLinePreview)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.isPinned {
                    Text(L("panel.pinned"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onPaste)

            HStack(spacing: 4) {
                if item.type == .image {
                    Button(action: onAnnotate) {
                        Image(systemName: "pencil.tip.crop.circle")
                    }
                    .buttonStyle(.plain)
                    .help(L("panel.edit_image"))
                }

                Button {
                    store.togglePin(id: item.id)
                } label: {
                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                        .foregroundStyle(item.isPinned ? .orange : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    store.delete(id: item.id)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(isSelected ? 0.09 : 0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
