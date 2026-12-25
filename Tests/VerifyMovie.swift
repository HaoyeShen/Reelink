import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

struct AudioVerificationReport {
    let sampleRate: Double
    let channels: Int
    let totalFrames: Int
    let duration: Double
    let rmsDB: Double
    let peakDB: Double
    let nonSilentRatio: Double
    let frequencyMagnitudes: [Double: Double] // Hz -> normalized magnitude (0..1 relative to peak)
    let firstActiveAudioSec: Double?
    let lastActiveAudioSec: Double?
}

struct VideoVerificationReport {
    let width: Int
    let height: Int
    let codec: String
    let frameCount: Int
    let duration: Double
    let firstPTS: Double
    let lastPTS: Double
    let maxGapSec: Double
    let sampleFrameColors: [(time: Double, topLeft: (r: Double, g: Double, b: Double), topRight: (r: Double, g: Double, b: Double), bottomLeft: (r: Double, g: Double, b: Double), bottomRight: (r: Double, g: Double, b: Double))]
}

struct MovieVerificationReport {
    let url: URL
    let fileSize: Int64
    let assetDuration: Double
    let isPlayable: Bool
    let video: VideoVerificationReport?
    let audio: AudioVerificationReport?
}

enum MovieVerifier {
    static func fourCCString(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
    }

    /// Computes Goertzel tone energy amplitude at target frequency across mono samples.
    static func goertzelAmplitude(samples: [Float], sampleRate: Double, frequency: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let k = Int((0.5 + (Double(samples.count) * frequency) / sampleRate))
        let w = (2.0 * .pi * Double(k)) / Double(samples.count)
        let cosine = cos(w)
        let coeff = 2.0 * cosine
        var q0 = 0.0, q1 = 0.0, q2 = 0.0
        for x in samples {
            q0 = coeff * q1 - q2 + Double(x)
            q2 = q1
            q1 = q0
        }
        let magSq = q1 * q1 + q2 * q2 - q1 * q2 * coeff
        return (2.0 * sqrt(max(0, magSq))) / Double(samples.count)
    }

