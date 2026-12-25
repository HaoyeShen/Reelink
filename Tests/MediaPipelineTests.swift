import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

var failures = 0
func check(_ cond: Bool, _ label: String) {
    if cond {
        print("  [PASS] \(label)")
    } else {
        print("  [FAIL] \(label)")
        failures += 1
    }
}

func makeBGRAFrame(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
        &pb
    )
    let buffer = pb!
    CVPixelBufferLockBaseAddress(buffer, [])
    let bpr = CVPixelBufferGetBytesPerRow(buffer)
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        let row = base.advanced(by: y * bpr)
        for x in 0..<width {
            row[x * 4 + 0] = b
            row[x * 4 + 1] = g
            row[x * 4 + 2] = r
            row[x * 4 + 3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

func makeSampleBuffer(pixelBuffer: CVPixelBuffer, pts: Double) -> CMSampleBuffer {
    var fmt: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &fmt)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
    var sbuf: CMSampleBuffer?
    CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt!, sampleTiming: &timing, sampleBufferOut: &sbuf)
    return sbuf!
}

func makeToneSampleBuffer(freq: Double, amp: Float, sampleRate: Double = 48_000, frames: Int = 1024, startSample: Int, pts: Double) -> CMSampleBuffer {
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
    buf.frameLength = AVAudioFrameCount(frames)
    let l = buf.floatChannelData![0]
    let r = buf.floatChannelData![1]
    for i in 0..<frames {
        let t = Double(startSample + i) / sampleRate
        let v = Float(sin(2.0 * .pi * freq * t)) * amp
        l[i] = v
        r[i] = v
    }
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)), presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
    var sbuf: CMSampleBuffer?
    CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt.formatDescription, sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sbuf)
    CMSampleBufferSetDataBufferFromAudioBufferList(sbuf!, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: buf.audioBufferList)
    return sbuf!
}

