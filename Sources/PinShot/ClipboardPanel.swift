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
                contentRect: NSRect(x: 0, y: 0, width: 450, height: 550),
                styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView, .resizable],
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
            p.minSize = NSSize(width: 400, height: 400)
            p.maxSize = NSSize(width: 800, height: 1000)
            panel = p
        }

        guard let panel else { return }
        panel.contentViewController = NSHostingController(rootView: contentView)

        // Position near mouse cursor, clamped inside active screen
        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let w: CGFloat = 450
        let h: CGFloat = 550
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
    case files
}

struct ClipboardPanelView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var clipboard: ClipboardManager
    let onClose: () -> Void
    let onAnnotate: (HistoryItem) -> Void

    @State private var searchText = ""
    @State private var filter: PanelFilter = .all
    @State private var selectedIDs: [UUID] = []
    @FocusState private var focusedItemID: UUID?
    @FocusState private var isSearchFocused: Bool

    private var filteredItems: [HistoryItem] {
        let filtered = store.sortedItems.filter { item in
            switch filter {
            case .all: break
            case .text: if item.type != .text { return false }
            case .image: if item.type != .image { return false }
            case .files: if item.type != .fileURLs { return false }
            }
            if searchText.isEmpty { return true }
            
            // Fuzzy search
            let query = searchText.lowercased()
            let preview = item.singleLinePreview.lowercased()
            
            // Simple fuzzy: check if all characters in query appear in order
            if preview.contains(query) { return true }
            
            var queryIndex = query.startIndex
            for char in preview {
                if queryIndex < query.endIndex && char == query[queryIndex] {
                    queryIndex = query.index(after: queryIndex)
                }
            }
            return queryIndex == query.endIndex
        }
        
        // Limit to 100 for performance
        return Array(filtered.prefix(100))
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
                    .focused($isSearchFocused)
                    .onAppear { isSearchFocused = true }

                Picker("", selection: $filter) {
                    Text(L("panel.filter.all")).tag(PanelFilter.all)
                    Text(L("panel.filter.text")).tag(PanelFilter.text)
                    Text(L("panel.filter.image")).tag(PanelFilter.image)
                    Text("Files").tag(PanelFilter.files)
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
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                                ClipboardItemRow(
                                    item: item,
                                    index: index,
                                    store: store,
                                    isSelected: selectedIDs.contains(item.id),
                                    isFocused: focusedItemID == item.id,
                                    onToggleSelect: { toggleSelection(item.id) },
                                    onPaste: {
                                        clipboard.pasteItem(item, onBeforePaste: onClose)
                                    },
                                    onAnnotate: { onAnnotate(item) }
                                )
                                .id(item.id)
                                .onTapGesture {
                                    focusedItemID = item.id
                                }
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: focusedItemID) { newID in
                        if let newID {
                            withAnimation {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
                .onKeyPress(.downArrow) {
                    moveSelection(direction: .down)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    moveSelection(direction: .up)
                    return .handled
                }
                .onKeyPress(.return) {
                    pasteSelected()
                    return .handled
                }
                .onKeyPress(.space) {
                    if let focused = focusedItemID {
                        toggleSelection(focused)
                    }
                    return .handled
                }
                // Quick paste with numbers 1-9
                .onKeyPress(.one) { quickPaste(index: 0); return .handled }
                .onKeyPress(.two) { quickPaste(index: 1); return .handled }
                .onKeyPress(.three) { quickPaste(index: 2); return .handled }
                .onKeyPress(.four) { quickPaste(index: 3); return .handled }
                .onKeyPress(.five) { quickPaste(index: 4); return .handled }
                .onKeyPress(.six) { quickPaste(index: 5); return .handled }
                .onKeyPress(.seven) { quickPaste(index: 6); return .handled }
                .onKeyPress(.eight) { quickPaste(index: 7); return .handled }
                .onKeyPress(.nine) { quickPaste(index: 8); return .handled }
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
        .frame(minWidth: 400, idealWidth: 450, minHeight: 400, idealHeight: 550)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .onAppear {
            if !filteredItems.isEmpty {
                focusedItemID = filteredItems[0].id
            }
        }
    }

    private func toggleSelection(_ id: UUID) {
        if let idx = selectedIDs.firstIndex(of: id) {
            selectedIDs.remove(at: idx)
        } else {
            selectedIDs.append(id)
        }
    }
    
    private func moveSelection(direction: KeyDirection) {
        guard !filteredItems.isEmpty else { return }
        
        if focusedItemID == nil {
            focusedItemID = filteredItems[0].id
            return
        }
        
        guard let currentIndex = filteredItems.firstIndex(where: { $0.id == focusedItemID }) else {
            return
        }
        
        let newIndex: Int
        switch direction {
        case .down:
            newIndex = min(currentIndex + 1, filteredItems.count - 1)
        case .up:
            newIndex = max(currentIndex - 1, 0)
        }
        
        focusedItemID = filteredItems[newIndex].id
    }
    
    private func pasteSelected() {
        guard let focused = focusedItemID,
              let item = filteredItems.first(where: { $0.id == focused }) else {
            return
        }
        clipboard.pasteItem(item, onBeforePaste: onClose)
    }
    
    private func quickPaste(index: Int) {
        guard index < filteredItems.count else { return }
        let item = filteredItems[index]
        clipboard.pasteItem(item, onBeforePaste: onClose)
    }
}

private enum KeyDirection {
    case up, down
}

private struct ClipboardItemRow: View {
    let item: HistoryItem
    let index: Int
    @ObservedObject var store: HistoryStore
    let isSelected: Bool
    let isFocused: Bool
    let onToggleSelect: () -> Void
    let onPaste: () -> Void
    let onAnnotate: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // Number indicator for quick paste
            if index < 9 {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }
            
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
                        .frame(width: 56, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else if item.type == .fileURLs {
                    Image(systemName: "doc.on.doc")
                        .font(.title2)
                        .frame(width: 40, height: 36)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "doc.text")
                        .frame(width: 32, height: 32)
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
        .background(
            isFocused ? Color.accentColor.opacity(0.15) :
            isSelected ? Color.primary.opacity(0.09) :
            Color.primary.opacity(0.04)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            isFocused ? RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor, lineWidth: 2) : nil
        )
    }
}
