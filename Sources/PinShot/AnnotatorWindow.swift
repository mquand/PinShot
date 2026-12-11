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

@MainActor
final class AnnotatorWindowController {
    private var windows: [UUID: NSWindow] = [:]
    private var observers: [UUID: NSObjectProtocol] = [:]

    func open(item: HistoryItem, store: HistoryStore, clipboard: ClipboardManager) {
        guard let image = store.loadFullImage(for: item) else { return }
        present(item: item, image: image, store: store, clipboard: clipboard, isTemporary: false)
    }

    /// Temporary captures are never written to history, so the annotator works
    /// on the in-memory image with a throwaway item id.
    func openTemporary(image: NSImage, store: HistoryStore, clipboard: ClipboardManager) {
        let item = HistoryItem(
            id: UUID(),
            type: .image,
            text: nil,
            richTextData: nil,
            htmlText: nil,
            imageFilename: nil,
            fileURLs: nil,
            contentHash: nil,
            createdAt: Date(),
            isPinned: false,
            isScreenshot: true
        )
        present(item: item, image: image, store: store, clipboard: clipboard, isTemporary: true)
    }

    private func present(item: HistoryItem, image: NSImage, store: HistoryStore, clipboard: ClipboardManager, isTemporary: Bool) {
        if let existing = windows[item.id] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let imgSize = image.size
        let maxW: CGFloat = 920
        let maxH: CGFloat = 660
        let scale = min(1.0, min(maxW / max(1, imgSize.width), maxH / max(1, imgSize.height)))
        let winW = max(640, imgSize.width * scale + 32)
        let winH = max(460, imgSize.height * scale + 110)

        let view = AnnotatorView(
            item: item,
            baseImage: image,
            store: store,
            clipboard: clipboard,
            isTemporary: isTemporary,
            initialSize: CGSize(width: winW, height: winH),
            onClose: { [weak self] in
                // Closing posts willCloseNotification, which cleans up the
                // stored window and observer.
                self?.windows[item.id]?.close()
            }
        )

        let hosting = NSHostingController(rootView: view)
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = []
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("annotator.window_title")
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: winW, height: winH))
        window.minSize = NSSize(width: 640, height: 460)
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
    @ObservedObject var store: HistoryStore
    @ObservedObject var clipboard: ClipboardManager
    let isTemporary: Bool
    let initialSize: CGSize
    let onClose: () -> Void

    @State private var selectedTool: AnnotationTool = .arrow
    @State private var selectedColor: CodableColor = CodableColor.presets[0]
    @State private var lineWidth: CGFloat = 4
    @State private var shapes: [AnnotationShape] = []
    @State private var redoStack: [AnnotationShape] = []
    @State private var activeShape: AnnotationShape?
    @State private var pendingTextPoint: CGPoint?
    @State private var textInput: String = ""
    @State private var copiedToast = false
    @State private var currentNumber = 1
    @State private var selectedShapeID: UUID?
    @State private var showLayerPanel = false
    @State private var saveToHistory: Bool

    init(item: HistoryItem, baseImage: NSImage, store: HistoryStore, clipboard: ClipboardManager, isTemporary: Bool, initialSize: CGSize, onClose: @escaping () -> Void) {
        self.item = item
        self.baseImage = baseImage
        self.store = store
        self.clipboard = clipboard
        self.isTemporary = isTemporary
        self.initialSize = initialSize
        self.onClose = onClose
        let savedDefault = UserDefaults.standard.object(forKey: "annotatorSaveToHistory") as? Bool ?? true
        _saveToHistory = State(initialValue: isTemporary ? false : savedDefault)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                Divider()
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    GeometryReader { geo in
                        let fitted = fittedRect(for: baseImage.size, in: geo.size)
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: baseImage)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: fitted.width, height: fitted.height)

                            Canvas { context, size in
                                for shape in shapes + (activeShape.map { [$0] } ?? []) {
                                    drawShape(shape, in: &context, size: size)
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
            }
            
            if showLayerPanel {
                Divider()
                LayerPanel(
                    shapes: $shapes,
                    selectedID: $selectedShapeID,
                    onDelete: { id in
                        shapes.removeAll { $0.id == id }
                        redoStack.removeAll()
                    },
                    onReorder: { from, to in
                        shapes.move(fromOffsets: from, toOffset: to)
                        redoStack.removeAll()
                    }
                )
                .frame(width: 220)
            }
        }
        .frame(minWidth: 640, idealWidth: initialSize.width, minHeight: 460, idealHeight: initialSize.height)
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
    
    private func handleDragChanged(_ value: DragGesture.Value, in size: CGSize) {
        let s = normalize(value.startLocation, in: size)
        let e = normalize(value.location, in: size)
        
        if selectedTool == .text || selectedTool == .numbering {
            return
        }
        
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
        if selectedTool == .text {
            pendingTextPoint = normalize(value.location, in: size)
            textInput = ""
            return
        }
        
        if selectedTool == .numbering {
            let pt = normalize(value.location, in: size)
            shapes.append(AnnotationShape(
                tool: .numbering,
                points: [],
                start: pt,
                end: pt,
                color: selectedColor,
                lineWidth: lineWidth,
                text: "",
                numberValue: currentNumber
            ))
            currentNumber += 1
            redoStack.removeAll()
            activeShape = nil
            return
        }
        
        if let finished = activeShape {
            if selectedTool == .freehand || selectedTool == .highlighter {
                if finished.points.count > 2 {
                    shapes.append(finished)
                    redoStack.removeAll()
                }
            } else {
                let dx = abs(finished.end.x - finished.start.x)
                let dy = abs(finished.end.y - finished.start.y)
                if dx > 0.005 || dy > 0.005 {
                    shapes.append(finished)
                    redoStack.removeAll()
                }
            }
        }
        activeShape = nil
    }

    private var toolbar: some View {
        // Two rows: editing tools scroll horizontally when the window is
        // narrow, while the action buttons always stay visible below.
        VStack(spacing: 6) {
            editingControls
            actionBar
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var editingControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(AnnotationTool.allCases) { tool in
                    Button {
                        selectedTool = tool
                    } label: {
                        Image(systemName: tool.systemImage)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .tint(selectedTool == tool ? .accentColor : .secondary)
                    .help(L(tool.labelKey))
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

            Divider().frame(height: 20)

            Button {
                if let last = shapes.popLast() {
                    redoStack.append(last)
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(shapes.isEmpty)
            .help(L("annotator.undo"))

            Button {
                if let next = redoStack.popLast() {
                    shapes.append(next)
                }
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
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
                .disabled(isTemporary)
                .help(isTemporary ? L("annotator.temp_capture") : "")

            Button(L("annotator.save_as")) {
                saveAs()
            }
            .fixedSize()

            Button(L("annotator.copy_done")) {
                copyAndSaveInHistory()
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
        }
    }

    private func commitText() {
        guard let pt = pendingTextPoint else { return }
        let trimmed = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            shapes.append(AnnotationShape(
                tool: .text,
                start: pt,
                end: pt,
                color: selectedColor,
                lineWidth: lineWidth,
                text: trimmed
            ))
            redoStack.removeAll()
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

    private func drawShape(_ shape: AnnotationShape, in context: inout GraphicsContext, size: CGSize) {
        let p1 = CGPoint(x: shape.start.x * size.width, y: shape.start.y * size.height)
        let p2 = CGPoint(x: shape.end.x * size.width, y: shape.end.y * size.height)
        let color = shape.color.swiftUIColor

        switch shape.tool {
        case .rect:
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                              width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            context.stroke(Path(roundedRect: rect, cornerRadius: 4),
                           with: .color(color),
                           lineWidth: shape.lineWidth)
        case .circle:
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                              width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            context.stroke(Path(ellipseIn: rect),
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
            let angle = atan2(p2.y - p1.y, p2.x - p1.x)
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
            guard shape.points.count > 1 else { break }
            var path = Path()
            let first = CGPoint(x: shape.points[0].x * size.width, y: shape.points[0].y * size.height)
            path.move(to: first)
            for point in shape.points.dropFirst() {
                let pt = CGPoint(x: point.x * size.width, y: point.y * size.height)
                path.addLine(to: pt)
            }
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .highlighter:
            guard shape.points.count > 1 else { break }
            var path = Path()
            let first = CGPoint(x: shape.points[0].x * size.width, y: shape.points[0].y * size.height)
            path.move(to: first)
            for point in shape.points.dropFirst() {
                let pt = CGPoint(x: point.x * size.width, y: point.y * size.height)
                path.addLine(to: pt)
            }
            context.stroke(path, with: .color(color.opacity(0.4)),
                           style: StrokeStyle(lineWidth: shape.lineWidth, lineCap: .round, lineJoin: .round))
        case .pixelate:
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                              width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            context.fill(Path(rect), with: .color(Color.black.opacity(0.65)))
            context.stroke(Path(rect), with: .color(.white.opacity(0.6)), lineWidth: 1)
        case .text:
            let text = Text(shape.text)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(color)
            context.draw(text, at: p1, anchor: .center)
        case .numbering:
            let circleRadius: CGFloat = 20
            let circlePath = Path(ellipseIn: CGRect(x: p1.x - circleRadius, y: p1.y - circleRadius,
                                                      width: circleRadius * 2, height: circleRadius * 2))
            context.fill(circlePath, with: .color(color))
            let numberText = Text("\(shape.numberValue)")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
            context.draw(numberText, at: p1, anchor: .center)
        }
    }

    private func renderFlattenedPNG() -> Data? {
        let size = baseImage.size
        guard size.width > 0, size.height > 0 else { return nil }
        guard let cgBase = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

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
                    .font: NSFont.systemFont(ofSize: 16 * scaleFactor, weight: .bold),
                    .foregroundColor: shape.color.nsColor
                ]
                let attrStr = NSAttributedString(string: shape.text, attributes: attrs)
                let tSize = attrStr.size()
                attrStr.draw(at: CGPoint(x: p1.x - tSize.width / 2, y: p1.y - tSize.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            case .numbering:
                let circleRadius: CGFloat = 20 * scaleFactor
                let circleRect = CGRect(x: p1.x - circleRadius, y: p1.y - circleRadius,
                                        width: circleRadius * 2, height: circleRadius * 2)
                ctx.setFillColor(shape.color.nsColor.cgColor)
                ctx.fillEllipse(in: circleRect)
                
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 16 * scaleFactor, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let numberStr = NSAttributedString(string: "\(shape.numberValue)", attributes: attrs)
                let tSize = numberStr.size()
                numberStr.draw(at: CGPoint(x: p1.x - tSize.width / 2, y: p1.y - tSize.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        ctx.restoreGState()
        guard let outCG = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: outCG)
        return rep.representation(using: .png, properties: [:])
    }

    private func copyAndSaveInHistory() {
        guard let pngData = renderFlattenedPNG() else { return }
        if saveToHistory && !isTemporary {
            if !shapes.isEmpty {
                store.updateImage(id: item.id, pngData: pngData)
            }
        } else if item.isScreenshot {
            // Temporary capture: drop the screenshot from history entirely.
            // Clipboard images are left untouched — unticking the box there
            // only means "don't update this entry with my edits".
            store.delete(id: item.id)
        }
        clipboard.copyImageData(pngData)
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
    @Binding var selectedID: UUID?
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
                                selectedID == shape.id ?
                                Color.accentColor.opacity(0.15) :
                                Color.primary.opacity(0.04)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .onTapGesture {
                                selectedID = shape.id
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
