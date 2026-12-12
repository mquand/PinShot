import AppKit
import Carbon
import SwiftUI

private let clipboardPanelWindowIdentifier = "PinShotClipboardPanel"

private final class ClipboardPanel: NSPanel {
    /// Returns nil when the key was handled by the panel, or the event to pass on.
    var keyHandler: ((NSEvent) -> NSEvent?)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) == nil {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ClipboardPanelController {
    private var panel: ClipboardPanel?
    private var resignObserver: NSObjectProtocol?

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
        clipboard.notice = nil

        let contentView = ClipboardPanelView(
            store: store,
            clipboard: clipboard,
            onClose: { [weak self] in self?.hide() },
            onAnnotate: { [weak self] item in
                self?.hide()
                onAnnotate(item)
            },
            setKeyHandler: { [weak self] handler in
                self?.panel?.keyHandler = handler
            }
        )

        if panel == nil {
            let p = ClipboardPanel(
                contentRect: NSRect(x: 0, y: 0, width: 450, height: 550),
                styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView, .resizable],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isFloatingPanel = true
            // Traffic lights render detached above the rounded card on this
            // chromeless-style panel — hide them. Esc / click-outside / picking
            // an item all close the panel instead.
            for btn in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                p.standardWindowButton(btn)?.isHidden = true
            }
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.minSize = NSSize(width: 400, height: 400)
            p.maxSize = NSSize(width: 800, height: 1000)
            p.identifier = NSUserInterfaceItemIdentifier(clipboardPanelWindowIdentifier)
            panel = p
        }

        guard let panel else { return }
        panel.contentViewController = NSHostingController(rootView: contentView)

        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: panel,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.hide()
                }
            }
        }

        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let w: CGFloat = 450, h: CGFloat = 550
        var x = mouse.x - w / 2
        var y = mouse.y - h + 24
        x = max(screenFrame.minX + 12, min(x, screenFrame.maxX - w - 12))
        y = max(screenFrame.minY + 12, min(y, screenFrame.maxY - h - 12))
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        panel.orderFrontRegardless()
        // Make the panel key so the search field and keyboard shortcuts work
        // without activating PinShot (the previously active app stays frontmost).
        panel.makeKey()
    }
}

// MARK: - Filter

private enum PanelFilter: String, CaseIterable {
    case all, text, image, files
}

private enum KeyDirection { case up, down }

// MARK: - Main panel view

