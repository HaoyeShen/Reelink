import AppKit
import AVFoundation
import ScreenCaptureKit

enum CaptureMode: String, CaseIterable, Identifiable, Codable {
    case display, window, region
    var id: Self { self }
    var title: String {
        switch self {
        case .display: return "全屏"
        case .window: return "窗口"
        case .region: return "区域"
        }
    }
    var detail: String {
        switch self {
        case .display: return "录制整个显示器"
        case .window: return "独立跟随单窗口"
        case .region: return "拖拽框选指定区域"
        }
    }
    var symbol: String {
        switch self {
        case .display: return "display"
        case .window: return "macwindow.on.rectangle"
        case .region: return "rectangle.dashed"
        }
    }
}

enum PictureSize: String, CaseIterable, Identifiable, Codable {
    case original = "原始分辨率", fullHD = "1080p", hd = "720p"
    var id: Self { self }
    var shortName: String { self == .original ? "原画" : rawValue }
    var maxSize: CGSize {
        switch self {
        case .original: return CGSize(width: 7680, height: 4320)
        case .fullHD: return CGSize(width: 1920, height: 1080)
        case .hd: return CGSize(width: 1280, height: 720)
        }
    }

    /// Preserve the aspect ratio in either orientation. Never enlarge a small selection.
    func dimensions(for points: CGSize, scale: CGFloat) -> PixelSize {
        let w = points.width * scale
        let h = points.height * scale
        let ratio = min(1, maxSize.width / max(1, max(w, h)), maxSize.height / max(1, min(w, h)))
        return PixelSize(
            width: max(2, Int((w * ratio).rounded()) / 2 * 2),
            height: max(2, Int((h * ratio).rounded()) / 2 * 2)
        )
    }
}

enum CountdownSeconds: Int, CaseIterable, Identifiable, Codable {
    case off = 0, three = 3, five = 5, ten = 10
    var id: Self { self }
    var label: String {
        self == .off ? "无" : "\(rawValue) 秒"
    }
}

enum WindowAudioScope: String, CaseIterable, Identifiable, Codable {
    case allSystem, appOnly
    var id: Self { self }
    var title: String {
        switch self {
        case .allSystem: return "全部系统声音"
        case .appOnly: return "仅目标应用声音"
        }
    }
    var subtitle: String {
        switch self {
        case .allSystem: return "同步采集整机播放的所有声音"
        case .appOnly: return "应用级隔离，仅录制该窗口所属应用的声音"
        }
    }
}

enum PostRecordAction: String, CaseIterable, Identifiable, Codable {
    case openHistory, revealInFinder, doNothing
    var id: Self { self }
    var title: String {
        switch self {
        case .openHistory: return "打开录制记录"
        case .revealInFinder: return "在访达中显示"
        case .doNothing: return "无动作"
        }
    }
}

struct PixelSize: Equatable, CustomStringConvertible, Codable {
    let width: Int
    let height: Int
    var description: String { "\(width) × \(height)" }
    var videoCodec: AVVideoCodecType {
        max(width, height) > 4096 || min(width, height) > 2304 ? .hevc : .h264
    }
    var codecName: String { videoCodec == .hevc ? "HEVC" : "H.264" }
}

/// Coordinates are in screen points, measured from the upper left of the selected display.
struct Region: Equatable, Codable {
    let displayID: CGDirectDisplayID
    let rect: CGRect
    let displaySize: CGSize
}

enum CaptureSource {
    case display(CGDirectDisplayID)
    case region(Region)
    case window(SCContentFilter)

    var mode: CaptureMode {
        switch self {
        case .display: return .display
        case .window: return .window
        case .region: return .region
        }
    }
}

struct CaptureOptions: Sendable {
    var pictureSize: PictureSize = .original
    var fps = 30
    var cursor = true
    var clicks = false
    var systemAudio = true
    var onlyWindowApplication = false
    var microphone = false
    var micID: String?
    var folder: URL
    var hasAudio: Bool { systemAudio || microphone }
}

