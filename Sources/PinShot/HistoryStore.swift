import AppKit
import CryptoKit
import Foundation
import SwiftUI

enum HistoryItemType: String, Codable {
    case text
    case image
    case fileURLs
}

struct HistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let type: HistoryItemType
    var text: String?
    var richTextData: Data?
    var htmlText: String?
    var imageFilename: String?
    var fileURLs: [URL]?
    var contentHash: String?
    let createdAt: Date
    var isPinned: Bool
    var isScreenshot: Bool

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt
    }()

    var singleLinePreview: String {
        switch type {
        case .text:
            let raw = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let collapsed = raw.replacingOccurrences(of: "\n", with: " ")
            if collapsed.count > 120 {
                return String(collapsed.prefix(120)) + "…"
            }
            return collapsed
        case .image:
            let prefix = isScreenshot ? L("history.screenshot_prefix") : L("history.image_prefix")
            return "\(prefix) · \(Self.timeFormatter.string(from: createdAt))"
        case .fileURLs:
            if let urls = fileURLs {
                let names = urls.map { $0.lastPathComponent }.joined(separator: ", ")
                return "📎 \(names)"
            }
            return "📎 Files"
        }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [HistoryItem] = []

    private var maxItems: Int {
        let value = UserDefaults.standard.integer(forKey: "maxHistoryItems")
        return value > 0 ? value : 100
    }

    private var compressionQuality: Double {
        let value = UserDefaults.standard.double(forKey: "imageCompressionQuality")
        return value > 0 ? value : 0.85
    }

    private let appSupportDir: URL
    private let imagesDir: URL
    private let indexURL: URL
    private let thumbCache = NSCache<NSString, NSImage>()

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        appSupportDir = base.appendingPathComponent("PinShot", isDirectory: true)
        imagesDir = appSupportDir.appendingPathComponent("images", isDirectory: true)
        indexURL = appSupportDir.appendingPathComponent("history.json")
        thumbCache.countLimit = 80

        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        loadFromDisk()
    }

    func addText(_ text: String) {
        addRichText(text, rtfData: nil, htmlText: nil)
    }

    func addRichText(_ text: String, rtfData: Data?, htmlText: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Hash the trimmed value so "  foo" and "foo" are treated as the same entry.
        let hash = sha256Hex(Data(trimmed.utf8))

        // A pinned copy is kept as-is; do not create a duplicate unpinned entry.
        if let existingIdx = items.firstIndex(where: { $0.type == .text && $0.contentHash == hash }) {
            let existing = items[existingIdx]
            if existing.isPinned { return }
            if existingIdx == 0,
               existing.richTextData == rtfData,
               existing.htmlText == htmlText {
                return
            }
            items.remove(at: existingIdx)
            let refreshed = HistoryItem(
                id: existing.id,
                type: .text,
                text: text,
                richTextData: rtfData,
                htmlText: htmlText,
                imageFilename: nil,
                fileURLs: nil,
                contentHash: hash,
                createdAt: Date(),
                isPinned: false,
                isScreenshot: false
            )
            items.insert(refreshed, at: 0)
            saveToDisk()
            return
        }

        let item = HistoryItem(
            id: UUID(),
            type: .text,
            text: text,
            richTextData: rtfData,
            htmlText: htmlText,
            imageFilename: nil,
            fileURLs: nil,
            contentHash: hash,
            createdAt: Date(),
            isPinned: false,
            isScreenshot: false
        )
        items.insert(item, at: 0)
        pruneIfNeeded()
        saveToDisk()
    }

    func addFileURLs(_ urls: [URL]) {
        let paths = urls.map { $0.path }.joined(separator: "\n")
        let hash = sha256Hex(Data(paths.utf8))

        if let existingIdx = items.firstIndex(where: { $0.type == .fileURLs && $0.contentHash == hash }) {
            let existing = items[existingIdx]
            if existing.isPinned { return }
            items.remove(at: existingIdx)
            let refreshed = HistoryItem(
                id: existing.id,
                type: .fileURLs,
                text: nil,
                richTextData: nil,
                htmlText: nil,
                imageFilename: nil,
                fileURLs: urls,
                contentHash: hash,
                createdAt: Date(),
                isPinned: false,
                isScreenshot: false
            )
            items.insert(refreshed, at: 0)
            saveToDisk()
            return
        }

        let item = HistoryItem(
            id: UUID(),
            type: .fileURLs,
            text: nil,
            richTextData: nil,
            htmlText: nil,
            imageFilename: nil,
            fileURLs: urls,
            contentHash: hash,
            createdAt: Date(),
            isPinned: false,
            isScreenshot: false
        )
        items.insert(item, at: 0)
        pruneIfNeeded()
        saveToDisk()
    }

    @discardableResult
    func addImageData(_ pngData: Data, isScreenshot: Bool) -> HistoryItem? {
        let hash = sha256Hex(pngData)
        if let existingIdx = items.firstIndex(where: { $0.type == .image && $0.contentHash == hash }) {
            let existing = items[existingIdx]
            if existing.isPinned || existingIdx == 0 {
                return existing
            }
            items.remove(at: existingIdx)
            let refreshed = HistoryItem(
                id: existing.id,
                type: .image,
                text: nil,
                richTextData: nil,
                htmlText: nil,
                imageFilename: existing.imageFilename,
                fileURLs: nil,
                contentHash: hash,
                createdAt: Date(),
                isPinned: false,
                isScreenshot: existing.isScreenshot || isScreenshot
            )
            items.insert(refreshed, at: 0)
            saveToDisk()
            return refreshed
        }

        let id = UUID()
        let filename = "\(id.uuidString).jpg"
        let fileURL = imagesDir.appendingPathComponent(filename)
        
        // Compress PNG to JPEG
        guard let img = NSImage(data: pngData),
              let tiff = img.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        
        let compressed = bitmap.representation(
            using: .jpeg,
            properties: [.compressionFactor: compressionQuality]
        ) ?? pngData
        
        do {
            try compressed.write(to: fileURL, options: .atomic)
        } catch {
            print("Error saving image: \(error)")
            return nil
        }

        let item = HistoryItem(
            id: id,
            type: .image,
            text: nil,
            richTextData: nil,
            htmlText: nil,
            imageFilename: filename,
            fileURLs: nil,
            contentHash: hash,
            createdAt: Date(),
            isPinned: false,
            isScreenshot: isScreenshot
        )
        items.insert(item, at: 0)
        pruneIfNeeded()
        saveToDisk()
        return item
    }

    func updateImage(id: UUID, pngData: Data) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let filename = items[idx].imageFilename else { return }
        let fileURL = imagesDir.appendingPathComponent(filename)
        
        // Compress to JPEG
        guard let img = NSImage(data: pngData),
              let tiff = img.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            return
        }
        
        let compressed = bitmap.representation(
            using: .jpeg,
            properties: [.compressionFactor: compressionQuality]
        ) ?? pngData
        
        try? compressed.write(to: fileURL, options: .atomic)
        items[idx].contentHash = sha256Hex(pngData)
        thumbCache.removeObject(forKey: id.uuidString as NSString)
        saveToDisk()
        objectWillChange.send()
    }

    func imageURL(for item: HistoryItem) -> URL? {
        guard let filename = item.imageFilename else { return nil }
        return imagesDir.appendingPathComponent(filename)
    }

    func loadFullImage(for item: HistoryItem) -> NSImage? {
        guard let url = imageURL(for: item) else { return nil }
        return NSImage(contentsOf: url)
    }

    func thumbnail(for item: HistoryItem, maxSide: CGFloat = 140) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let cached = thumbCache.object(forKey: key) {
            return cached
        }
        guard let url = imageURL(for: item),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxSide * 2)
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let nsThumb = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width / 2, height: cgThumb.height / 2))
        thumbCache.setObject(nsThumb, forKey: key)
        return nsThumb
    }

    func applyHistoryLimit() {
        pruneIfNeeded()
        saveToDisk()
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        saveToDisk()
    }

    func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        removeImageFile(for: removed)
        saveToDisk()
    }

    func clearUnpinned() {
        let toRemove = items.filter { !$0.isPinned }
        items.removeAll { !$0.isPinned }
        for item in toRemove {
            removeImageFile(for: item)
        }
        saveToDisk()
    }

    func clearAll() {
        items.removeAll()
        thumbCache.removeAllObjects()
        try? FileManager.default.removeItem(at: imagesDir)
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        saveToDisk()
    }

    var sortedItems: [HistoryItem] {
        let pinned = items.filter { $0.isPinned }
        let unpinned = items.filter { !$0.isPinned }
        return pinned + unpinned
    }

    private func pruneIfNeeded() {
        let limit = max(5, maxItems)
        var unpinnedCount = items.filter { !$0.isPinned }.count
        while unpinnedCount > limit {
            if let lastUnpinnedIdx = items.lastIndex(where: { !$0.isPinned }) {
                let removed = items.remove(at: lastUnpinnedIdx)
                removeImageFile(for: removed)
                unpinnedCount -= 1
            } else {
                break
            }
        }
    }

    private func removeImageFile(for item: HistoryItem) {
        thumbCache.removeObject(forKey: item.id.uuidString as NSString)
        if let url = imageURL(for: item) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([HistoryItem].self, from: data) {
            items = decoded
        }
    }

    private func saveToDisk() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
