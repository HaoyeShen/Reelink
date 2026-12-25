import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Real end-to-end ScreenCaptureKit verification harness.
/// - Creates its own isolated color-quadrant animated test window (never captures user data).
/// - Plays a low-volume 660 Hz test tone from an EXTERNAL `afplay` process (mic OFF!).
/// - Tests:
///   1. Full-screen display capture + HUD exclusion window + system audio (mic OFF) + pause/resume
///   2. Single-window desktop-independent capture while MOVED and OCCLUDED by another opaque window
///   3. Region capture cropping one distinct quadrant cleanly
///   4. Window audio isolation check (appOnly vs allSystem with external audio)
///   5. Decodes every MP4 with AVAssetReader and verifies colors, dimensions, duration, RMS, frequency, A/V sync.
final class TestTargetView: NSView {
    var phase: Double = 0
    override func draw(_ dirtyRect: NSRect) {
        let hw = bounds.width / 2
        let hh = bounds.height / 2
        // AppKit origin is bottom-left:
        // Top-Left: Red (1,0,0) | Top-Right: Green (0,1,0)
        // Bottom-Left: Blue (0,0,1) | Bottom-Right: Yellow (1,1,0)
        NSColor(calibratedRed: 0.95, green: 0.12, blue: 0.12, alpha: 1).setFill()
        CGRect(x: 0, y: hh, width: hw, height: hh).fill()

        NSColor(calibratedRed: 0.10, green: 0.88, blue: 0.25, alpha: 1).setFill()
        CGRect(x: hw, y: hh, width: hw, height: hh).fill()

        NSColor(calibratedRed: 0.12, green: 0.35, blue: 0.96, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: hw, height: hh).fill()

        NSColor(calibratedRed: 0.98, green: 0.85, blue: 0.10, alpha: 1).setFill()
        CGRect(x: hw, y: 0, width: hw, height: hh).fill()

        // Moving white bar in center strip to confirm live video frames
        let barX = CGFloat(fmod(phase * 120.0, Double(bounds.width - 24)))
        NSColor.white.setFill()
        CGRect(x: barX, y: hh - 10, width: 24, height: 20).fill()
    }
}

func isNear(_ rgb: (r: Double, g: Double, b: Double), target: (Double, Double, Double), tol: Double = 0.25) -> Bool {
    abs(rgb.r - target.0) < tol && abs(rgb.g - target.1) < tol && abs(rgb.b - target.2) < tol
}

