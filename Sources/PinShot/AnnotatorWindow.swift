import AppKit
import CoreImage
import SwiftUI

enum AnnotationTool: String, CaseIterable, Identifiable {
    case arrow
    case rect
    case circle
    case line
    case freehand
    case highlighter
    case text
    case pixelate
    case numbering
    case crop

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .circle: return "circle"
        case .line: return "line.diagonal"
        case .freehand: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .pixelate: return "eye.slash"
        case .numbering: return "number.circle"
        case .crop: return "crop"
        }
    }

    var labelKey: String {
        switch self {
        case .arrow: return "annotator.tool.arrow"
        case .rect: return "annotator.tool.rect"
        case .circle: return "annotator.tool.circle"
        case .line: return "annotator.tool.line"
        case .freehand: return "annotator.tool.freehand"
        case .highlighter: return "annotator.tool.highlighter"
        case .text: return "annotator.tool.text"
        case .pixelate: return "annotator.tool.blur"
        case .numbering: return "annotator.tool.number"
        case .crop: return "annotator.tool.crop"
        }
    }
}

struct AnnotationShape: Identifiable, Equatable {
    let id = UUID()
    let tool: AnnotationTool
    var points: [CGPoint] = []  // For freehand/highlighter
    var start: CGPoint // normalized 0...1
    var end: CGPoint   // normalized 0...1
    var color: CodableColor
    var lineWidth: CGFloat
    var text: String = ""
    var numberValue: Int = 0
    var fontSize: CGFloat = 16
    /// Rotation in radians around the shape's bounding-box center, in canvas
    /// pixel space (y-down, so positive = clockwise).
    var rotation: CGFloat = 0
}

struct CodableColor: Equatable {
    var r: CGFloat
    var g: CGFloat
    var b: CGFloat

    var nsColor: NSColor { NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0) }
    var swiftUIColor: Color { Color(nsColor: nsColor) }

    static let presets: [CodableColor] = [
        CodableColor(r: 0.96, g: 0.26, b: 0.21), // Red
        CodableColor(r: 0.98, g: 0.55, b: 0.14), // Orange
        CodableColor(r: 0.98, g: 0.80, b: 0.15), // Yellow
        CodableColor(r: 0.20, g: 0.78, b: 0.35), // Green
        CodableColor(r: 0.18, g: 0.56, b: 0.98), // Blue
        CodableColor(r: 0.58, g: 0.40, b: 0.74)  // Purple
    ]
}

/// Routes Esc through the standard cancelOperation path so the annotator
/// closes without needing a focusable SwiftUI button.
private final class AnnotatorNSWindow: NSWindow {
    var onCancel: (() -> Void)?
    static let deleteSelectionNotification = Notification.Name("PinShotDeleteSelection")
    override func cancelOperation(_ sender: Any?) {
        if let onCancel { onCancel() } else { super.cancelOperation(sender) }
    }
    override func keyDown(with event: NSEvent) {
        // 51 = delete (backspace), 117 = forward delete — remove the selected
        // annotation without needing the layer panel.
        if event.keyCode == 51 || event.keyCode == 117 {
            NotificationCenter.default.post(name: Self.deleteSelectionNotification, object: nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

@MainActor
final class AnnotatorWindowController {
    private var windows: [UUID: NSWindow] = [:]
    private var observers: [UUID: NSObjectProtocol] = [:]

    func open(item: HistoryItem, store: HistoryStore, clipboard: ClipboardManager) {
        guard let image = store.loadFullImage(for: item) else { return }
        present(item: item, image: image, store: store, clipboard: clipboard)
    }

    private func present(item: HistoryItem, image: NSImage, store: HistoryStore, clipboard: ClipboardManager) {
        if let existing = windows[item.id] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let imgSize = image.size
        let maxW: CGFloat = 980
        let maxH: CGFloat = 680
        let scale = min(1.0, min(maxW / max(1, imgSize.width), maxH / max(1, imgSize.height)))
        // Wide enough that the whole toolbar fits without scrolling; the
        // horizontal scroll remains as a fallback for smaller windows.
        let winW = max(860, imgSize.width * scale + 32)
        let winH = max(480, imgSize.height * scale + 120)

        let closeAction: () -> Void = { [weak self] in
            // Closing posts willCloseNotification, which cleans up the
            // stored window and observer.
            self?.windows[item.id]?.close()
        }
        let view = AnnotatorView(
            item: item,
            baseImage: image,
            store: store,
            clipboard: clipboard,
            initialSize: CGSize(width: winW, height: winH),
            onClose: closeAction
        )

        let hosting = NSHostingController(rootView: view)
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = []
        }

        let window = AnnotatorNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.onCancel = closeAction
        window.title = L("annotator.window_title")
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: winW, height: winH))
        window.minSize = NSSize(width: 720, height: 460)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        windows[item.id] = window

        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cleanup(itemID: item.id)
            }
        }
        observers[item.id] = token
    }

    func cleanup(itemID: UUID) {
        if let token = observers.removeValue(forKey: itemID) {
            NotificationCenter.default.removeObserver(token)
        }
        windows.removeValue(forKey: itemID)
    }
}

struct AnnotatorView: View {
    let item: HistoryItem
    let baseImage: NSImage
    /// Non-nil after a crop is applied; nil means show the original capture.
    @State private var displayImage: NSImage?
    @ObservedObject var store: HistoryStore
    @ObservedObject var clipboard: ClipboardManager
    let initialSize: CGSize
    let onClose: () -> Void

    @State private var selectedTool: AnnotationTool = .arrow
    @State private var selectedColor: CodableColor = CodableColor.presets[0]
    @State private var lineWidth: CGFloat = 4
    @State private var shapes: [AnnotationShape] = []
    @State private var undoStack: [CanvasSnapshot] = []
    @State private var redoStack: [CanvasSnapshot] = []
    @State private var activeShape: AnnotationShape?
    @State private var pendingTextPoint: CGPoint?
    @State private var textInput: String = ""
    @State private var copiedToast = false
    @State private var currentNumber = 1
    @State private var selectedShapeID: UUID?
    /// Extra shapes added via Option+click; `selectedShapeID` stays the
    /// primary (last clicked) shape used for resize/rotate/font controls.
    @State private var extraSelectedIDs: Set<UUID> = []
    /// Snapshots of every selected shape when a group move starts.
    @State private var otherMoveBases: [AnnotationShape] = []
    /// Start location of the drag that already toggled selection, so an
    /// Option+drag doesn't re-toggle on every onChanged event.
    @State private var handledSelectDragStart: CGPoint?
    @State private var fontSize: CGFloat = 16
    @State private var lastFontUndo = Date.distantPast
    @State private var resizingID: UUID?
    @State private var resizeBase: AnnotationShape?
    @State private var resizeFixed: CGPoint?
    @State private var resizeStart: CGPoint?
    @State private var resizeUndoPushed = false
    @State private var showLayerPanel = false
    @State private var saveToHistory = UserDefaults.standard.object(forKey: "annotatorSaveToHistory") as? Bool ?? true
    @State private var movingShapeID: UUID?
    @State private var moveBase: AnnotationShape?
    @State private var moveUndoPushed = false
    @State private var rotatingID: UUID?
    @State private var rotateCenter: CGPoint?
    @State private var rotateStartPointer: CGPoint?
    @State private var rotateStartAngle: CGFloat = 0
    @State private var rotateUndoPushed = false

