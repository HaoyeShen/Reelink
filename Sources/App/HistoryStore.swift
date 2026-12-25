import AppKit
import AVFoundation
import Foundation

struct RecordingItem: Identifiable, Codable, Equatable {
    let id: UUID
    var filePath: String
    var createdAt: Date
    var duration: Double
    var width: Int
    var height: Int
    var fps: Int
    var fileSize: Int64
    var hasSystemAudio: Bool
    var hasMicrophone: Bool
    var appOnlyAudio: Bool
    var mode: CaptureMode

    var url: URL { URL(fileURLWithPath: filePath) }
    var fileName: String { url.deletingPathExtension().lastPathComponent }
    var fullFileName: String { url.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: filePath) }

    var resolutionText: String { "\(width) × \(height)" }
    var audioBadge: String {
        if hasSystemAudio && hasMicrophone {
            return appOnlyAudio ? "应用音 + 麦" : "系统 + 麦"
        } else if hasSystemAudio {
            return appOnlyAudio ? "应用声音" : "系统声音"
        } else if hasMicrophone {
            return "仅麦克风"
        }
        return "无声音"
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [RecordingItem] = []
    private var thumbnails: [UUID: NSImage] = [:]
    private let fileURL: URL

    init(fileURL: URL = URL.appSupportDirectory.appendingPathComponent("history.json")) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            items = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let loaded = try? decoder.decode([RecordingItem].self, from: data) {
            items = loaded.sorted { $0.createdAt > $1.createdAt }
        } else {
            items = []
        }
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    @discardableResult
    func add(movie: SavedMovie) -> RecordingItem {
        let size = (try? FileManager.default.attributesOfItem(atPath: movie.url.path)[.size] as? Int64) ?? movie.stats.fileBytes
        let item = RecordingItem(
            id: UUID(),
            filePath: movie.url.path,
            createdAt: Date(),
            duration: movie.stats.elapsed,
            width: movie.size.width,
            height: movie.size.height,
            fps: movie.options.fps,
            fileSize: size,
            hasSystemAudio: movie.options.systemAudio,
            hasMicrophone: movie.options.microphone,
            appOnlyAudio: movie.mode == .window && movie.options.onlyWindowApplication,
            mode: movie.mode
        )
        items.insert(item, at: 0)
        save()
        return item
    }

    func rename(item: RecordingItem, to newBaseName: String) throws {
        let sanitized = newBaseName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !sanitized.isEmpty else {
            throw RecordingError("文件名不能为空。")
        }
        let ext = item.url.pathExtension.isEmpty ? "mp4" : item.url.pathExtension
        let destination = item.url.deletingLastPathComponent().appendingPathComponent("\(sanitized).\(ext)")
        if destination.standardizedFileURL == item.url.standardizedFileURL { return }
        if FileManager.default.fileExists(atPath: destination.path) {
            throw RecordingError("已存在同名文件“\(destination.lastPathComponent)”，请换一个名称。")
        }
        try FileManager.default.moveItem(at: item.url, to: destination)
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].filePath = destination.path
            save()
        }
    }

    func delete(item: RecordingItem, moveToTrash: Bool = true) {
        if item.exists {
            if moveToTrash {
                try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            } else {
                try? FileManager.default.removeItem(at: item.url)
            }
        }
        thumbnails.removeValue(forKey: item.id)
        items.removeAll { $0.id == item.id }
        save()
    }

    func removeMissingEntries() {
        let missingIDs = items.filter { !$0.exists }.map(\.id)
        for id in missingIDs { thumbnails.removeValue(forKey: id) }
        items.removeAll { !$0.exists }
        save()
    }

    func revealInFinder(_ item: RecordingItem) {
        guard item.exists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func openInQuickTime(_ item: RecordingItem) {
        guard item.exists else { return }
        if let qtURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.QuickTimePlayerX") {
            NSWorkspace.shared.open([item.url], withApplicationAt: qtURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func copyFileToClipboard(_ item: RecordingItem) {
        guard item.exists else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item.url as NSURL])
    }

    func cachedThumbnail(for item: RecordingItem) -> NSImage? {
        thumbnails[item.id]
    }

    func loadThumbnail(for item: RecordingItem) async -> NSImage? {
        if let cached = thumbnails[item.id] { return cached }
        guard item.exists else { return nil }
        let url = item.url
        let image: NSImage? = await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 300)
            let time = CMTime(seconds: min(0.5, max(0, item.duration * 0.15)), preferredTimescale: 600)
            guard let result = try? await gen.image(at: time) else { return nil }
            return NSImage(cgImage: result.image, size: NSSize(width: result.image.width, height: result.image.height))
        }.value
        if let image {
            thumbnails[item.id] = image
        }
        return image
    }
}