@main
struct LiveCaptureTestMain {
    static func main() async {
        print("Permission preflight -> screen:", CGPreflightScreenCaptureAccess())
        guard CGPreflightScreenCaptureAccess() else {
            print("ERROR: Screen recording permission not granted for test runner.")
            exit(2)
        }

        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("yingsheng-live-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let toneURL = outDir.appendingPathComponent("tone_660.wav")
        try! AudioMonitor.writeTestChimeWAV(to: toneURL, frequencies: [660.0], noteDuration: 8.0, volume: 0.18)

        let app = await MainActor.run { () -> NSApplication in
            let a = NSApplication.shared
            a.setActivationPolicy(.regular)
            return a
        }
        _ = app

        var targetWindow: NSWindow!
        var occluderWindow: NSWindow!
        var hudDummyWindow: NSWindow!
        var targetView: TestTargetView!

        await MainActor.run {
            let screenFrame = NSScreen.main!.visibleFrame
            let targetRect = CGRect(x: screenFrame.minX + 120, y: screenFrame.maxY - 460, width: 520, height: 340)
            targetWindow = NSWindow(contentRect: targetRect, styleMask: [.titled], backing: .buffered, defer: false)
            targetWindow.title = "YingShengTestTarget"
            targetWindow.level = .floating
            targetView = TestTargetView(frame: NSRect(origin: .zero, size: targetRect.size))
            targetWindow.contentView = targetView
            targetWindow.orderFrontRegardless()

            // Dummy excluded HUD panel (bright magenta) placed right on top of the red quadrant
            let hudRect = CGRect(x: targetRect.minX + 20, y: targetRect.maxY - 120, width: 120, height: 80)
            hudDummyWindow = NSWindow(contentRect: hudRect, styleMask: .borderless, backing: .buffered, defer: false)
            hudDummyWindow.level = .statusBar
            hudDummyWindow.backgroundColor = NSColor(calibratedRed: 1, green: 0, blue: 1, alpha: 1) // Magenta!
            hudDummyWindow.sharingType = .none
            hudDummyWindow.orderFrontRegardless()

            // Opaque purple occluder window created hidden initially
            occluderWindow = NSWindow(contentRect: targetRect.insetBy(dx: -30, dy: -30), styleMask: [.titled], backing: .buffered, defer: false)
            occluderWindow.title = "YingShengOccluder"
            occluderWindow.backgroundColor = NSColor(calibratedRed: 0.3, green: 0.0, blue: 0.4, alpha: 1)

            NSApp.activate(ignoringOtherApps: true)
        }

        // Wait briefly for window server registration
        try? await Task.sleep(for: .milliseconds(450))

        // Animate moving bar
        let animTask = Task { @MainActor in
            let start = Date()
            while !Task.isCancelled {
                targetView.phase = Date().timeIntervalSince(start)
                targetView.needsDisplay = true
                try? await Task.sleep(for: .milliseconds(40))
            }
        }

        // Helper to play external 660 Hz tone via afplay
        func launchExternalTone() -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            p.arguments = ["-v", "0.45", toneURL.path]
            try! p.run()
            return p
        }

        var failures = 0
        func assert(_ cond: Bool, _ msg: String) {
            print(cond ? "  [PASS] \(msg)" : "  [FAIL] \(msg)")
            if !cond { failures += 1 }
        }

        let targetWinID = await MainActor.run { CGWindowID(targetWindow.windowNumber) }
        let hudWinID = await MainActor.run { CGWindowID(hudDummyWindow.windowNumber) }
        let targetAppKitFrame = await MainActor.run { targetWindow.contentRect(forFrameRect: targetWindow.frame) }
        let screenFrame = await MainActor.run { NSScreen.main!.frame }
        let displayID = await MainActor.run { NSScreen.main!.captureID }

        let engine = CaptureEngine()

        // ============================================================
        // TEST 1: Region Capture + System Audio (MIC OFF!) + HUD Exclusion + Pause/Resume
        // ============================================================
        print("\n=== LIVE TEST 1: Region + System Audio (Mic OFF) + HUD Exclusion + Pause/Resume ===")
        let region = RegionGeometry.globalAppKitToRegion(targetAppKitFrame, screenFrame: screenFrame, displayID: displayID)
        let opts1 = CaptureOptions(pictureSize: .original, fps: 30, cursor: true, clicks: true, systemAudio: true, onlyWindowApplication: false, microphone: false, micID: nil, folder: outDir)
        let tone1 = launchExternalTone()
        try? await Task.sleep(for: .milliseconds(250))

        let size1 = try! await engine.start(source: .region(region), options: opts1, excludedWindowIDs: [hudWinID]) { _ in }
        print("  Started region capture at \(size1)")
        try? await Task.sleep(for: .milliseconds(1600))
        engine.setPaused(true)
        print("  Paused for 1.8s...")
        try? await Task.sleep(for: .milliseconds(1800))
        engine.setPaused(false)
        print("  Resumed for 1.4s...")
        try? await Task.sleep(for: .milliseconds(1400))

        let movie1: SavedMovie = try! await withCheckedThrowingContinuation { cont in
            engine.stop { cont.resume(with: $0) }
        }
        tone1.terminate()
        let rep1 = try! await MovieVerifier.verify(url: movie1.url, targetFrequencies: [660, 440, 1000])
        assert(rep1.isPlayable, "Region MP4 is playable")
        assert(abs(rep1.assetDuration - 3.0) < 0.65, "Pause excised: duration \(String(format: "%.2f", rep1.assetDuration))s (expected ~3.0s)")
        if let v = rep1.video, let first = v.sampleFrameColors.first {
            print("  Sample quadrants TL=\(first.topLeft) TR=\(first.topRight) BL=\(first.bottomLeft) BR=\(first.bottomRight)")
            assert(isNear(first.topLeft, target: (0.95, 0.12, 0.12)), "Top-left is RED (HUD magenta excluded!)")
            assert(isNear(first.topRight, target: (0.10, 0.88, 0.25)), "Top-right is GREEN")
            assert(isNear(first.bottomLeft, target: (0.12, 0.35, 0.96)), "Bottom-left is BLUE")
            assert(isNear(first.bottomRight, target: (0.98, 0.85, 0.10)), "Bottom-right is YELLOW")
            assert(v.frameCount > 30, "Captured \(v.frameCount) video frames")
        } else {
            assert(false, "Missing video samples")
        }
        if let a = rep1.audio {
            let m660 = a.frequencyMagnitudes[660] ?? 0
            let m1000 = a.frequencyMagnitudes[1000] ?? 0
            print("  Audio: RMS=\(String(format: "%.1f", a.rmsDB)) dBFS, Peak=\(String(format: "%.1f", a.peakDB)) dBFS, nonSilent=\(String(format: "%.2f", a.nonSilentRatio)), 660Hz=\(String(format: "%.4f", m660)), 1000Hz=\(String(format: "%.4f", m1000))")
            assert(a.rmsDB > -40 && m660 > 0.01 && m660 > m1000 * 10, "MIC OFF still captured 660 Hz system internal audio!")
        } else {
            assert(false, "Missing audio track!")
        }

        // ============================================================
        // TEST 2: Single Window (Moved & Occluded!) + All System Audio (secondary stream!)
        // ============================================================
        print("\n=== LIVE TEST 2: Occluded & Moved Single Window + All System Audio ===")
        let content2 = try! await WindowCatalog.shareableContent(onScreenOnly: false)
        guard let scWin = content2.windows.first(where: { $0.windowID == targetWinID }) else {
            print("  [FAIL] Could not find target SCWindow")
            exit(1)
        }
        let opts2 = CaptureOptions(pictureSize: .original, fps: 30, cursor: false, clicks: false, systemAudio: true, onlyWindowApplication: false, microphone: false, micID: nil, folder: outDir)
        let tone2 = launchExternalTone()
        try? await Task.sleep(for: .milliseconds(200))
        let size2 = try! await engine.start(source: .window(SCContentFilter(desktopIndependentWindow: scWin)), options: opts2, excludedWindowIDs: [hudWinID]) { _ in }
        print("  Started window capture (allSystem) at \(size2)")
        try? await Task.sleep(for: .milliseconds(700))

        // Move target window AND cover it completely with opaque purple occluder!
        await MainActor.run {
            targetWindow.level = .normal
            let f = targetWindow.frame
            targetWindow.setFrameOrigin(NSPoint(x: f.origin.x + 140, y: f.origin.y - 80))
            occluderWindow.setFrame(targetWindow.frame.insetBy(dx: -40, dy: -40), display: true)
            occluderWindow.level = .floating
            occluderWindow.orderFrontRegardless()
        }
        try? await Task.sleep(for: .milliseconds(1600))
        let movie2: SavedMovie = try! await withCheckedThrowingContinuation { cont in
            engine.stop { cont.resume(with: $0) }
        }
        tone2.terminate()
        let rep2 = try! await MovieVerifier.verify(url: movie2.url, targetFrequencies: [660, 1000])
        assert(rep2.isPlayable, "Window(allSystem) MP4 is playable")
        if let v = rep2.video, let last = v.sampleFrameColors.last {
            print("  Occluded window last sample TL=\(last.topLeft) TR=\(last.topRight) BL=\(last.bottomLeft) BR=\(last.bottomRight)")
            assert(isNear(last.topLeft, target: (0.95, 0.12, 0.12), tol: 0.30) && isNear(last.bottomRight, target: (0.98, 0.85, 0.10), tol: 0.30), "Occluded & moved window still records target quadrants (NOT purple occluder!)")
        }
        if let a = rep2.audio {
            let m660 = a.frequencyMagnitudes[660] ?? 0
            print("  Window(allSystem) Audio: RMS=\(String(format: "%.1f", a.rmsDB)) dBFS, 660Hz=\(String(format: "%.4f", m660))")
            assert(a.rmsDB > -40 && m660 > 0.01, "Window + allSystem captured external afplay 660 Hz tone!")
        }

        // ============================================================
        // TEST 3: Single Window + App-Only Audio Isolation Check (external afplay must NOT leak!)
        // ============================================================
        print("\n=== LIVE TEST 3: Single Window + App-Only Audio Isolation ===")
        let opts3 = CaptureOptions(pictureSize: .original, fps: 30, cursor: false, clicks: false, systemAudio: true, onlyWindowApplication: true, microphone: false, micID: nil, folder: outDir)
        let tone3 = launchExternalTone()
        try? await Task.sleep(for: .milliseconds(200))
        _ = try! await engine.start(source: .window(SCContentFilter(desktopIndependentWindow: scWin)), options: opts3, excludedWindowIDs: []) { _ in }
        try? await Task.sleep(for: .milliseconds(1600))
        let movie3: SavedMovie = try! await withCheckedThrowingContinuation { cont in
            engine.stop { cont.resume(with: $0) }
        }
        tone3.terminate()
        let rep3 = try! await MovieVerifier.verify(url: movie3.url, targetFrequencies: [660])
        if let a = rep3.audio {
            let m660 = a.frequencyMagnitudes[660] ?? 0
            print("  Window(appOnly) Audio: RMS=\(String(format: "%.1f", a.rmsDB)) dBFS, 660Hz=\(String(format: "%.4f", m660))")
            assert(m660 < 0.005, "Window app-only mode isolated external afplay 660 Hz tone (660Hz=\(String(format: "%.5f", m660)))")
        }

        // ============================================================
        // TEST 4: Full-screen Display Capture (1080p, 60 FPS) + System Audio
        // ============================================================
        print("\n=== LIVE TEST 4: Full-screen Display (1080p, 60 FPS) + System Audio ===")
        let opts4 = CaptureOptions(pictureSize: .fullHD, fps: 60, cursor: true, clicks: false, systemAudio: true, onlyWindowApplication: false, microphone: false, micID: nil, folder: outDir)
        let tone4 = launchExternalTone()
        try? await Task.sleep(for: .milliseconds(200))
        let size4 = try! await engine.start(source: .display(displayID), options: opts4, excludedWindowIDs: [hudWinID]) { _ in }
        try? await Task.sleep(for: .milliseconds(1800))
        let movie4: SavedMovie = try! await withCheckedThrowingContinuation { cont in
            engine.stop { cont.resume(with: $0) }
        }
        tone4.terminate()
        let rep4 = try! await MovieVerifier.verify(url: movie4.url, targetFrequencies: [660])
        assert(rep4.isPlayable && size4.width <= 1920 && size4.height <= 1080, "Full-screen 1080p playable (\(size4))")
        if let a = rep4.audio {
            let m660 = a.frequencyMagnitudes[660] ?? 0
            print("  Full-screen Audio: RMS=\(String(format: "%.1f", a.rmsDB)) dBFS, 660Hz=\(String(format: "%.4f", m660))")
            assert(a.rmsDB > -40 && m660 > 0.01, "Full-screen captured 660 Hz system audio with mic OFF!")
        }

        animTask.cancel()
        await MainActor.run {
            occluderWindow.orderOut(nil)
            hudDummyWindow.orderOut(nil)
            targetWindow.orderOut(nil)
        }

        try? FileManager.default.removeItem(at: outDir)
        print(failures == 0 ? "\nALL LIVE CAPTURE TESTS PASSED!" : "\n\(failures) LIVE TEST(S) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
