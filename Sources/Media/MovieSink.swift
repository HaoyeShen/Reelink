import Foundation
import AVFoundation
import ScreenCaptureKit
import VideoToolbox

/// One instance per recording. All mutations run on the same serial queue as the stream callbacks.
final class MovieSink {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AVAssetWriterInput?
    private let systemDecoder = PCMDecoder()
    private let micDecoder = PCMDecoder()
    private let timeline = AudioTimeline()
    private let size: PixelSize
    private let options: CaptureOptions
    private let mode: CaptureMode
    private let partialURL: URL
    private let baseName: String

    private var startHost: Double?
    private var videoOffset = 0.0
    private var systemOffset: Double?
    private var micOffset: Double?
    private var pausedAt: Double?
    private var resumeBoundary: Double?
    private var skipped = 0.0
    private var lastVideoTime = -1.0
    private var lastPixelBuffer: CVPixelBuffer?
    private var meterUpdate = hostTimeSeconds()
    private var lastDiskCheck = hostTimeSeconds()
    private var pendingSound: [(PCMChunk, Double, SoundSource)] = []
    private(set) var stats = RecordingStats()
    private(set) var finishing = false

    init(size: PixelSize, options: CaptureOptions, mode: CaptureMode = .display) throws {
        self.size = size
        self.options = options
        self.mode = mode
        try options.folder.checkRecordingFolder()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        baseName = "映声 " + formatter.string(from: Date())
        partialURL = options.folder.appendingPathComponent(".映声录制中-\(UUID().uuidString).mp4")
        writer = try AVAssetWriter(outputURL: partialURL, fileType: .mp4)
        // Fragment periodically so a long recording has recoverable media even if interrupted.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        let codec = size.videoCodec
        let bitrate = min(
            100_000_000,
            max(1_500_000, Int(Double(size.width * size.height * options.fps) * (codec == .h264 ? 0.14 : 0.085)))
        )
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: options.fps,
            AVVideoMaxKeyFrameIntervalKey: options.fps * 2,
            AVVideoAllowFrameReorderingKey: false
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw RecordingError("当前分辨率无法编码，请尝试选择 1080p。")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        video.mediaTimeScale = 60_000
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(video) else { throw RecordingError("无法创建视频轨道。") }
        writer.add(video)
        if options.hasAudio {
            let soundSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let track = AVAssetWriterInput(mediaType: .audio, outputSettings: soundSettings)
            track.expectsMediaDataInRealTime = true
            guard writer.canAdd(track) else { throw RecordingError("无法创建立体声音轨。") }
            writer.add(track)
            audio = track
        } else {
            audio = nil
        }
        guard writer.startWriting() else { throw writer.error ?? RecordingError("无法开始写入视频。") }
    }

    private func elapsed(at host: Double) -> Double {
        guard let startHost else { return 0 }
        return max(0, (pausedAt ?? host) - startHost - skipped)
    }

    func setPaused(_ pause: Bool, at host: Double) {
        guard !finishing else { return }
        if pause && pausedAt == nil {
            pausedAt = host
            timeline.trim(after: elapsed(at: host))
            stats.levels = SoundLevels()
            pendingSound.removeAll()
        } else if !pause, let previous = pausedAt {
            if startHost != nil { skipped += max(0, host - previous) }
            pausedAt = nil
            resumeBoundary = host
            timeline.resetContinuity()
            systemDecoder.reset()
            micDecoder.reset()
        }
    }

