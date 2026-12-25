import AVFoundation
import CoreMedia

/// ScreenCaptureKit emits stereo system audio and device-native microphone audio.
/// Normalize both to one 48 kHz stereo time base before mixing.
typealias StereoFrame = SIMD2<Float>

struct PCMChunk {
    let samples: [StereoFrame]
    let peak: Float
    let rms: Float
}

final class PCMDecoder {
    private var converter: AVAudioConverter?
    private var conversionFormat: AVAudioFormat?

    func reset() {
        converter?.reset()
    }

    func decode(_ sample: CMSampleBuffer) throws -> PCMChunk {
        guard let description = sample.formatDescription else { throw RecordingError("音频格式数据缺失。") }
        let source = AVAudioFormat(cmAudioFormatDescription: description)
        guard source.channelCount > 0, source.sampleRate > 0, sample.numSamples > 0,
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { throw RecordingError("无法读取输入设备的音频格式。") }
        input.frameLength = input.frameCapacity
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample,
            at: 0,
            frameCount: Int32(sample.numSamples),
            into: input.mutableAudioBufferList
        )
        guard copyStatus == noErr else {
            throw RecordingError("无法读取音频采样（错误码 \(copyStatus)），请检查所选设备。")
        }

        let normalized: AVAudioPCMBuffer
        if source.commonFormat == .pcmFormatFloat32 && !source.isInterleaved &&
            source.sampleRate == AudioTimeline.rate && source.channelCount <= 2 {
            normalized = input
        } else {
            let targetChannels: AVAudioChannelCount = source.channelCount >= 2 ? 2 : 1
            if converter?.inputFormat != source {
                guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                              sampleRate: AudioTimeline.rate,
                                              channels: targetChannels, interleaved: false),
                      let newConverter = AVAudioConverter(from: source, to: fmt) else {
                    throw RecordingError("音频设备不支持转换为 48 kHz，请更换输入设备。")
                }
                newConverter.primeMethod = .none
                if source.channelCount > 2 {
                    newConverter.channelMap = [0, 1]
                }
                converter = newConverter
                conversionFormat = fmt
            }
            let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * AudioTimeline.rate / source.sampleRate)) + 64
            guard let converter, let conversionFormat,
                  let output = AVAudioPCMBuffer(pcmFormat: conversionFormat, frameCapacity: capacity) else {
                throw RecordingError("无法创建音频转换缓冲区。")
            }
            var sent = false
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, ioStatus in
                if sent {
                    ioStatus.pointee = .noDataNow
                    return nil
                }
                sent = true
                ioStatus.pointee = .haveData
                return input
            }
            if let conversionError { throw conversionError }
            guard status != .error else { throw RecordingError("音频转换失败。") }
            normalized = output
        }
        guard let channels = normalized.floatChannelData else { throw RecordingError("无法读取音频通道。") }
        let left = channels[0]
        let right = normalized.format.channelCount > 1 ? channels[1] : channels[0]
        let count = Int(normalized.frameLength)
        guard count > 0 else { return PCMChunk(samples: [], peak: 0, rms: 0) }
        var peak: Float = 0
        var sumSq: Double = 0
        var frames = [StereoFrame](repeating: .zero, count: count)
        for i in 0..<count {
            let l = left[i]
            let r = right[i]
            frames[i] = StereoFrame(l, r)
            peak = max(peak, abs(l), abs(r))
            sumSq += Double(l * l + r * r)
        }
        let rms = Float(sqrt(sumSq / Double(count * 2)))
        return PCMChunk(samples: frames, peak: peak, rms: rms)
    }
}

enum SoundSource { case system, microphone }

/// All calls are serialized on the capture queue. A short look-ahead accepts asynchronous
/// callbacks from either input, including a completely silent or temporarily absent source.
final class AudioTimeline {
    static let rate = 48_000.0
    static let timescale: CMTimeScale = 48_000
    private static let capacity = 48_000 * 4
    private static let interleavedFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                                         channels: 2, interleaved: true)!.formatDescription
    private var ring = Array(repeating: StereoFrame.zero, count: capacity)
    private(set) var cursor: Int64 = 0
    private var systemEnd: Int64?
    private var micEnd: Int64?

    func resetContinuity() {
        systemEnd = nil
        micEnd = nil
    }

    func put(_ samples: [StereoFrame], at seconds: Double, from source: SoundSource) {
        guard seconds.isFinite, !samples.isEmpty else { return }
        var start = Int64((seconds * Self.rate).rounded())
        let previous = source == .system ? systemEnd : micEnd
        // Small clock jitter should never introduce periodic silence or double a sample.
        if let previous, abs(start - previous) < 96 { start = previous }
        let end = start + Int64(samples.count)
        guard end > cursor, start < cursor + Int64(Self.capacity) else { return }
        if source == .system { systemEnd = end } else { micEnd = end }
        let lo = max(0, Int(cursor - start))
        let hi = min(samples.count, Int(cursor + Int64(Self.capacity) - start))
        guard hi > lo else { return }
        for index in lo..<hi {
            let destination = (Int(start) + index) % Self.capacity
            ring[destination] += samples[index]
        }
    }

    func trim(after seconds: Double) {
        let start = max(cursor, Int64((seconds * Self.rate).rounded()))
        let end = min(cursor + Int64(Self.capacity), max(systemEnd ?? 0, micEnd ?? 0))
        if end > start {
            for frame in start..<end { ring[Int(frame) % Self.capacity] = .zero }
        }
        resetContinuity()
    }

    /// Smoothly limit coincident loud peaks, keeping normal levels unchanged.
    private func limit(_ x: Float) -> Float {
        let a = abs(x)
        if a < 0.85 { return x }
        return (x < 0 ? -1 : 1) * (0.85 + 0.15 * tanh((a - 0.85) / 0.15))
    }

    func take(count: Int) throws -> CMSampleBuffer {
        let bytes = count * MemoryLayout<StereoFrame>.stride
        var storage: UnsafeMutablePointer<Int8>?
        var block: CMBlockBuffer?
        guard count > 0, count <= Self.capacity,
              CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                    blockLength: bytes, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                    offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
                    blockBufferOut: &block) == kCMBlockBufferNoErr, let block,
              CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &storage) == kCMBlockBufferNoErr, let storage else {
            throw RecordingError("无法分配音频写入缓冲区。")
        }
        let frames = UnsafeMutableRawPointer(storage).assumingMemoryBound(to: StereoFrame.self)
        for i in 0..<count {
            let index = (Int(cursor) + i) % Self.capacity
            let f = ring[index]
            frames[i] = StereoFrame(limit(f.x), limit(f.y))
            ring[index] = .zero
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Self.timescale),
                                        presentationTimeStamp: CMTime(value: cursor, timescale: Self.timescale),
                                        decodeTimeStamp: .invalid)
        var size = MemoryLayout<StereoFrame>.stride
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                    formatDescription: Self.interleavedFormat, sampleCount: count,
                    sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                    sampleSizeEntryCount: 1, sampleSizeArray: &size,
                    sampleBufferOut: &result) == noErr, let result else {
            throw RecordingError("无法封装音频采样。")
        }
        cursor += Int64(count)
        return result
    }
}