struct RecordingError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct SoundLevels: Sendable {
    var system: Float = 0
    var microphone: Float = 0
    var systemPeak: Float = 0
    var microphonePeak: Float = 0

    static func normalized(_ peak: Float) -> Float {
        min(1, max(0, (20 * log10(max(peak, 0.000001)) + 56) / 56))
    }
}

struct RecordingStats: Sendable {
    var elapsed: Double = 0
    var levels = SoundLevels()
    var heardSystem = false
    var heardMic = false
    var videoFrames = 0
    var droppedFrames = 0
    var fileBytes: Int64 = 0
}

struct SavedMovie: Sendable {
    let url: URL
    let size: PixelSize
    let stats: RecordingStats
    let options: CaptureOptions
    let mode: CaptureMode
}

enum RecordingPhase: Equatable {
    case idle
    case countdown(Int)
    case starting
    case recording
    case paused
    case stopping

    var isBusy: Bool {
        if case .idle = self { return false }
        return true
    }

    var isCapturing: Bool {
        self == .recording || self == .paused
    }
}

struct DisplayEntry: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let name: String
    let framePoints: CGRect
    let scale: CGFloat
    let isMain: Bool
    let isBuiltin: Bool
    var pixelSize: PixelSize {
        PixelSize(
            width: Int((framePoints.width * scale).rounded()),
            height: Int((framePoints.height * scale).rounded())
        )
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: DisplayEntry, rhs: DisplayEntry) -> Bool {
        lhs.id == rhs.id && lhs.framePoints == rhs.framePoints && lhs.scale == rhs.scale
    }
}

struct WindowEntry: Identifiable, Hashable {
    let id: CGWindowID
    let title: String
    let appName: String
    let bundleID: String
    let pid: pid_t
    let frame: CGRect
    let isOnScreen: Bool
    let scWindow: SCWindow

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: WindowEntry, rhs: WindowEntry) -> Bool { lhs.id == rhs.id }
}

struct AudioDeviceInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let isDefault: Bool
}

func hostTimeSeconds() -> Double {
    CMClockGetTime(CMClockGetHostTimeClock()).seconds
}

extension NSScreen {
    var captureID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
    var captureName: String {
        CGDisplayIsBuiltin(captureID) != 0 ? "内建显示器" : localizedName
    }
}

extension URL {
    static var defaultRecordings: URL {
        let files = FileManager.default
        let movies = files.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        return movies.appendingPathComponent("映声录屏", isDirectory: true)
    }

    static var appSupportDirectory: URL {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("映声录屏", isDirectory: true)
    }

    func checkRecordingFolder() throws {
        let files = FileManager.default
        if self.standardizedFileURL == URL.defaultRecordings.standardizedFileURL {
            try files.createDirectory(at: self, withIntermediateDirectories: true)
        }
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue,
              files.isWritableFile(atPath: path) else {
            throw RecordingError("无法写入“\(lastPathComponent)”。请检查磁盘连接，或在设置中更换保存位置。")
        }
        try checkAvailableSpace(minimum: 256 * 1024 * 1024)
    }

    func checkAvailableSpace(minimum: Int64) throws {
        let values = try? resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let available = values?.volumeAvailableCapacityForImportantUsage ?? values?.volumeAvailableCapacity.map(Int64.init),
           available < minimum {
            throw RecordingError("可用磁盘空间不足，请清理磁盘或更换保存位置。")
        }
    }
}

func elapsedText(_ seconds: Double) -> String {
    let n = max(0, Int(seconds))
    return String(format: "%02d:%02d:%02d", n / 3600, (n / 60) % 60, n % 60)
}

func fileSizeText(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = [.useKB, .useMB, .useGB]
    return formatter.string(fromByteCount: max(0, bytes))
}