    func receive(_ sample: CMSampleBuffer, type: SCStreamOutputType, at host: Double) throws {
        guard !finishing, pausedAt == nil, sample.isValid, sample.dataReadiness == .ready else { return }
        let rawTime = sample.presentationTimeStamp.seconds
        guard rawTime.isFinite else { return }
        switch type {
        case .screen:
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]], let raw = attachments.first?[.status] as? Int,
                let status = SCFrameStatus(rawValue: raw), status != .complete && status != .started { return }
            guard let image = sample.imageBuffer else { return }
            if startHost == nil {
                if abs(rawTime - host) > 0.65 { videoOffset = host - rawTime }
                startHost = rawTime + videoOffset
                writer.startSession(atSourceTime: .zero)
                for (chunk, time, source) in pendingSound {
                    store(chunk, atHost: time, source: source)
                }
                pendingSound.removeAll()
            }
            let timestamp = rawTime + videoOffset
            if let boundary = resumeBoundary, timestamp < boundary { return }
            let t = max(0, timestamp - (startHost ?? host) - skipped)
            lastPixelBuffer = image
            if video.isReadyForMoreMediaData {
                try appendVideo(image, at: t)
            } else {
                stats.droppedFrames += 1
            }
        case .audio, .microphone:
            guard audio != nil else { return }
            let isSystem = type == .audio
            guard isSystem ? options.systemAudio : options.microphone else { return }
            let chunk = try (isSystem ? systemDecoder : micDecoder).decode(sample)
            guard !chunk.samples.isEmpty else { return }
            // Some input devices use a device-relative clock instead of the host clock.
            let duration = Double(chunk.samples.count) / AudioTimeline.rate
            var offset = (isSystem ? systemOffset : micOffset) ?? 0
            if abs(rawTime + offset - host) > 0.8 {
                offset = host - duration - rawTime
            }
            if isSystem { systemOffset = offset } else { micOffset = offset }
            let hostPTS = rawTime + offset
            let source: SoundSource = isSystem ? .system : .microphone
            if startHost == nil {
                pendingSound.append((chunk, hostPTS, source))
                pendingSound.removeAll { $0.1 < host - 0.8 }
            } else {
                store(chunk, atHost: hostPTS, source: source)
            }
        @unknown default: break
        }
    }

    private func store(_ chunk: PCMChunk, atHost timestamp: Double, source: SoundSource) {
        guard let startHost else { return }
        let boundary = max(startHost, resumeBoundary ?? startHost)
        let trim = max(0, Int(((boundary - timestamp) * AudioTimeline.rate).rounded()))
        guard trim < chunk.samples.count else { return }
        let begin = timestamp - startHost - skipped + Double(trim) / AudioTimeline.rate
        let samples = trim == 0 ? chunk.samples : Array(chunk.samples.dropFirst(trim))
        timeline.put(samples, at: begin, from: source)
        let level = SoundLevels.normalized(chunk.peak)
        if source == .system {
            stats.levels.system = max(stats.levels.system, level)
            stats.levels.systemPeak = max(stats.levels.systemPeak, chunk.peak)
            stats.heardSystem = stats.heardSystem || chunk.peak > 0.0005
        } else {
            stats.levels.microphone = max(stats.levels.microphone, level)
            stats.levels.microphonePeak = max(stats.levels.microphonePeak, chunk.peak)
            stats.heardMic = stats.heardMic || chunk.peak > 0.0005
        }
    }

    private func appendVideo(_ image: CVPixelBuffer, at seconds: Double) throws {
        guard seconds - lastVideoTime > 1.0 / 60_000 else { return }
        let time = CMTime(seconds: seconds, preferredTimescale: 60_000)
        guard pixels.append(image, withPresentationTime: time) else {
            throw writer.error ?? RecordingError("视频写入失败，请检查磁盘空间或降低分辨率。")
        }
        lastVideoTime = time.seconds
        stats.videoFrames += 1
    }

    private func writeSound(until seconds: Double, final: Bool = false) throws {
        guard let audio else { return }
        let target = Int64((max(0, seconds) * AudioTimeline.rate).rounded())
        if target - timeline.cursor > 3 * 48_000 {
            throw RecordingError("音轨写入速度不足，已尝试保留此前录制的内容。请将保存位置改为本地磁盘。")
        }
        let deadline = hostTimeSeconds() + 3
        while target > timeline.cursor {
            guard writer.status == .writing else { throw writer.error ?? RecordingError("音轨写入中断。") }
            if !audio.isReadyForMoreMediaData {
                if !final { return }
                guard hostTimeSeconds() < deadline else { throw RecordingError("等待音频编码器超时。") }
                Thread.sleep(forTimeInterval: 0.003)
                continue
            }
            let frames = min(1024, Int(target - timeline.cursor))
            if !final && frames < 1024 { return }
            let buffer = try timeline.take(count: frames)
            guard audio.append(buffer) else { throw writer.error ?? RecordingError("音轨编码失败。") }
        }
    }

    func tick(at host: Double) throws -> RecordingStats {
        guard !finishing else { return stats }
        guard writer.status == .writing else { throw writer.error ?? RecordingError("录制已因写入错误中断。") }
        guard startHost != nil else { return stats }
        stats.elapsed = elapsed(at: host)
        if pausedAt == nil {
            // ScreenCaptureKit delivers idle frames on a static desktop. Repeat the last complete
            // image so video duration and fragments continue to follow the audio clock.
            if let image = lastPixelBuffer, stats.elapsed - lastVideoTime > 0.75,
               video.isReadyForMoreMediaData {
                try appendVideo(image, at: max(0, stats.elapsed - 0.1))
            }
            try writeSound(until: stats.elapsed - 0.22)
        }
        if host - lastDiskCheck > 3.5 {
            lastDiskCheck = host
            try options.folder.checkAvailableSpace(minimum: 128 * 1024 * 1024)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: partialURL.path),
               let bytes = attrs[.size] as? Int64 {
                stats.fileBytes = bytes
            }
        }
        if host - meterUpdate > 0.06 {
            stats.levels.system *= 0.80
            stats.levels.microphone *= 0.80
            stats.levels.systemPeak *= 0.80
            stats.levels.microphonePeak *= 0.80
            meterUpdate = host
        }
        return stats
    }

    func cancel() {
        guard !finishing else { return }
        finishing = true
        lastPixelBuffer = nil
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: partialURL)
    }

    func finish(at host: Double, completion: @escaping (Result<SavedMovie, Error>) -> Void) {
        guard !finishing else { return }
        guard startHost != nil, let image = lastPixelBuffer, stats.videoFrames > 0 else {
            cancel()
            completion(.failure(RecordingError("没有收到画面。请保持目标窗口可见，检查屏幕录制权限后重试。")))
            return
        }
        finishing = true
        let duration = max(0.1, elapsed(at: host), lastVideoTime + 1.0 / Double(options.fps))
        stats.elapsed = duration
        do {
            if pausedAt == nil && duration - lastVideoTime > 0.04 && video.isReadyForMoreMediaData {
                try appendVideo(image, at: max(lastVideoTime + 1.0 / 60_000, duration - 1.0 / Double(options.fps)))
            }
            try writeSound(until: duration, final: true)
            guard writer.status == .writing else { throw writer.error ?? RecordingError("视频未正常写入。") }
            writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 60_000))
            video.markAsFinished()
            audio?.markAsFinished()
            lastPixelBuffer = nil
            writer.finishWriting { [self] in
                guard writer.status == .completed else {
                    completion(.failure(saveError(writer.error)))
                    return
                }
                do {
                    let url = try publish()
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                       let bytes = attrs[.size] as? Int64 {
                        stats.fileBytes = bytes
                    }
                    completion(.success(SavedMovie(url: url, size: size, stats: stats, options: options, mode: mode)))
                } catch {
                    completion(.failure(saveError(error)))
                }
            }
        } catch {
            completion(.failure(saveError(error)))
        }
    }

    private func saveError(_ error: Error?) -> RecordingError {
        var message = error?.localizedDescription ?? "保存录制出现错误。"
        if FileManager.default.fileExists(atPath: partialURL.path) {
            message += "\n临时文件位于 \(partialURL.path)，可能只包含部分录制。"
        }
        return RecordingError(message)
    }

    private func publish() throws -> URL {
        let files = FileManager.default
        for number in 1...999 {
            let suffix = number == 1 ? "" : " (\(number))"
            let destination = options.folder.appendingPathComponent(baseName + suffix + ".mp4")
            if files.fileExists(atPath: destination.path) { continue }
            try files.moveItem(at: partialURL, to: destination)
            return destination
        }
        throw RecordingError("同名文件过多，请更换保存位置。")
    }
}