    private var currentImage: NSImage { displayImage ?? baseImage }

    private func isShapeSelected(_ id: UUID) -> Bool {
        id == selectedShapeID || extraSelectedIDs.contains(id)
    }

    private var selectedCount: Int {
        (selectedShapeID == nil ? 0 : 1) + extraSelectedIDs.count
    }

    private var selectedIDSet: Set<UUID> {
        var s = extraSelectedIDs
        if let p = selectedShapeID { s.insert(p) }
        return s
    }

    /// Option+click toggles a shape in/out of the multi-selection.
    private func toggleShapeSelection(_ id: UUID) {
        if id == selectedShapeID {
            if let next = extraSelectedIDs.first {
                extraSelectedIDs.remove(next)
                selectedShapeID = next
            } else {
                selectedShapeID = nil
            }
        } else if extraSelectedIDs.contains(id) {
            extraSelectedIDs.remove(id)
        } else {
            extraSelectedIDs.insert(id)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                Divider()
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    GeometryReader { geo in
                        let fitted = fittedRect(for: currentImage.size, in: geo.size)
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: currentImage)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: fitted.width, height: fitted.height)

                            Canvas { context, size in
                                for shape in shapes + (activeShape.map { [$0] } ?? []) {
                                    drawShape(shape, in: &context, size: size)
                                }
                                // Selection frame for every selected shape.
                                for sel in shapes where isShapeSelected(sel.id) {
                                    guard let quad = selectionQuad(of: sel, in: size) else { continue }
                                    var frame = Path()
                                    frame.move(to: quad[0])
                                    frame.addLine(to: quad[1])
                                    frame.addLine(to: quad[2])
                                    frame.addLine(to: quad[3])
                                    frame.closeSubpath()
                                    context.stroke(frame, with: .color(.white),
                                                   style: StrokeStyle(lineWidth: 3))
                                    context.stroke(frame, with: .color(Color.accentColor),
                                                   lineWidth: 1.5)
                                }
                                // Resize handles and rotate knob only make
                                // sense for a single selected shape.
                                if selectedCount == 1,
                                   let sel = shapes.first(where: { $0.id == selectedShapeID }),
                                   let quad = selectionQuad(of: sel, in: size) {
                                    let hs: CGFloat = 9
                                    for corner in quad {
                                        let hr = CGRect(x: corner.x - hs / 2, y: corner.y - hs / 2,
                                                        width: hs, height: hs)
                                        context.fill(Path(hr), with: .color(.white))
                                        context.stroke(Path(hr), with: .color(Color.accentColor),
                                                       lineWidth: 1.5)
                                    }
                                    if let knob = rotateKnobCenter(of: sel, in: size) {
                                        let topMid = CGPoint(x: (quad[0].x + quad[1].x) / 2,
                                                             y: (quad[0].y + quad[1].y) / 2)
                                        var stem = Path()
                                        stem.move(to: topMid)
                                        stem.addLine(to: knob)
                                        context.stroke(stem, with: .color(Color.accentColor),
                                                       style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                                        let kr: CGFloat = 7
                                        let knobRect = CGRect(x: knob.x - kr, y: knob.y - kr,
                                                              width: kr * 2, height: kr * 2)
                                        context.fill(Path(ellipseIn: knobRect), with: .color(.white))
                                        context.stroke(Path(ellipseIn: knobRect),
                                                       with: .color(Color.accentColor), lineWidth: 1.5)
                                    }
                                }
                            }
                            .frame(width: fitted.width, height: fitted.height)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        handleDragChanged(value, in: fitted.size)
                                    }
                                    .onEnded { value in
                                        handleDragEnded(value, in: fitted.size)
                                    }
                            )
                        }
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                    .padding(16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                actionBar
            }
            
            if showLayerPanel {
                Divider()
                LayerPanel(
                    shapes: $shapes,
                    selectedIDs: selectedIDSet,
                    onSelect: { id in
                        selectedShapeID = id
                        extraSelectedIDs = []
                    },
                    onDelete: { id in
                        pushUndo()
                        shapes.removeAll { $0.id == id }
                        if selectedShapeID == id {
                            selectedShapeID = nil
                            extraSelectedIDs = []
                        } else {
                            extraSelectedIDs.remove(id)
                        }
                    },
                    onReorder: { from, to in
                        pushUndo()
                        shapes.move(fromOffsets: from, toOffset: to)
                    }
                )
                .frame(width: 220)
            }
        }
        .frame(minWidth: 640, idealWidth: initialSize.width, minHeight: 460, idealHeight: initialSize.height)
        .onReceive(NotificationCenter.default.publisher(
            for: AnnotatorNSWindow.deleteSelectionNotification)) { _ in
            deleteSelectedShape()
        }
        .sheet(isPresented: Binding(
            get: { pendingTextPoint != nil },
            set: { if !$0 { pendingTextPoint = nil } }
        )) {
            VStack(spacing: 12) {
                Text(L("annotator.text_prompt"))
                    .font(.headline)
                TextField(L("annotator.text_placeholder"), text: $textInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                    .onSubmit { commitText() }
                HStack {
                    Button(L("common.cancel")) { pendingTextPoint = nil }
                    Spacer()
                    Button(L("common.add")) { commitText() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
        }
    }
    
    /// Font-size slider is relevant when the text/numbering tool is active or
    /// a text-like shape is selected.
    private var showsFontSizeControl: Bool {
        if selectedTool == .text || selectedTool == .numbering { return true }
        guard let sel = shapes.first(where: { $0.id == selectedShapeID }) else { return false }
        return sel.tool == .text || sel.tool == .numbering
    }

    /// Reads/writes the font size of the selected text-like shape when there
    /// is one; otherwise edits the size used for the next text/numbering.
    private var fontSizeBinding: Binding<CGFloat> {
        Binding(
            get: {
                if let sel = shapes.first(where: { $0.id == selectedShapeID }),
                   sel.tool == .text || sel.tool == .numbering {
                    return sel.fontSize
                }
                return fontSize
            },
            set: { newValue in
                fontSize = newValue
                guard let sel = shapes.first(where: { $0.id == selectedShapeID }),
                      sel.tool == .text || sel.tool == .numbering,
                      let idx = shapes.firstIndex(where: { $0.id == sel.id }) else { return }
                // Slider drags fire many updates — snapshot at most once per
                // 0.4s so undo steps stay meaningful.
                let now = Date()
                if now.timeIntervalSince(lastFontUndo) > 0.4 {
                    pushUndo()
                    lastFontUndo = now
                }
                shapes[idx].fontSize = newValue
            }
        )
    }

    private func handleDragChanged(_ value: DragGesture.Value, in size: CGSize) {
        let s = normalize(value.startLocation, in: size)
        let e = normalize(value.location, in: size)

        // A shape is being rotated via the knob above the selection frame.
        if let id = rotatingID, let c = rotateCenter,
           let startPointer = rotateStartPointer {
            if !rotateUndoPushed {
                pushUndo()
                rotateUndoPushed = true
            }
            let a0 = atan2(startPointer.y - c.y, startPointer.x - c.x)
            let a1 = atan2(value.location.y - c.y, value.location.x - c.x)
            var angle = rotateStartAngle + (a1 - a0)
            // Snap to right angles when close.
            let snapped = (angle / (.pi / 2)).rounded() * (.pi / 2)
            if abs(angle - snapped) < 0.06 { angle = snapped }
            // Wrap into [-π, π].
            while angle > .pi { angle -= 2 * .pi }
            while angle < -.pi { angle += 2 * .pi }
            if let idx = shapes.firstIndex(where: { $0.id == id }) {
                shapes[idx].rotation = angle
            }
            return
        }

        // A shape is being resized via a corner handle.
        if let base = resizeBase, let id = resizingID,
           let fixed = resizeFixed, let start = resizeStart {
            if !resizeUndoPushed {
                pushUndo()
                resizeUndoPushed = true
            }
            // Convert the pointer into the shape's unrotated local space so
            // scaling works along the shape's own axes.
            let cur = toLocalNorm(e, shape: base, in: size)
            if let idx = shapes.firstIndex(where: { $0.id == id }) {
                if base.tool == .text || base.tool == .numbering {
                    // Dragging a text-like shape's handle scales its font size.
                    let d0 = hypot(start.x - fixed.x, start.y - fixed.y)
                    let d1 = hypot(cur.x - fixed.x, cur.y - fixed.y)
                    if d0 > 0.001 {
                        shapes[idx].fontSize = min(200, max(8, base.fontSize * d1 / d0))
                    }
                } else {
                    // Per-axis scale away from the fixed (opposite) corner.
                    let sx = abs(start.x - fixed.x) > 0.0001
                        ? (cur.x - fixed.x) / (start.x - fixed.x) : 1
                    let sy = abs(start.y - fixed.y) > 0.0001
                        ? (cur.y - fixed.y) / (start.y - fixed.y) : 1
                    func xform(_ p: CGPoint) -> CGPoint {
                        CGPoint(x: fixed.x + (p.x - fixed.x) * sx,
                                y: fixed.y + (p.y - fixed.y) * sy)
                    }
                    shapes[idx].start = xform(base.start)
                    shapes[idx].end = xform(base.end)
                    shapes[idx].points = base.points.map(xform)
                }
            }
            return
        }

        // Pressing the rotate knob or a corner handle of the selected shape
        // starts a rotate/resize. Checked before the move hit-test so the
        // handles win over the shape body.
        if activeShape == nil, movingShapeID == nil, rotatingID == nil,
           resizingID == nil, extraSelectedIDs.isEmpty,
           let sel = shapes.first(where: { $0.id == selectedShapeID }),
           let quad = selectionQuad(of: sel, in: size) {
            if let knob = rotateKnobCenter(of: sel, in: size),
               hypot(value.startLocation.x - knob.x, value.startLocation.y - knob.y) <= 10 {
                rotatingID = sel.id
                rotateCenter = rotationCenter(of: sel, in: size)
                rotateStartPointer = value.startLocation
                rotateStartAngle = sel.rotation
                rotateUndoPushed = false
                return
            }
            for (i, c) in quad.enumerated()
            where hypot(value.startLocation.x - c.x, value.startLocation.y - c.y) <= 10 {
                // Opposite corner of the unrotated bounds, in local (stored)
                // normalized coordinates.
                let corners = [
                    CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
                    CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)
                ]
                let bb = boundingRect(of: sel, in: size)!
                let localCorners = corners.map { n -> CGPoint in
                    // Map unit-corner to the shape's actual bounds.
                    let bx = bb.minX + n.x * bb.width
                    let by = bb.minY + n.y * bb.height
                    return toLocalNorm(CGPoint(x: bx / size.width, y: by / size.height),
                                       shape: sel, in: size)
                }
                let opposite = localCorners[(i + 2) % 4]
                resizingID = sel.id
                resizeBase = sel
                resizeFixed = opposite
                resizeStart = toLocalNorm(s, shape: sel, in: size)
                resizeUndoPushed = false
                return
            }
        }

        // A shape is being moved: translate a snapshot of it by the drag delta.
        if let base = moveBase, let id = movingShapeID {
            if !moveUndoPushed {
                pushUndo()
                moveUndoPushed = true
            }
            let dx = e.x - s.x
            let dy = e.y - s.y
            var moved = base
            moved.start.x += dx
            moved.start.y += dy
            moved.end.x += dx
            moved.end.y += dy
            moved.points = base.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            if let idx = shapes.firstIndex(where: { $0.id == id }) {
                shapes[idx] = moved
            }
            // Other shapes in a multi-selection move by the same delta.
            for other in otherMoveBases {
                var m = other
                m.start.x += dx
                m.start.y += dy
                m.end.x += dx
                m.end.y += dy
                m.points = other.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
                if let idx = shapes.firstIndex(where: { $0.id == other.id }) {
                    shapes[idx] = m
                }
            }
            return
        }

        // Starting a drag on an existing shape selects and moves it instead
        // of drawing a new one. Crop always starts a fresh rect.
        if activeShape == nil, selectedTool != .crop,
           let hit = hitTest(value.startLocation, in: size),
           let original = shapes.first(where: { $0.id == hit }) {
            let optionHeld = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
            if optionHeld {
                // Option+click toggles selection membership; drag does nothing.
                if handledSelectDragStart != value.startLocation {
                    handledSelectDragStart = value.startLocation
                    toggleShapeSelection(hit)
                }
                return
            }
            if isShapeSelected(hit) {
                // Grabbed a member of the selection: move the whole group.
                moveBase = original
                movingShapeID = hit
                otherMoveBases = shapes.filter {
                    isShapeSelected($0.id) && $0.id != hit
                }
                return
            }
            selectedShapeID = hit
            extraSelectedIDs = []
            moveBase = original
            movingShapeID = hit
            otherMoveBases = []
            return
        }

        // Pressing inside a selected shape's frame (but missing its hit
        // area, e.g. the empty corner of a bounding box) still moves the
        // selection — otherwise the drag would draw a new shape.
        if activeShape == nil, selectedTool != .crop {
            for sel in shapes where isShapeSelected(sel.id) {
                if let quad = selectionQuad(of: sel, in: size),
                   pointInQuad(value.startLocation, quad: quad) {
                    moveBase = sel
                    movingShapeID = sel.id
                    otherMoveBases = shapes.filter {
                        isShapeSelected($0.id) && $0.id != sel.id
                    }
                    return
                }
            }
        }

        if selectedTool == .text || selectedTool == .numbering {
            // Dragging on empty canvas deselects the current shape.
            selectedShapeID = nil
            extraSelectedIDs = []
            return
        }

        // Same for drawing tools: a drag that missed every shape starts a new
        // annotation, so drop the previous selection.
        selectedShapeID = nil
        extraSelectedIDs = []

        if selectedTool == .freehand || selectedTool == .highlighter {
            if activeShape == nil {
                activeShape = AnnotationShape(
                    tool: selectedTool,
                    points: [s],
                    start: s,
                    end: e,
                    color: selectedColor,
                    lineWidth: selectedTool == .freehand ? lineWidth : lineWidth * 3
                )
            } else {
                activeShape?.points.append(e)
                activeShape?.end = e
            }
        } else {
            activeShape = AnnotationShape(
                tool: selectedTool,
                points: [],
                start: s,
                end: e,
                color: selectedColor,
                lineWidth: lineWidth
            )
        }
    }
    
    private func handleDragEnded(_ value: DragGesture.Value, in size: CGSize) {
        if rotatingID != nil {
            rotatingID = nil
            rotateCenter = nil
            rotateStartPointer = nil
            rotateUndoPushed = false
            return
        }
        if resizingID != nil {
            resizingID = nil
            resizeBase = nil
            resizeFixed = nil
            resizeStart = nil
            resizeUndoPushed = false
            return
        }
        if movingShapeID != nil {
            movingShapeID = nil
            moveBase = nil
            otherMoveBases = []
            moveUndoPushed = false
            handledSelectDragStart = nil
            return
        }
        // A pure Option+click selection toggle: swallow the drag end so it
        // doesn't fall through to text prompt or drawing a new shape.
        if handledSelectDragStart != nil {
            handledSelectDragStart = nil
            return
        }

        if selectedTool == .text {
            pendingTextPoint = normalize(value.location, in: size)
            textInput = ""
            return
        }
        
        if selectedTool == .numbering {
            let pt = normalize(value.location, in: size)
            pushUndo()
            shapes.append(AnnotationShape(
                tool: .numbering,
                points: [],
                start: pt,
                end: pt,
                color: selectedColor,
                lineWidth: lineWidth,
                text: "",
                numberValue: currentNumber,
                fontSize: fontSize
            ))
            currentNumber += 1
            activeShape = nil
            return
        }
        
        if let finished = activeShape {
            if selectedTool == .crop {
                applyCrop(finished)
            } else if selectedTool == .freehand || selectedTool == .highlighter {
                if finished.points.count > 2 {
                    pushUndo()
                    shapes.append(finished)
                }
            } else {
                let dx = abs(finished.end.x - finished.start.x)
                let dy = abs(finished.end.y - finished.start.y)
                if dx > 0.005 || dy > 0.005 {
                    pushUndo()
                    shapes.append(finished)
                }
            }
        }
        activeShape = nil
    }

    private var toolbar: some View {
        // Editing tools in one scrollable row on top; action buttons live in
        // the bottom bar so they are always visible at any window width.
        editingControls
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
    }

    private var editingControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(AnnotationTool.allCases) { tool in
                    if selectedTool == tool {
                        Button {
                            selectedTool = tool
                        } label: {
                            Image(systemName: tool.systemImage)
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.borderedProminent)
                        .help(L(tool.labelKey))
                    } else {
                        Button {
                            selectedTool = tool
                        } label: {
                            Image(systemName: tool.systemImage)
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .tint(.secondary)
                        .help(L(tool.labelKey))
                    }
                }

                Divider().frame(height: 20)

            ForEach(Array(CodableColor.presets.enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(color.swiftUIColor)
                    .frame(width: 16, height: 16)
                    .overlay(
                        Circle()
                            .stroke(Color.primary, lineWidth: selectedColor == color ? 2 : 0)
                            .padding(-2)
                    )
                    .onTapGesture { selectedColor = color }
            }

            Divider().frame(height: 20)
            
            // Line width slider
            HStack(spacing: 4) {
                Image(systemName: "line.diagonal")
                    .font(.caption2)
                Slider(value: $lineWidth, in: 2...12)
                    .frame(width: 60)
            }

            if showsFontSizeControl {
                HStack(spacing: 4) {
                    Image(systemName: "textformat.size")
                        .font(.caption2)
                    Slider(value: fontSizeBinding, in: 10...64)
                        .frame(width: 60)
                }
            }

            Divider().frame(height: 20)

            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(undoStack.isEmpty)
            .help(L("annotator.undo"))

            Button {
                redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(redoStack.isEmpty)
            .help(L("annotator.redo"))

            Button {
                showLayerPanel.toggle()
            } label: {
                Image(systemName: "square.stack.3d.up")
            }
            .buttonStyle(.bordered)
            .tint(showLayerPanel ? .accentColor : .secondary)
            .help(L("annotator.layers"))

            }
        }
    }

    private var actionBar: some View {
        HStack {
            if copiedToast {
                Text(L("annotator.copied"))
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            Spacer()

            Toggle(L("annotator.save_to_history"), isOn: $saveToHistory)
                .toggleStyle(.checkbox)
                .controlSize(.small)

            Button(L("annotator.save_as")) {
                saveAs()
            }
            .fixedSize()

            Button(L("annotator.copy_done")) {
                copyAndSaveInHistory()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func deleteSelectedShape() {
        let ids = selectedIDSet
        guard !ids.isEmpty else { return }
        pushUndo()
        shapes.removeAll { ids.contains($0.id) }
        selectedShapeID = nil
        extraSelectedIDs = []
    }

    private func commitText() {
        guard let pt = pendingTextPoint else { return }
        let trimmed = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            pushUndo()
            shapes.append(AnnotationShape(
                tool: .text,
                start: pt,
                end: pt,
                color: selectedColor,
                lineWidth: lineWidth,
                text: trimmed,
                fontSize: fontSize
            ))
        }
        pendingTextPoint = nil
    }

    private func fittedRect(for imageSize: CGSize, in container: CGSize) -> CGRect {
        let scale = min(container.width / max(1, imageSize.width),
                        container.height / max(1, imageSize.height))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: 0, y: 0, width: w, height: h)
    }

    private func normalize(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(1, max(0, pt.x / max(1, size.width))),
            y: min(1, max(0, pt.y / max(1, size.height)))
        )
    }

    // MARK: - Undo / Redo (snapshot history)

    /// Every mutating action (draw, move, delete, reorder, text, crop) pushes
    /// the pre-change canvas state so undo/redo is strictly chronological.
    private struct CanvasSnapshot {
        var shapes: [AnnotationShape]
        var image: NSImage?
    }

    private func pushUndo() {
        undoStack.append(CanvasSnapshot(shapes: shapes, image: displayImage))
        if undoStack.count > 50 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(CanvasSnapshot(shapes: shapes, image: displayImage))
        shapes = prev.shapes
        displayImage = prev.image
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(CanvasSnapshot(shapes: shapes, image: displayImage))
        shapes = next.shapes
        displayImage = next.image
    }

    // MARK: - Shape selection & moving

    private func toCanvasPoint(_ norm: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: norm.x * size.width, y: norm.y * size.height)
    }

    private func rectOf(_ shape: AnnotationShape, in size: CGSize) -> CGRect {
        let p1 = toCanvasPoint(shape.start, in: size)
        let p2 = toCanvasPoint(shape.end, in: size)
        return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                      width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    private func boundingRect(of shape: AnnotationShape, in size: CGSize) -> CGRect? {
        // Text-like shapes get a real box estimated from the font size so the
        // selection frame and resize handles match what's on screen.
        if shape.tool == .text || shape.tool == .numbering {
            let label = shape.tool == .text ? shape.text : "\(shape.numberValue)"
            let textW = CGFloat(max(label.count, 1)) * shape.fontSize * 0.55
            let halfW = (textW / 2 + shape.fontSize * 0.4 + 8) / size.width
            let halfH = (shape.fontSize * 0.75 + 8) / size.height
            let c = shape.start
            return CGRect(x: (c.x - halfW) * size.width,
                          y: (c.y - halfH) * size.height,
                          width: halfW * 2 * size.width,
                          height: halfH * 2 * size.height)
        }
        var xs = [shape.start.x, shape.end.x]
        var ys = [shape.start.y, shape.end.y]
        for p in shape.points { xs.append(p.x); ys.append(p.y) }
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        // Pad so point-like shapes (text, numbering) still get a visible frame.
        let pad: CGFloat = 0.015
        return CGRect(x: (minX - pad) * size.width,
                      y: (minY - pad) * size.height,
                      width: (maxX - minX + 2 * pad) * size.width,
                      height: (maxY - minY + 2 * pad) * size.height)
    }

    // MARK: - Rotation helpers

    /// Rotates a canvas-space point around `center` by `angle` radians.
    /// Canvas y-axis points down, so positive angles turn clockwise.
    private func rotatePoint(_ p: CGPoint, around center: CGPoint, by angle: CGFloat) -> CGPoint {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(angle), s = sin(angle)
        return CGPoint(x: center.x + dx * c - dy * s,
                       y: center.y + dx * s + dy * c)
    }

    /// Center of the shape's unrotated bounds, in canvas pixels.
    private func rotationCenter(of shape: AnnotationShape, in size: CGSize) -> CGPoint? {
        guard let bb = boundingRect(of: shape, in: size) else { return nil }
        return CGPoint(x: bb.midX, y: bb.midY)
    }

    /// The four corners of the selection frame in canvas pixels, rotated by
    /// the shape's angle. Order: TL, TR, BR, BL of the unrotated bounds.
    private func selectionQuad(of shape: AnnotationShape, in size: CGSize) -> [CGPoint]? {
        guard let bb = boundingRect(of: shape, in: size),
              let c = rotationCenter(of: shape, in: size) else { return nil }
        let corners = [
            CGPoint(x: bb.minX, y: bb.minY), CGPoint(x: bb.maxX, y: bb.minY),
            CGPoint(x: bb.maxX, y: bb.maxY), CGPoint(x: bb.minX, y: bb.maxY)
        ]
        guard shape.rotation != 0 else { return corners }
        return corners.map { rotatePoint($0, around: c, by: shape.rotation) }
    }

    /// Center of the rotate knob: above the top edge midpoint, pushed outward
    /// along the shape's rotated "up" direction.
    private func rotateKnobCenter(of shape: AnnotationShape, in size: CGSize) -> CGPoint? {
        guard let quad = selectionQuad(of: shape, in: size) else { return nil }
        let topMid = CGPoint(x: (quad[0].x + quad[1].x) / 2,
                             y: (quad[0].y + quad[1].y) / 2)
        // "Up" in canvas coords is -y; rotate that vector by the shape angle.
        let up = CGPoint(x: -sin(shape.rotation), y: -cos(shape.rotation))
        return CGPoint(x: topMid.x + up.x * 26, y: topMid.y + up.y * 26)
    }

    /// Maps a world-space normalized point into the shape's unrotated local
    /// space (what the stored coordinates represent).
    private func toLocalNorm(_ norm: CGPoint, shape: AnnotationShape, in size: CGSize) -> CGPoint {
        var p = CGPoint(x: norm.x * size.width, y: norm.y * size.height)
        if shape.rotation != 0, let c = rotationCenter(of: shape, in: size) {
            p = rotatePoint(p, around: c, by: -shape.rotation)
        }
        return CGPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height))
    }

    /// Text/numbering rendered to an NSImage with rotation baked in, for the
    /// Canvas preview where GraphicsContext cannot rotate a Text.
    private func rotatedTextImage(for shape: AnnotationShape) -> NSImage? {
        let label = shape.tool == .text ? shape.text : "\(shape.numberValue)"
        guard !label.isEmpty else { return nil }
        let isNumber = shape.tool == .numbering
        let fontSize = shape.fontSize * 2 // render at 2x for retina
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isNumber ? NSColor.white : shape.color.nsColor
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let textSize = str.size()
        let pad: CGFloat = shape.fontSize * 0.9
        let w = Int((textSize.width + pad * 2).rounded(.up))
        let h = Int((textSize.height + pad * 2).rounded(.up))
        guard w > 0, h > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .calibratedRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current = ctx
        ctx?.imageInterpolation = .high
        // Center the string, then rotate around that center.
        ctx?.cgContext.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx?.cgContext.rotate(by: -shape.rotation)
        str.draw(at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2))
        image.addRepresentation(rep)
        return image
    }

    /// Topmost shape under the point, or nil. Used to grab shapes for moving.
    private func hitTest(_ point: CGPoint, in size: CGSize) -> UUID? {
        let threshold: CGFloat = 12
        for shape in shapes.reversed() {
            // Undo the shape's rotation so the stored (unrotated) geometry
            // can be tested with the usual checks.
            var local = point
            if shape.rotation != 0, let c = rotationCenter(of: shape, in: size) {
                local = rotatePoint(point, around: c, by: -shape.rotation)
            }
            switch shape.tool {
            case .rect, .circle, .pixelate:
                if rectOf(shape, in: size).insetBy(dx: -threshold, dy: -threshold).contains(local) {
                    return shape.id
                }
            case .line, .arrow:
                let p1 = toCanvasPoint(shape.start, in: size)
                let p2 = toCanvasPoint(shape.end, in: size)
                if distanceToSegment(local, p1, p2) <= threshold { return shape.id }
            case .freehand, .highlighter:
                let pts = shape.points.map { toCanvasPoint($0, in: size) }
                if pts.count >= 2 {
                    for i in 0..<(pts.count - 1)
                    where distanceToSegment(local, pts[i], pts[i + 1]) <= threshold {
                        return shape.id
                    }
                } else if let first = pts.first,
                          hypot(local.x - first.x, local.y - first.y) <= threshold {
                    return shape.id
                }
            case .text, .numbering:
                let c = toCanvasPoint(shape.start, in: size)
                if hypot(local.x - c.x, local.y - c.y) <= 30 { return shape.id }
            case .crop:
                break
            }
        }
        return nil
    }

    /// Even-odd point-in-polygon test for the (possibly rotated) selection
    /// quad, used so drags inside the frame move the shape instead of
    /// starting a new annotation.
    private func pointInQuad(_ p: CGPoint, quad: [CGPoint]) -> Bool {
        var inside = false
        var j = quad.count - 1
        for i in 0..<quad.count {
            let a = quad[i], b = quad[j]
            if (a.y > p.y) != (b.y > p.y),
               p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func drawShape(_ shape: AnnotationShape, in context: inout GraphicsContext, size: CGSize) {
        var p1 = CGPoint(x: shape.start.x * size.width, y: shape.start.y * size.height)
        var p2 = CGPoint(x: shape.end.x * size.width, y: shape.end.y * size.height)
        var pts = shape.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let color = shape.color.swiftUIColor
        let rot = shape.rotation
        let center = rotationCenter(of: shape, in: size)

        // Rotate every anchor point around the bounds center. Circle is
        // rotationally symmetric so it can skip this entirely.
        if rot != 0, let c = center, shape.tool != .circle {
            p1 = rotatePoint(p1, around: c, by: rot)
            p2 = rotatePoint(p2, around: c, by: rot)
            pts = pts.map { rotatePoint($0, around: c, by: rot) }
        }

        // Axis-aligned bounds of the (possibly rotated) start/end corners.
        func cornerRect() -> CGRect {
            CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                   width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        }
        // Path through the four rotated corners of the original bounds —
        // used for rect/pixelate when the shape is rotated.
        func rotatedQuadPath() -> Path {
            // The four corners of the unrotated bounds, rotated.
            let xs = [shape.start.x, shape.end.x]
            let ys = [shape.start.y, shape.end.y]
            let corners = [
                CGPoint(x: min(xs[0], xs[1]), y: min(ys[0], ys[1])),
                CGPoint(x: max(xs[0], xs[1]), y: min(ys[0], ys[1])),
                CGPoint(x: max(xs[0], xs[1]), y: max(ys[0], ys[1])),
                CGPoint(x: min(xs[0], xs[1]), y: max(ys[0], ys[1]))
            ].map { n -> CGPoint in
                var px = CGPoint(x: n.x * size.width, y: n.y * size.height)
                if rot != 0, let c = center { px = rotatePoint(px, around: c, by: rot) }
                return px
            }
            var path = Path()
            path.move(to: corners[0])
            path.addLine(to: corners[1])
            path.addLine(to: corners[2])
            path.addLine(to: corners[3])
            path.closeSubpath()
            return path
        }

        switch shape.tool {
        case .rect:
            if rot != 0 {
                context.stroke(rotatedQuadPath(), with: .color(color),
                               lineWidth: shape.lineWidth)
            } else {
                context.stroke(Path(roundedRect: cornerRect(), cornerRadius: 4),
                               with: .color(color),
                               lineWidth: shape.lineWidth)
            }
        case .circle:
            context.stroke(Path(ellipseIn: cornerRect()),
                           with: .color(color),
                           lineWidth: shape.lineWidth)
        case .line:
            var path = Path()
            path.move(to: p1)
            path.addLine(to: p2)
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round))
        case .arrow:
            var path = Path()
            path.move(to: p1)
            path.addLine(to: p2)
            var angle = atan2(p2.y - p1.y, p2.x - p1.x)
            if rot != 0 { angle += rot }
            let headLen: CGFloat = 14 + shape.lineWidth
            let a1 = angle + .pi * 0.82
            let a2 = angle - .pi * 0.82
            path.move(to: p2)
            path.addLine(to: CGPoint(x: p2.x + cos(a1) * headLen, y: p2.y + sin(a1) * headLen))
            path.move(to: p2)
            path.addLine(to: CGPoint(x: p2.x + cos(a2) * headLen, y: p2.y + sin(a2) * headLen))
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .freehand:
            guard pts.count > 1 else { break }
            var path = Path()
            path.move(to: pts[0])
            for pt in pts.dropFirst() { path.addLine(to: pt) }
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .highlighter:
            guard pts.count > 1 else { break }
            var path = Path()
            path.move(to: pts[0])
            for pt in pts.dropFirst() { path.addLine(to: pt) }
            context.stroke(path, with: .color(color.opacity(0.4)),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .pixelate:
            if rot != 0 {
                let q = rotatedQuadPath()
                context.fill(q, with: .color(Color.black.opacity(0.65)))
                context.stroke(q, with: .color(.white.opacity(0.6)), lineWidth: 1)
            } else {
                let rect = cornerRect()
                context.fill(Path(rect), with: .color(Color.black.opacity(0.65)))
                context.stroke(Path(rect), with: .color(.white.opacity(0.6)), lineWidth: 1)
            }
        case .text:
            if rot != 0, let img = rotatedTextImage(for: shape) {
                context.draw(Image(nsImage: img), at: p1, anchor: .center)
            } else {
                let text = Text(shape.text)
                    .font(.system(size: shape.fontSize, weight: .bold))
                    .foregroundColor(color)
                context.draw(text, at: p1, anchor: .center)
            }
        case .crop:
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                              width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            context.stroke(Path(rect), with: .color(.white),
                           style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            context.stroke(Path(rect), with: .color(Color.accentColor), lineWidth: 1.5)
        case .numbering:
            let circleRadius: CGFloat = shape.fontSize * 1.25
            let circlePath = Path(ellipseIn: CGRect(x: p1.x - circleRadius, y: p1.y - circleRadius,
                                                      width: circleRadius * 2, height: circleRadius * 2))
            context.fill(circlePath, with: .color(color))
            if rot != 0, let img = rotatedTextImage(for: shape) {
                context.draw(Image(nsImage: img), at: p1, anchor: .center)
            } else {
                let numberText = Text("\(shape.numberValue)")
                    .font(.system(size: shape.fontSize, weight: .bold))
                    .foregroundColor(.white)
                context.draw(numberText, at: p1, anchor: .center)
            }
        }
    }

    private func renderFlattenedPNG() -> Data? {
        let size = currentImage.size
        guard size.width > 0, size.height > 0 else { return nil }
        guard let cgBase = currentImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        let w = cgBase.width
        let h = cgBase.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let fullRect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(cgBase, in: fullRect)

        // Flip to top-left origin so normalized coordinates match SwiftUI Canvas
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)

        let scaleFactor = CGFloat(w) / max(1, size.width)
        let ciContext = CIContext()

        for shape in shapes {
            let p1 = CGPoint(x: shape.start.x * CGFloat(w), y: shape.start.y * CGFloat(h))
            let p2 = CGPoint(x: shape.end.x * CGFloat(w), y: shape.end.y * CGFloat(h))
            let lw = shape.lineWidth * scaleFactor

            // Rotate the context around the shape's bounds center so the
            // existing unrotated drawing code renders the shape rotated.
            ctx.saveGState()
            if shape.rotation != 0 {
                var xs = [shape.start.x, shape.end.x]
                var ys = [shape.start.y, shape.end.y]
                for p in shape.points { xs.append(p.x); ys.append(p.y) }
                if shape.tool == .text || shape.tool == .numbering {
                    xs = [shape.start.x]; ys = [shape.start.y]
                }
                if let minX = xs.min(), let maxX = xs.max(),
                   let minY = ys.min(), let maxY = ys.max() {
                    let c = CGPoint(x: (minX + maxX) / 2 * CGFloat(w),
                                    y: (minY + maxY) / 2 * CGFloat(h))
                    ctx.translateBy(x: c.x, y: c.y)
                    ctx.rotate(by: shape.rotation)
                    ctx.translateBy(x: -c.x, y: -c.y)
                }
            }

            switch shape.tool {
            case .rect:
                let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                                  width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                ctx.setStrokeColor(shape.color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                let path = CGPath(roundedRect: rect, cornerWidth: 4 * scaleFactor, cornerHeight: 4 * scaleFactor, transform: nil)
                ctx.addPath(path)
                ctx.strokePath()
            case .circle:
                let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                                  width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                ctx.setStrokeColor(shape.color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                ctx.strokeEllipse(in: rect)
            case .line:
                ctx.setStrokeColor(shape.color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: p1)
                ctx.addLine(to: p2)
                ctx.strokePath()
            case .arrow:
                ctx.setStrokeColor(shape.color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                ctx.move(to: p1)
                ctx.addLine(to: p2)
                let angle = atan2(p2.y - p1.y, p2.x - p1.x)
                let headLen = (14 + shape.lineWidth) * scaleFactor
                let a1 = angle + .pi * 0.82
                let a2 = angle - .pi * 0.82
                ctx.move(to: p2)
                ctx.addLine(to: CGPoint(x: p2.x + cos(a1) * headLen, y: p2.y + sin(a1) * headLen))
                ctx.move(to: p2)
                ctx.addLine(to: CGPoint(x: p2.x + cos(a2) * headLen, y: p2.y + sin(a2) * headLen))
                ctx.strokePath()
            case .freehand:
                guard shape.points.count > 1 else { break }
                ctx.setStrokeColor(shape.color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                let first = CGPoint(x: shape.points[0].x * CGFloat(w), y: shape.points[0].y * CGFloat(h))
                ctx.move(to: first)
                for point in shape.points.dropFirst() {
                    let pt = CGPoint(x: point.x * CGFloat(w), y: point.y * CGFloat(h))
                    ctx.addLine(to: pt)
                }
                ctx.strokePath()
            case .highlighter:
                guard shape.points.count > 1 else { break }
                ctx.setStrokeColor(shape.color.nsColor.withAlphaComponent(0.4).cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                let first = CGPoint(x: shape.points[0].x * CGFloat(w), y: shape.points[0].y * CGFloat(h))
                ctx.move(to: first)
                for point in shape.points.dropFirst() {
                    let pt = CGPoint(x: point.x * CGFloat(w), y: point.y * CGFloat(h))
                    ctx.addLine(to: pt)
                }
                ctx.strokePath()
            case .pixelate:
                let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                                  width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                // Convert back to CoreImage bottom-left coords
                let ciRect = CGRect(x: rect.minX, y: CGFloat(h) - rect.maxY, width: rect.width, height: rect.height)
                let ciImage = CIImage(cgImage: cgBase).cropped(to: ciRect)
                if let filter = CIFilter(name: "CIPixellate") {
                    filter.setValue(ciImage, forKey: kCIInputImageKey)
                    filter.setValue(max(12.0, 18.0 * scaleFactor), forKey: kCIInputScaleKey)
                    if let output = filter.outputImage?.cropped(to: ciRect),
                       let pixCG = ciContext.createCGImage(output, from: ciRect) {
                        ctx.saveGState()
                        ctx.translateBy(x: 0, y: CGFloat(h))
                        ctx.scaleBy(x: 1, y: -1)
                        ctx.draw(pixCG, in: ciRect)
                        ctx.restoreGState()
                    }
                }
            case .text:
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: shape.fontSize * scaleFactor, weight: .bold),
                    .foregroundColor: shape.color.nsColor
                ]
                let attrStr = NSAttributedString(string: shape.text, attributes: attrs)
                let tSize = attrStr.size()
                attrStr.draw(at: CGPoint(x: p1.x - tSize.width / 2, y: p1.y - tSize.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            case .numbering:
                let circleRadius: CGFloat = shape.fontSize * 1.25 * scaleFactor
                let circleRect = CGRect(x: p1.x - circleRadius, y: p1.y - circleRadius,
                                        width: circleRadius * 2, height: circleRadius * 2)
                ctx.setFillColor(shape.color.nsColor.cgColor)
                ctx.fillEllipse(in: circleRect)
                
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: shape.fontSize * scaleFactor, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let numberStr = NSAttributedString(string: "\(shape.numberValue)", attributes: attrs)
                let tSize = numberStr.size()
                numberStr.draw(at: CGPoint(x: p1.x - tSize.width / 2, y: p1.y - tSize.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            case .crop:
                break
            }
            ctx.restoreGState()
        }

        ctx.restoreGState()
        guard let outCG = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: outCG)
        return rep.representation(using: .png, properties: [:])
    }

    /// Applies the crop draft: replaces the canvas image and remaps every
    /// annotation into the new coordinate space. Shapes fully outside the
    /// crop are dropped; partially visible ones are clamped.
    private func applyCrop(_ draft: AnnotationShape) {
        var rx = min(draft.start.x, draft.end.x)
        var ry = min(draft.start.y, draft.end.y)
        var rw = abs(draft.end.x - draft.start.x)
        var rh = abs(draft.end.y - draft.start.y)
        guard rw > 0.03, rh > 0.03 else { return }
        rx = min(max(rx, 0), 1 - rw)
        ry = min(max(ry, 0), 1 - rh)
        rw = min(rw, 1 - rx)
        rh = min(rh, 1 - ry)

        guard let cg = currentImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let croppedCG = cg.cropping(to: CGRect(
                  x: rx * CGFloat(cg.width),
                  y: ry * CGFloat(cg.height),
                  width: rw * CGFloat(cg.width),
                  height: rh * CGFloat(cg.height)
              )) else { return }

        pushUndo()

        func mapPoint(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: min(1, max(0, (p.x - rx) / rw)),
                y: min(1, max(0, (p.y - ry) / rh))
            )
        }
        func shapeIntersectsCrop(_ shape: AnnotationShape) -> Bool {
            var xs = [shape.start.x, shape.end.x]
            var ys = [shape.start.y, shape.end.y]
            for p in shape.points { xs.append(p.x); ys.append(p.y) }
            guard let x0 = xs.min(), let x1 = xs.max(),
                  let y0 = ys.min(), let y1 = ys.max() else { return false }
            return x1 >= rx && x0 <= rx + rw && y1 >= ry && y0 <= ry + rh
        }

        shapes = shapes.compactMap { shape in
            guard shapeIntersectsCrop(shape) else { return nil }
            var moved = shape
            moved.start = mapPoint(shape.start)
            moved.end = mapPoint(shape.end)
            moved.points = shape.points.map(mapPoint)
            return moved
        }

        displayImage = NSImage(cgImage: croppedCG,
                               size: CGSize(width: croppedCG.width, height: croppedCG.height))
        activeShape = nil
        selectedShapeID = nil
        extraSelectedIDs = []
    }

    private func copyAndSaveInHistory() {
        guard let pngData = renderFlattenedPNG() else { return }
        if saveToHistory {
            if !shapes.isEmpty {
                store.updateImage(id: item.id, pngData: pngData)
            }
        } else if item.isScreenshot {
            // Save-to-history is off: drop the screenshot from history so the
            // capture stays temporary. Clipboard images are left untouched —
            // unticking the box there only means "don't update this entry".
            store.delete(id: item.id)
        }
        clipboard.copyImageData(pngData)
        clipboard.autoPaste()
        copiedToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            onClose()
        }
    }

    private func saveAs() {
        guard let pngData = renderFlattenedPNG() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "PinShot-\(Int(Date().timeIntervalSince1970)).png"
        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Layer Panel
struct LayerPanel: View {
    @Binding var shapes: [AnnotationShape]
    let selectedIDs: Set<UUID>
    let onSelect: (UUID) -> Void
    let onDelete: (UUID) -> Void
    let onReorder: (IndexSet, Int) -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("annotator.layers"))
                    .font(.headline)
                Spacer()
                Text("\(shapes.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            
            Divider()
            
            if shapes.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.slash")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                    Text(L("annotator.layers.empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(shapes.enumerated()).reversed(), id: \.element.id) { index, shape in
                            HStack(spacing: 8) {
                                Image(systemName: shape.tool.systemImage)
                                    .foregroundStyle(shape.color.swiftUIColor)
                                    .frame(width: 20)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L(shape.tool.labelKey))
                                        .font(.caption)
                                    if shape.tool == .text && !shape.text.isEmpty {
                                        Text(shape.text)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    } else if shape.tool == .numbering {
                                        Text(String(format: L("annotator.number"), shape.numberValue))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                
                                Button {
                                    onDelete(shape.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(8)
                            .background(
                                selectedIDs.contains(shape.id) ?
                                Color.accentColor.opacity(0.15) :
                                Color.primary.opacity(0.04)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .onTapGesture {
                                onSelect(shape.id)
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .background(.regularMaterial)
    }
}