@main
struct TestRunner {
    static func main() async {
        print("=== 1. PictureSize Tests ===")
        let orig = PictureSize.original.dimensions(for: CGSize(width: 1512, height: 982), scale: 2)
        check(orig == PixelSize(width: 3024, height: 1964), "Original Retina 3024x1964 preserved (got \(orig))")
        let p1080 = PictureSize.fullHD.dimensions(for: CGSize(width: 1512, height: 982), scale: 2)
        check(p1080.width <= 1920 && p1080.height <= 1080 && p1080.width % 2 == 0 && p1080.height % 2 == 0, "1080p aspect-fit even (\(p1080))")
        let small = PictureSize.fullHD.dimensions(for: CGSize(width: 400, height: 300), scale: 1)
        check(small == PixelSize(width: 400, height: 300), "Does not upscale small region (\(small))")
        let portrait = PictureSize.hd.dimensions(for: CGSize(width: 900, height: 1600), scale: 2)
        check(portrait.height <= 1280 && portrait.width <= 720, "Portrait 720p aspect-fit (\(portrait))")

        print("=== 2. RegionGeometry Tests ===")
        let local = CGRect(x: 100, y: 200, width: 500, height: 300) // bottom-left y=200..500 on 982h
        let src = RegionGeometry.localAppKitToSourceRect(local, displaySize: CGSize(width: 1512, height: 982))
        check(src == CGRect(x: 100, y: 482, width: 500, height: 300), "Local AppKit -> SCK flip (\(src))")
        let back = RegionGeometry.sourceRectToLocalAppKit(src, displaySize: CGSize(width: 1512, height: 982))
        check(back == local, "Round-trip SCK -> Local AppKit (\(back))")
        let secondaryScreen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let globalRect = CGRect(x: -1820, y: 100, width: 640, height: 360)
        let reg = RegionGeometry.globalAppKitToRegion(globalRect, screenFrame: secondaryScreen, displayID: 99)
        check(reg.rect == CGRect(x: 100, y: 620, width: 640, height: 360), "Multi-display negative X offset (\(reg.rect))")
        let restoredGlobal = RegionGeometry.regionToGlobalAppKit(reg, screenFrame: secondaryScreen)
        check(restoredGlobal == globalRect, "Multi-display round-trip (\(restoredGlobal))")
        let clamped = RegionGeometry.clamp(CGRect(x: -50, y: 950, width: 3000, height: 10), to: CGSize(width: 1512, height: 982))
        check(clamped.minX >= 0 && clamped.maxX <= 1512 && clamped.maxY <= 982 && clamped.height >= RegionGeometry.minimumSide, "Clamp keeps region valid (\(clamped))")

        print("=== 3. AudioTimeline Tests ===")
        let tl = AudioTimeline()
        let ones = [StereoFrame](repeating: StereoFrame(0.6, 0.6), count: 1000)
        tl.put(ones, at: 0, from: .system)
        tl.put(ones, at: 0, from: .microphone) // sums to 1.2 -> must be softly limited < 1.0
        tl.put(ones, at: 1.0, from: .system)
        tl.trim(after: 0.5)
        let out = try! tl.take(count: 512)
        let dataPtr = CMBlockBufferGetDataPointer(CMSampleBufferGetDataBuffer(out)!, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: nil)
        var rawPtr: UnsafeMutablePointer<Int8>?
        CMBlockBufferGetDataPointer(CMSampleBufferGetDataBuffer(out)!, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &rawPtr)
        let samples = UnsafeRawPointer(rawPtr!).assumingMemoryBound(to: StereoFrame.self)
        check(dataPtr == kCMBlockBufferNoErr && samples[0].x > 0.85 && samples[0].x < 1.0, "Soft peak limiter caps 1.2 -> \(samples[0].x)")

        print("=== 4. MovieSink Synthetic End-to-End (Mixed Audio + Pause Excision + Static Tail + AV Sync) ===")
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("yingsheng-unit-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let opts = CaptureOptions(pictureSize: .original, fps: 30, cursor: true, clicks: false, systemAudio: true, onlyWindowApplication: false, microphone: true, micID: nil, folder: tmpDir)
        let sink = try! MovieSink(size: PixelSize(width: 640, height: 360), options: opts, mode: .display)

        let baseHost = hostTimeSeconds()
        let blueFrame = makeBGRAFrame(width: 640, height: 360, r: 30, g: 120, b: 230)
        let greenFrame = makeBGRAFrame(width: 640, height: 360, r: 30, g: 220, b: 100)

        var sysSample = 0
        var micSample = 0
        // Segment 1: 0.0s .. 2.0s (Blue video + 440 Hz system tone; 880 Hz mic tone starts at 1.0s)
        for i in 0..<60 {
            let t = Double(i) / 30.0
            let host = baseHost + t
            try! sink.receive(makeSampleBuffer(pixelBuffer: t >= 1.0 ? greenFrame : blueFrame, pts: host), type: .screen, at: host)
            if i % 1 == 0 {
                let sFrames = 1600
                try! sink.receive(makeToneSampleBuffer(freq: 440, amp: 0.25, frames: sFrames, startSample: sysSample, pts: host), type: .audio, at: host)
                sysSample += sFrames
                if t >= 1.0 {
                    try! sink.receive(makeToneSampleBuffer(freq: 880, amp: 0.22, frames: sFrames, startSample: micSample, pts: host), type: .microphone, at: host)
                    micSample += sFrames
                }
            }
            if i % 3 == 0 { _ = try! sink.tick(at: host) }
            try? await Task.sleep(for: .milliseconds(8))
        }

        // Pause for 3.0 seconds (host jumps from +2.0 to +5.0)
        sink.setPaused(true, at: baseHost + 2.0)
        _ = try! sink.tick(at: baseHost + 3.5)
        sink.setPaused(false, at: baseHost + 5.0)

        // Segment 2: 5.0s .. 6.2s (Green video + 440 Hz system tone + 880 Hz mic tone)
        for i in 0..<36 {
            let host = baseHost + 5.0 + Double(i) / 30.0
            try! sink.receive(makeSampleBuffer(pixelBuffer: greenFrame, pts: host), type: .screen, at: host)
            try! sink.receive(makeToneSampleBuffer(freq: 440, amp: 0.25, frames: 1600, startSample: sysSample, pts: host), type: .audio, at: host)
            try! sink.receive(makeToneSampleBuffer(freq: 880, amp: 0.22, frames: 1600, startSample: micSample, pts: host), type: .microphone, at: host)
            sysSample += 1600
            micSample += 1600
            if i % 3 == 0 { _ = try! sink.tick(at: host) }
            try? await Task.sleep(for: .milliseconds(8))
        }

        // Static tail: 6.2s .. 8.0s (no new video frames! audio keeps going; MovieSink.tick must repeat last frame!)
        for k in 1...18 {
            let host = baseHost + 6.2 + Double(k) * 0.1
            try! sink.receive(makeToneSampleBuffer(freq: 440, amp: 0.25, frames: 4800, startSample: sysSample, pts: host - 0.1), type: .audio, at: host)
            sysSample += 4800
            _ = try! sink.tick(at: host)
            try? await Task.sleep(for: .milliseconds(8))
        }

        // Total active duration expected: ~5.0s (2.0 + 1.2 + 1.8), NOT 8.0s!
        let saved: SavedMovie = try! await withCheckedThrowingContinuation { cont in
            sink.finish(at: baseHost + 8.0) { cont.resume(with: $0) }
        }

        let report = try! await MovieVerifier.verify(url: saved.url, targetFrequencies: [440, 880, 1200])
        check(report.isPlayable, "MP4 is playable by AVFoundation/QuickTime")
        if let v = report.video {
            check(v.width == 640 && v.height == 360, "Video dimensions 640x360 (got \(v.width)x\(v.height))")
            check(v.codec == "avc1", "H.264 codec avc1 (got \(v.codec))")
            check(abs(report.assetDuration - 5.0) < 0.45, "Pause excised: duration ~5.0s (got \(String(format: "%.2f", report.assetDuration))s)")
            check(v.lastPTS > 4.2, "Static tail frames repeated up to \(String(format: "%.2f", v.lastPTS))s (frames=\(v.frameCount), dropped=\(saved.stats.droppedFrames))")
        } else {
            check(false, "Missing video track!")
        }

        if let a = report.audio {
            check(a.rmsDB > -25.0, "Mixed audio is non-silent (RMS \(String(format: "%.1f", a.rmsDB)) dBFS, Peak \(String(format: "%.1f", a.peakDB)) dBFS)")
            let m440 = a.frequencyMagnitudes[440] ?? 0
            let m880 = a.frequencyMagnitudes[880] ?? 0
            let m1200 = a.frequencyMagnitudes[1200] ?? 0
            check(m440 > 0.08 && m880 > 0.05 && m1200 < 0.01, "440Hz(\(String(format: "%.3f", m440))) & 880Hz(\(String(format: "%.3f", m880))) mixed cleanly; noise 1200Hz(\(String(format: "%.4f", m1200)))")
            if let burst = try! await MovieVerifier.findToneBurstWindow(url: saved.url, frequency: 880) {
                check(abs(burst.start - 1.0) < 0.12, "A/V sync: 880Hz mic burst starts at \(String(format: "%.2f", burst.start))s (expected 1.00s)")
            } else {
                check(false, "880Hz burst window not found")
            }
        } else {
            check(false, "Missing audio track!")
        }

        // Cleanup
        print("=== 5. HistoryStore Tests ===")
        let histURL = tmpDir.appendingPathComponent("history.json")
        await MainActor.run {
            let store = HistoryStore(fileURL: histURL)
            let item = store.add(movie: saved)
            check(store.items.count == 1 && item.exists, "HistoryStore adds & persists movie")
            try! store.rename(item: item, to: "测试重命名")
            check(store.items.first?.fileName == "测试重命名" && store.items.first?.exists == true, "HistoryStore rename works")
            store.delete(item: store.items.first!, moveToTrash: false)
            check(store.items.isEmpty, "HistoryStore delete removes entry & file")
        }
        try? FileManager.default.removeItem(at: tmpDir)

        print(failures == 0 ? "\nALL TESTS PASSED!" : "\n\(failures) TEST(S) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
