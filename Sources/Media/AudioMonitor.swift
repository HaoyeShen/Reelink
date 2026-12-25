import AVFoundation
import Foundation
import ScreenCaptureKit

/// Lightweight live level monitor for pre-recording checks (zero files written to disk).
/// Uses a tiny 2×2 audio-only ScreenCaptureKit stream for system audio and/or mic so
/// the user sees real bouncing meters before hitting Record.
final class AudioMonitor: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.yingsheng.recorder.monitor", qos: .userInitiated)
    private var stream: SCStream?
    private let sysDecoder = PCMDecoder()
    private let micDecoder = PCMDecoder()
    private var onLevels: ((SoundLevels) -> Void)?
    private var levels = SoundLevels()
    private var decayTimer: DispatchSourceTimer?
    private var testPlayerProcess: Process?
    private var testToneURL: URL?

    var isRunning: Bool {
        queue.sync { stream != nil }
    }

    func start(systemAudio: Bool, microphone: Bool, micID: String?, onLevels: @escaping (SoundLevels) -> Void) async throws {
        await stop()
        guard systemAudio || microphone else { return }
        let content = try await WindowCatalog.shareableContent(onScreenOnly: true)
        guard let display = content.displays.first else {
            throw RecordingError("未找到可用的显示器用于声音监听。")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        if microphone {
            config.captureMicrophone = true
            if let micID, !micID.isEmpty {
                config.microphoneCaptureDeviceID = micID
            }
        } else {
            config.captureMicrophone = false
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        if systemAudio {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if microphone {
            try scStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }

        queue.sync {
            self.onLevels = onLevels
            self.stream = scStream
            self.levels = SoundLevels()
        }

        do {
            try await scStream.startCapture()
        } catch {
            queue.sync {
                self.stream = nil
                self.onLevels = nil
            }
            throw error
        }

        queue.async { [weak self] in
            guard let self else { return }
            self.decayTimer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 0.06, repeating: 0.06)
            t.setEventHandler { [weak self] in
                guard let self, self.stream != nil else { return }
                self.levels.system *= 0.80
                self.levels.microphone *= 0.80
                self.levels.systemPeak *= 0.80
                self.levels.microphonePeak *= 0.80
                self.onLevels?(self.levels)
            }
            self.decayTimer = t
            t.resume()
        }
    }

    func stop() async {
        let old = queue.sync { () -> SCStream? in
            decayTimer?.cancel()
            decayTimer = nil
            let s = stream
            stream = nil
            onLevels = nil
            levels = SoundLevels()
            return s
        }
        if let old {
            try? await old.stopCapture()
        }
    }

    /// Generates a gentle 3-note chime WAV and plays it via `/usr/bin/afplay` so it comes from
    /// an EXTERNAL process — proving zero-driver ScreenCaptureKit system audio capture works!
    func playExternalTestChime() {
        stopTestChime()
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("yingsheng-test-chime.wav")
            try Self.writeTestChimeWAV(to: url)
            testToneURL = url
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            proc.arguments = ["-v", "0.35", url.path]
            proc.terminationHandler = { [weak self] _ in
                self?.testPlayerProcess = nil
            }
            try proc.run()
            testPlayerProcess = proc
        } catch {
            // Silently ignore if afplay unavailable.
        }
    }

    func stopTestChime() {
        if let proc = testPlayerProcess, proc.isRunning {
            proc.terminate()
        }
        testPlayerProcess = nil
    }

    static func writeTestChimeWAV(to url: URL, frequencies: [Double] = [523.25, 659.25, 783.99], noteDuration: Double = 0.28, volume: Double = 0.22) throws {
        let sampleRate = 48_000.0
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 2, interleaved: true)!
        let totalFrames = AVAudioFrameCount(sampleRate * Double(frequencies.count) * noteDuration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
            throw RecordingError("无法生成测试音缓冲区。")
        }
        buffer.frameLength = totalFrames
        let int16 = buffer.int16ChannelData![0]
        let framesPerNote = Int(sampleRate * noteDuration)
        for (idx, freq) in frequencies.enumerated() {
            let start = idx * framesPerNote
            for i in 0..<framesPerNote {
                let frame = start + i
                guard frame < Int(totalFrames) else { break }
                let t = Double(i) / sampleRate
                let attack = min(1.0, t / 0.015)
                let release = min(1.0, max(0.0, (noteDuration - t) / 0.08))
                let env = attack * release
                let sample = sin(2.0 * .pi * freq * t) * volume * env
                let val = Int16(max(-1.0, min(1.0, sample)) * 32767.0)
                int16[frame * 2] = val
                int16[frame * 2 + 1] = val
            }
        }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try file.write(from: buffer)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        autoreleasepool {
            guard self.stream === stream, sampleBuffer.isValid, sampleBuffer.dataReadiness == .ready else { return }
            switch type {
            case .audio:
                if let chunk = try? sysDecoder.decode(sampleBuffer) {
                    let level = SoundLevels.normalized(chunk.peak)
                    levels.system = max(levels.system, level)
                    levels.systemPeak = max(levels.systemPeak, chunk.peak)
                    onLevels?(levels)
                }
            case .microphone:
                if let chunk = try? micDecoder.decode(sampleBuffer) {
                    let level = SoundLevels.normalized(chunk.peak)
                    levels.microphone = max(levels.microphone, level)
                    levels.microphonePeak = max(levels.microphonePeak, chunk.peak)
                    onLevels?(levels)
                }
            default:
                break
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in
            self?.decayTimer?.cancel()
            self?.decayTimer = nil
            self?.stream = nil
            self?.onLevels = nil
        }
    }
}