struct ClipboardPanelView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var clipboard: ClipboardManager
    let onClose: () -> Void
    let onAnnotate: (HistoryItem) -> Void
    let setKeyHandler: (((NSEvent) -> NSEvent?)?) -> Void

    @State private var searchText = ""
    @State private var filter: PanelFilter = .all
    @State private var selectedIDs: [UUID] = []
    @State private var focusedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private var allFilteredSelected: Bool {
        !filteredItems.isEmpty && selectedIDs.count == filteredItems.count
    }

    var filteredItems: [HistoryItem] {
        let list = store.sortedItems.filter { item in
            switch filter {
            case .all:   break
            case .text:  if item.type != .text     { return false }
            case .image: if item.type != .image    { return false }
            case .files: if item.type != .fileURLs { return false }
            }
            guard !searchText.isEmpty else { return true }
            let query   = searchText.lowercased()
            let preview = item.singleLinePreview.lowercased()
            if preview.contains(query) { return true }
            var qi = query.startIndex
            for ch in preview {
                if qi < query.endIndex, ch == query[qi] { qi = query.index(after: qi) }
            }
            return qi == query.endIndex
        }
        return Array(list.prefix(100))
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView
            if !ClipboardManager.hasAccessibilityPermission() { accessibilityBanner }
            if let notice = clipboard.notice { noticeBanner(notice) }
            Divider()
            listOrEmpty
            if !selectedIDs.isEmpty { multiPasteBar }
        }
        .frame(minWidth: 400, idealWidth: 450, minHeight: 400, idealHeight: 550)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .modifier(PanelKeyboardHandler(
            onDown:  { moveSelection(direction: .down) },
            onUp:    { moveSelection(direction: .up) },
            onEnter: { pasteFocused() },
            onSpace: { if let id = focusedItemID { toggleSelection(id) } },
            onNumber: { quickPaste(index: $0) },
            onEscape: onClose,
            register: setKeyHandler
        ))
        .onAppear {
            focusedIndex = 0
        }
        .onChange(of: searchText) { _ in
            focusedIndex = 0
        }
        .onChange(of: filter) { _ in
            focusedIndex = 0
        }
        .onChange(of: filteredItems) { newItems in
            if focusedIndex >= newItems.count {
                focusedIndex = max(0, newItems.count - 1)
            }
        }
    }

    private var focusedItemID: UUID? {
        guard filteredItems.indices.contains(focusedIndex) else { return nil }
        return filteredItems[focusedIndex].id
    }

    // MARK: Sub-views

    private var headerView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 22, height: 22)
                    .overlay(
                        Image(systemName: "clipboard")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    )

                Text(L("panel.title"))
                    .font(.system(size: 13, weight: .semibold))

                Text("\(filteredItems.count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule().fill(Color.primary.opacity(0.07))
                    )

                Spacer()

                Button {
                    selectedIDs = allFilteredSelected ? [] : filteredItems.map(\.id)
                } label: {
                    Image(systemName: allFilteredSelected ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L(allFilteredSelected ? "panel.deselect_all" : "panel.select_all"))
                .disabled(filteredItems.isEmpty)

                Button {
                    selectedIDs.removeAll()
                    store.clearUnpinned()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("panel.clear_history"))
                .disabled(store.items.isEmpty)
            }
            TextField(L("panel.search_placeholder"), text: $searchText)
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .onAppear {
                    // Wait until the window is key, otherwise the field editor
                    // refuses focus and typing searches nothing.
                    DispatchQueue.main.async { isSearchFocused = true }
                }
            Picker("", selection: $filter) {
                Text(L("panel.filter.all")).tag(PanelFilter.all)
                Text(L("panel.filter.text")).tag(PanelFilter.text)
                Text(L("panel.filter.image")).tag(PanelFilter.image)
                Text(L("panel.filter.files")).tag(PanelFilter.files)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
        .padding(12)
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(L("panel.accessibility_hint")).font(.caption)
            Spacer()
            Button(L("menu.open_settings")) { ClipboardManager.openAccessibilitySettings() }
                .controlSize(.small)
            Button(L("panel.grant")) { ClipboardManager.requestAccessibilityPermission() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.yellow.opacity(0.12))
    }

    @ViewBuilder
    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.blue)
            Text(text).font(.caption)
            Spacer()
            Button {
                clipboard.notice = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.blue.opacity(0.1))
    }

    @ViewBuilder
    private var listOrEmpty: some View {
        if filteredItems.isEmpty {
            Spacer()
            Text(L("panel.empty")).foregroundStyle(.secondary).font(.subheadline)
            Spacer()
        } else {
            itemList
        }
    }

    private var itemList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                        ClipboardItemRow(
                            item: item,
                            index: index,
                            store: store,
                            isSelected: selectedIDs.contains(item.id),
                            isFocused: focusedIndex == index,
                            onToggleSelect: { toggleSelection(item.id) },
                            onPaste: { clipboard.pasteItem(item, onBeforePaste: onClose) },
                            onAnnotate: { onAnnotate(item) }
                        )
                        .id(item.id)
                        .onTapGesture { focusedIndex = index }
                    }
                }
                .padding(10)
            }
            .onChange(of: focusedIndex) { newIndex in
                guard filteredItems.indices.contains(newIndex) else { return }
                withAnimation { proxy.scrollTo(filteredItems[newIndex].id, anchor: .center) }
            }
        }
    }

    private var multiPasteBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button(L("panel.clear_selection")) { selectedIDs.removeAll() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    // Pinned items are protected from bulk deletes.
                    for item in filteredItems where selectedIDs.contains(item.id) && !item.isPinned {
                        store.delete(id: item.id)
                    }
                    selectedIDs.removeAll()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L("panel.delete_selected"))
                Button {
                    // Paste in the same order the user sees them, not selection order.
                    let chosen = filteredItems.filter { selectedIDs.contains($0.id) }
                    clipboard.pasteMultiple(chosen, onBeforePaste: onClose)
                } label: {
                    Label(String(format: L("panel.paste_selected"), selectedIDs.count),
                          systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: Helpers

    private func toggleSelection(_ id: UUID) {
        if let idx = selectedIDs.firstIndex(of: id) { selectedIDs.remove(at: idx) }
        else { selectedIDs.append(id) }
    }

    private func moveSelection(direction: KeyDirection) {
        guard !filteredItems.isEmpty else { return }
        let next = direction == .down
            ? min(focusedIndex + 1, filteredItems.count - 1)
            : max(focusedIndex - 1, 0)
        focusedIndex = next
    }

    private func pasteFocused() {
        guard let id = focusedItemID,
              let item = filteredItems.first(where: { $0.id == id }) else { return }
        clipboard.pasteItem(item, onBeforePaste: onClose)
    }

    private func quickPaste(index: Int) {
        guard index < filteredItems.count else { return }
        clipboard.pasteItem(filteredItems[index], onBeforePaste: onClose)
    }
}

// MARK: - Keyboard navigation (macOS 13 compatible)

/// Routes key events from the panel window into the view actions. Using the
/// panel's `sendEvent` avoids local event monitors, which would otherwise
/// pile up every time the panel is shown.
private struct PanelKeyboardHandler: ViewModifier {
    let onDown: () -> Void
    let onUp: () -> Void
    let onEnter: () -> Void
    let onSpace: () -> Void
    let onNumber: (Int) -> Void
    let onEscape: () -> Void
    let register: (((NSEvent) -> NSEvent?)?) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { register(handle) }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        let blockingModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockingModifiers).isEmpty else {
            return event
        }

        // Editable text (the search field) becomes the first responder.
        let isEditingText = NSApp.keyWindow?.firstResponder is NSTextView
        let key = Int(event.keyCode)

        if key == Int(kVK_DownArrow) {
            onDown()
            return nil
        }
        if key == Int(kVK_UpArrow) {
            onUp()
            return nil
        }
        if key == Int(kVK_Return) || key == Int(kVK_ANSI_KeypadEnter) {
            guard !event.isARepeat else { return nil }
            onEnter()
            return nil
        }
        if key == Int(kVK_Escape) {
            onEscape()
            return nil
        }

        // Printable keys must keep working while the user types a search query.
        guard !isEditingText else { return event }
        guard !event.modifierFlags.contains(.shift) else { return event }

        if key == Int(kVK_Space) {
            guard !event.isARepeat else { return nil }
            onSpace()
            return nil
        }

        let numberKeys = [
            Int(kVK_ANSI_1), Int(kVK_ANSI_2), Int(kVK_ANSI_3),
            Int(kVK_ANSI_4), Int(kVK_ANSI_5), Int(kVK_ANSI_6),
            Int(kVK_ANSI_7), Int(kVK_ANSI_8), Int(kVK_ANSI_9)
        ]
        if let index = numberKeys.firstIndex(of: key) {
            guard !event.isARepeat else { return nil }
            onNumber(index)
            return nil
        }

        return event
    }
}

// MARK: - Item row

private struct ClipboardItemRow: View {
    let item: HistoryItem
    let index: Int
    @ObservedObject var store: HistoryStore
    let isSelected: Bool
    let isFocused: Bool
    let onToggleSelect: () -> Void
    let onPaste: () -> Void
    let onAnnotate: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            numberBadge
            selectButton
            thumbnail
            labelStack
            actionButtons
        }
        .padding(8)
        .background(rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(focusBorder)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var numberBadge: some View {
        if index < 9 {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 16)
        }
    }

    private var selectButton: some View {
        Button(action: onToggleSelect) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var thumbnail: some View {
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

    private var labelStack: some View {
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
    }

    private var actionButtons: some View {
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
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var rowBackground: some ShapeStyle {
        if isFocused  { return AnyShapeStyle(Color.accentColor.opacity(0.15)) }
        if isSelected { return AnyShapeStyle(Color.primary.opacity(0.09)) }
        if isHovered  { return AnyShapeStyle(Color.primary.opacity(0.07)) }
        return AnyShapeStyle(Color.primary.opacity(0.035))
    }

    @ViewBuilder
    private var focusBorder: some View {
        if isFocused {
            RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2)
        }
    }
}
