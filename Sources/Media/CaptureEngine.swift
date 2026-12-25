import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit

enum CaptureEngineEvent: Sendable {
    case stats(RecordingStats)
    case stoppedUnexpectedly(String)
}

/// Manages ScreenCaptureKit capture streams and serializes all writes onto one queue.
/// Supports:
/// - Full display (with excluded HUD windows)
/// - Region (cropped via sourceRect in display-local upper-left points)
/// - Desktop-independent single window (survives movement & occlusion)
///   * appOnly audio: uses the window filter's built-in app-level audio stream
///   * allSystem audio: runs a tiny secondary display audio-only SCStream mixed into the same sink
/// - Optional native macOS 15+ microphone capture mixed cleanly into one 48 kHz stereo AAC track
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.yingsheng.recorder.capture", qos: .userInteractive)
    private let solidBackground = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    private var primaryStream: SCStream?
    private var systemAudioStream: SCStream?
    private var sink: MovieSink?
    private var timer: DispatchSourceTimer?
    private var eventHandler: ((CaptureEngineEvent) -> Void)?
    private var isStopping = false
    private var activeSize: PixelSize?
    private var activeMode: CaptureMode = .display

    func start(
        source: CaptureSource,
        options: CaptureOptions,
        excludedWindowIDs: Set<CGWindowID>,
        excludeOwnApp: Bool = false,
        onEvent: @escaping (CaptureEngineEvent) -> Void
    ) async throws -> PixelSize {
        let content = try await WindowCatalog.shareableContent(onScreenOnly: true)
        let ownPID = getpid()
        let excludedWindows = content.windows.filter { win in
            excludedWindowIDs.contains(win.windowID) || (excludeOwnApp && win.owningApplication?.processID == ownPID)
        }

        let primaryFilter: SCContentFilter
        let targetPoints: CGSize
        let scale: CGFloat
        var sourceRect: CGRect?
        var targetDisplayForAllAudio: SCDisplay?
        let mode = source.mode

        switch source {
        case .display(let displayID):
            guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                throw RecordingError("未找到所选显示器，请刷新后重试。")
            }
            let screen = NSScreen.screens.first(where: { $0.captureID == displayID })
            scale = screen?.backingScaleFactor ?? 2.0
            targetPoints = CGSize(width: scDisplay.width, height: scDisplay.height)
            primaryFilter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
            targetDisplayForAllAudio = scDisplay

        case .region(let region):
            guard let scDisplay = content.displays.first(where: { $0.displayID == region.displayID }) else {
                throw RecordingError("选区所在的显示器已断开，请重新框选。")
            }
            let screen = NSScreen.screens.first(where: { $0.captureID == region.displayID })
            scale = screen?.backingScaleFactor ?? 2.0
            let clamped = RegionGeometry.clamp(region.rect, to: CGSize(width: scDisplay.width, height: scDisplay.height))
            sourceRect = clamped
            targetPoints = clamped.size
            primaryFilter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
            targetDisplayForAllAudio = scDisplay

        case .window(let filter):
            let rect = filter.contentRect
            let pointScale = CGFloat(filter.pointPixelScale)
            scale = pointScale > 0 ? pointScale : (NSScreen.main?.backingScaleFactor ?? 2.0)
            targetPoints = rect.size.width >= 2 && rect.size.height >= 2 ? rect.size : CGSize(width: 1280, height: 720)
            primaryFilter = filter
            targetDisplayForAllAudio = content.displays.first
        }

        let outputSize = options.pictureSize.dimensions(for: targetPoints, scale: scale)
        let useSecondarySystemAudio = (mode == .window) && options.systemAudio && !options.onlyWindowApplication

        let primaryConfig = SCStreamConfiguration()
        primaryConfig.width = outputSize.width
        primaryConfig.height = outputSize.height
        primaryConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.fps)))
        primaryConfig.queueDepth = 8
        primaryConfig.showsCursor = options.cursor
        primaryConfig.captureResolution = .best
        primaryConfig.preservesAspectRatio = true
        primaryConfig.capturesShadowsOnly = false
        primaryConfig.ignoreShadowsSingleWindow = (mode == .window)
        primaryConfig.ignoreGlobalClipSingleWindow = (mode == .window)
        primaryConfig.includeChildWindows = true
        // Leave shouldBeOpaque = false: on macOS 27.3, forcing shouldBeOpaque = true on
        // desktopIndependentWindow streams can intermittently swallow the hardware cursor.
        primaryConfig.shouldBeOpaque = false
        primaryConfig.backgroundColor = solidBackground
        primaryConfig.captureDynamicRange = .SDR

        // Apple's native click circle highlight requires BGRA pixel format.
        if options.clicks {
            primaryConfig.pixelFormat = kCVPixelFormatType_32BGRA
            primaryConfig.showMouseClicks = true
            primaryConfig.colorSpaceName = CGColorSpace.sRGB
        } else {
            primaryConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            primaryConfig.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
            primaryConfig.colorSpaceName = CGColorSpace.itur_709
        }

        if let sourceRect {
            primaryConfig.sourceRect = sourceRect
        }

        // Audio on primary stream:
        // - Display / Region: system audio directly on primary stream.
        // - Window + appOnly: system audio on desktop-independent window stream captures that app's audio.
        // - Window + allSystem: disable audio on primary stream and use secondary display audio stream below.
        primaryConfig.capturesAudio = options.systemAudio && !useSecondarySystemAudio
        primaryConfig.excludesCurrentProcessAudio = true
        primaryConfig.sampleRate = 48_000
        primaryConfig.channelCount = 2

        if options.microphone {
            primaryConfig.captureMicrophone = true
            if let micID = options.micID, !micID.isEmpty {
                primaryConfig.microphoneCaptureDeviceID = micID
            }
        } else {
            primaryConfig.captureMicrophone = false
        }

        let newSink = try MovieSink(size: outputSize, options: options, mode: mode)
        let primary = SCStream(filter: primaryFilter, configuration: primaryConfig, delegate: self)
        try primary.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if primaryConfig.capturesAudio {
            try primary.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if primaryConfig.captureMicrophone {
            try primary.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }

        var secondary: SCStream?
        if useSecondarySystemAudio, let hostDisplay = targetDisplayForAllAudio {
            let audioFilter = SCContentFilter(display: hostDisplay, excludingWindows: [])
            let audioConfig = SCStreamConfiguration()
            audioConfig.width = 2
            audioConfig.height = 2
            audioConfig.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            audioConfig.capturesAudio = true
            audioConfig.excludesCurrentProcessAudio = true
            audioConfig.sampleRate = 48_000
            audioConfig.channelCount = 2
            audioConfig.showsCursor = false
            let stream = SCStream(filter: audioFilter, configuration: audioConfig, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            secondary = stream
        }

        queue.sync {
            self.sink = newSink
            self.primaryStream = primary
            self.systemAudioStream = secondary
            self.eventHandler = onEvent
            self.isStopping = false
            self.activeSize = outputSize
            self.activeMode = mode
        }

        do {
            if let secondary {
                try await secondary.startCapture()
            }
            try await primary.startCapture()
        } catch {
            if let secondary { try? await secondary.stopCapture() }
            try? await primary.stopCapture()
            queue.sync {
                self.sink?.cancel()
                self.sink = nil
                self.primaryStream = nil
                self.systemAudioStream = nil
                self.eventHandler = nil
            }
            throw mapSCError(error)
        }

        startTickTimer()
        return outputSize
    }

    /// Updates excluded HUD windows mid-recording when the user opens/closes overlays or windows.
    func updateExcludedWindows(_ excludedWindowIDs: Set<CGWindowID>, forDisplayID displayID: CGDirectDisplayID) async {
        guard let stream = queue.sync(execute: { primaryStream }),
              queue.sync(execute: { activeMode != .window }) else { return }
        guard let content = try? await WindowCatalog.shareableContent(onScreenOnly: true),
              let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else { return }
        let excluded = content.windows.filter { excludedWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)
        try? await stream.updateContentFilter(filter)
    }

    func setPaused(_ paused: Bool) {
        let host = hostTimeSeconds()
        queue.async { [weak self] in
            self?.sink?.setPaused(paused, at: host)
        }
    }

    func stop(completion: @escaping (Result<SavedMovie, Error>) -> Void) {
        let host = hostTimeSeconds()
        let (primary, secondary) = queue.sync { () -> (SCStream?, SCStream?) in
            guard !isStopping else { return (nil, nil) }
            isStopping = true
            timer?.cancel()
            timer = nil
            return (primaryStream, systemAudioStream)
        }
        guard primary != nil || secondary != nil else {
            completion(.failure(RecordingError("当前没有进行中的录制。")))
            return
        }
        Task {
            if let primary { try? await primary.stopCapture() }
            if let secondary { try? await secondary.stopCapture() }
            self.queue.async { [weak self] in
                guard let self else { return }
                let activeSink = self.sink
                self.primaryStream = nil
                self.systemAudioStream = nil
                guard let activeSink else {
                    self.eventHandler = nil
                    completion(.failure(RecordingError("录制会话已结束。")))
                    return
                }
                activeSink.finish(at: host) { result in
                    self.sink = nil
                    self.eventHandler = nil
                    completion(result)
                }
            }
        }
    }

    func cancel(completion: (() -> Void)? = nil) {
        let (primary, secondary) = queue.sync { () -> (SCStream?, SCStream?) in
            guard !isStopping else { return (nil, nil) }
            isStopping = true
            timer?.cancel()
            timer = nil
            return (primaryStream, systemAudioStream)
        }
        Task {
            if let primary { try? await primary.stopCapture() }
            if let secondary { try? await secondary.stopCapture() }
            self.queue.async { [weak self] in
                guard let self else { return }
                self.sink?.cancel()
                self.sink = nil
                self.primaryStream = nil
                self.systemAudioStream = nil
                self.eventHandler = nil
                completion?()
            }
        }
    }

    private func startTickTimer() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 0.06, repeating: 0.06)
            t.setEventHandler { [weak self] in
                guard let self, !self.isStopping, let sink = self.sink else { return }
                do {
                    let stats = try sink.tick(at: hostTimeSeconds())
                    self.eventHandler?(.stats(stats))
                } catch {
                    self.handleFatalError(error.localizedDescription)
                }
            }
            self.timer = t
            t.resume()
        }
    }

    private func handleFatalError(_ message: String) {
        guard !isStopping else { return }
        let handler = eventHandler
        let primary = primaryStream
        let secondary = systemAudioStream
        isStopping = true
        timer?.cancel()
        timer = nil
        Task {
            if let primary { try? await primary.stopCapture() }
            if let secondary { try? await secondary.stopCapture() }
        }
        // Best-effort finalize what was already recorded, then report error.
        let host = hostTimeSeconds()
        if let activeSink = sink, activeSink.stats.videoFrames > 0 {
            activeSink.finish(at: host) { _ in
                self.sink = nil
                self.primaryStream = nil
                self.systemAudioStream = nil
                self.eventHandler = nil
                handler?(.stoppedUnexpectedly(message + "\n已尽力保存已录制的内容。"))
            }
        } else {
            sink?.cancel()
            sink = nil
            primaryStream = nil
            systemAudioStream = nil
            eventHandler = nil
            handler?(.stoppedUnexpectedly(message))
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        autoreleasepool {
            guard !isStopping, let sink else { return }
            // Ignore dummy video callbacks if SCK delivers any on the secondary audio stream.
            if stream === systemAudioStream && type != .audio { return }
            do {
                try sink.receive(sampleBuffer, type: type, at: hostTimeSeconds())
            } catch {
                handleFatalError(error.localizedDescription)
            }
        }
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in
            guard let self, !self.isStopping else { return }
            let friendly = self.mapSCError(error).localizedDescription
            self.handleFatalError(friendly)
        }
    }

    private func mapSCError(_ error: Error) -> RecordingError {
        let ns = error as NSError
        if ns.domain == SCStreamErrorDomain {
            switch ns.code {
            case SCStreamError.Code.userDeclined.rawValue:
                return RecordingError("未获得屏幕录制权限。请在“系统设置 › 隐私与安全性 › 屏幕与系统录音”中允许映声录屏，并重新打开应用。")
            case SCStreamError.Code.attemptToStartStreamState.rawValue,
                 SCStreamError.Code.attemptToStopStreamState.rawValue:
                return RecordingError("录制状态冲突，请稍候重试。")
            case SCStreamError.Code.noDisplayList.rawValue,
                 SCStreamError.Code.noCaptureSource.rawValue:
                return RecordingError("找不到要录制的显示器或窗口，可能已关闭或断开。")
            case SCStreamError.Code.systemStoppedStream.rawValue:
                return RecordingError("系统停止了录制（目标窗口可能已关闭，或显示器已断开）。")
            case SCStreamError.Code.userStopped.rawValue:
                return RecordingError("录制已被系统停止。")
            case SCStreamError.Code.failedApplicationConnectionInvalid.rawValue,
                 SCStreamError.Code.failedApplicationConnectionInterrupted.rawValue:
                return RecordingError("与目标窗口的连接已中断，可能目标应用已退出。")
            default:
                return RecordingError("录制失败：\(ns.localizedDescription)")
            }
        }
        return RecordingError(ns.localizedDescription)
    }
}