    static func sampleRGB(pixelBuffer: CVPixelBuffer, normX: Double, normY: Double) -> (r: Double, g: Double, b: Double) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let x = min(w - 1, max(0, Int(Double(w) * normX)))
        let y = min(h - 1, max(0, Int(Double(h) * normY)))
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return (0, 0, 0) }
        let ptr = base.assumingMemoryBound(to: UInt8.self).advanced(by: y * bpr + x * 4)
        // 32BGRA
        return (Double(ptr[2]) / 255.0, Double(ptr[1]) / 255.0, Double(ptr[0]) / 255.0)
    }

    static func verify(url: URL, targetFrequencies: [Double] = [440, 660, 880, 990]) async throws -> MovieVerificationReport {
        let asset = AVURLAsset(url: url)
        let isPlayable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration).seconds
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        // Video decode
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        var videoReport: VideoVerificationReport?
        if let vTrack = videoTracks.first {
            let naturalSize = try await vTrack.load(.naturalSize)
            let formats = try await vTrack.load(.formatDescriptions)
            let codec = formats.first.map { fourCCString(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: vTrack,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            )
            reader.add(output)
            reader.startReading()

            var frameCount = 0
            var firstPTS = -1.0
            var lastPTS = 0.0
            var maxGap = 0.0
            var prevPTS: Double?
            var samples: [(Double, (Double, Double, Double), (Double, Double, Double), (Double, Double, Double), (Double, Double, Double))] = []

            while let sbuf = output.copyNextSampleBuffer() {
                let pts = CMSampleBufferGetPresentationTimeStamp(sbuf).seconds
                if firstPTS < 0 { firstPTS = pts }
                if let p = prevPTS { maxGap = max(maxGap, pts - p) }
                prevPTS = pts
                lastPTS = pts
                frameCount += 1

                if let pb = CMSampleBufferGetImageBuffer(sbuf),
                   (frameCount == 1 || frameCount % 30 == 0) {
                    samples.append((
                        pts,
                        sampleRGB(pixelBuffer: pb, normX: 0.25, normY: 0.25),
                        sampleRGB(pixelBuffer: pb, normX: 0.75, normY: 0.25),
                        sampleRGB(pixelBuffer: pb, normX: 0.25, normY: 0.75),
                        sampleRGB(pixelBuffer: pb, normX: 0.75, normY: 0.75)
                    ))
                }
            }
            let vDur = max(0, lastPTS - max(0, firstPTS))
            videoReport = VideoVerificationReport(
                width: Int(naturalSize.width),
                height: Int(naturalSize.height),
                codec: codec,
                frameCount: frameCount,
                duration: vDur,
                firstPTS: max(0, firstPTS),
                lastPTS: lastPTS,
                maxGapSec: maxGap,
                sampleFrameColors: samples
            )
        }

        // Audio decode
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var audioReport: AudioVerificationReport?
        if let aTrack = audioTracks.first {
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: aTrack, outputSettings: settings)
            reader.add(output)
            reader.startReading()

            var mono: [Float] = []
            var sumSq = 0.0
            var peak: Float = 0
            var nonSilentFrames = 0
            var firstActive: Double?
            var lastActive: Double?
            let sr = 48_000.0

            while let sbuf = output.copyNextSampleBuffer() {
                let count = CMSampleBufferGetNumSamples(sbuf)
                guard count > 0, let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
                var length = 0
                var dataPtr: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
                      let dataPtr else { continue }
                let floats = UnsafeRawPointer(dataPtr).assumingMemoryBound(to: Float.self)
                let frameOffset = mono.count
                for i in 0..<count {
                    let l = floats[i * 2]
                    let r = floats[i * 2 + 1]
                    let m = 0.5 * (l + r)
                    mono.append(m)
                    let a = max(abs(l), abs(r))
                    peak = max(peak, a)
                    sumSq += Double(m * m)
                    if a > 0.004 {
                        nonSilentFrames += 1
                        let t = Double(frameOffset + i) / sr
                        if firstActive == nil { firstActive = t }
                        lastActive = t
                    }
                }
            }

            let rms = mono.isEmpty ? 0 : sqrt(sumSq / Double(mono.count))
            let rmsDB = 20.0 * log10(max(rms, 1e-9))
            let peakDB = 20.0 * log10(max(Double(peak), 1e-9))
            let ratio = mono.isEmpty ? 0 : Double(nonSilentFrames) / Double(mono.count)

            var mags: [Double: Double] = [:]
            for f in targetFrequencies {
                mags[f] = goertzelAmplitude(samples: mono, sampleRate: sr, frequency: f)
            }

            audioReport = AudioVerificationReport(
                sampleRate: sr,
                channels: 2,
                totalFrames: mono.count,
                duration: Double(mono.count) / sr,
                rmsDB: rmsDB,
                peakDB: peakDB,
                nonSilentRatio: ratio,
                frequencyMagnitudes: mags,
                firstActiveAudioSec: firstActive,
                lastActiveAudioSec: lastActive
            )
        }

        return MovieVerificationReport(
            url: url,
            fileSize: fileSize,
            assetDuration: duration,
            isPlayable: isPlayable,
            video: videoReport,
            audio: audioReport
        )
    }

    /// Finds the time window inside decoded PCM samples where a frequency burst is strongest.
    static func findToneBurstWindow(url: URL, frequency: Double, windowSec: Double = 0.05) async throws -> (start: Double, end: Double)? {
        let asset = AVURLAsset(url: url)
        guard let aTrack = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: aTrack, outputSettings: settings)
        reader.add(output)
        reader.startReading()
        var mono: [Float] = []
        while let sbuf = output.copyNextSampleBuffer() {
            let count = CMSampleBufferGetNumSamples(sbuf)
            guard count > 0, let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
                  let ptr else { continue }
            let floats = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            for i in 0..<count { mono.append(0.5 * (floats[i * 2] + floats[i * 2 + 1])) }
        }
        let step = Int(48_000 * windowSec)
        guard mono.count >= step else { return nil }
        var first: Double?
        var last: Double?
        var idx = 0
        while idx + step <= mono.count {
            let slice = Array(mono[idx..<(idx + step)])
            let amp = goertzelAmplitude(samples: slice, sampleRate: 48_000, frequency: frequency)
            if amp > 0.04 {
                let t = Double(idx) / 48_000.0
                if first == nil { first = t }
                last = t + windowSec
            }
            idx += step
        }
        if let f = first, let l = last { return (f, l) }
        return nil
    }
}
