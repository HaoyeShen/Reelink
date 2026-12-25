import AppKit
import AVFoundation
import ScreenCaptureKit

enum WindowCatalog {
    static func currentDisplays() -> [DisplayEntry] {
        let mainID = CGMainDisplayID()
        return NSScreen.screens.map { screen in
            let id = screen.captureID
            return DisplayEntry(
                id: id,
                name: screen.captureName,
                framePoints: screen.frame,
                scale: screen.backingScaleFactor,
                isMain: id == mainID,
                isBuiltin: CGDisplayIsBuiltin(id) != 0
            )
        }
    }

    static func shareableContent(onScreenOnly: Bool = true) async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: onScreenOnly)
    }

    static func listWindows(excludingOwnPID: pid_t = getpid()) async throws -> [WindowEntry] {
        let content = try await shareableContent(onScreenOnly: true)
        let ignoredBundles: Set<String> = [
            "com.apple.controlcenter",
            "com.apple.notificationcenterui",
            "com.apple.WindowManager",
            "com.apple.dock",
            "com.apple.Spotlight",
            "com.apple.screencaptureui"
        ]
        var result: [WindowEntry] = []
        for win in content.windows {
            guard win.windowLayer == 0 else { continue }
            guard win.frame.width >= 100, win.frame.height >= 80 else { continue }
            guard let app = win.owningApplication else { continue }
            guard app.processID != excludingOwnPID else { continue }
            if ignoredBundles.contains(app.bundleIdentifier) { continue }
            let appName = app.applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
            if appName.isEmpty { continue }
            result.append(
                WindowEntry(
                    id: win.windowID,
                    title: win.title ?? "",
                    appName: appName,
                    bundleID: app.bundleIdentifier,
                    pid: app.processID,
                    frame: win.frame,
                    isOnScreen: win.isOnScreen,
                    scWindow: win
                )
            )
        }
        return result
    }

    static func thumbnail(for window: SCWindow, maxWidth: CGFloat = 480) async -> NSImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let ratio = window.frame.height > 0 ? window.frame.width / window.frame.height : 16.0 / 9.0
        let width = max(64, Int(min(maxWidth, window.frame.width * 1.5)))
        let height = max(48, Int(CGFloat(width) / max(0.2, ratio)))
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.captureResolution = .nominal
        config.colorSpaceName = CGColorSpace.sRGB
        guard let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    static func displayThumbnail(for displayID: CGDirectDisplayID, maxWidth: CGFloat = 520) async -> NSImage? {
        guard let content = try? await shareableContent(onScreenOnly: true),
              let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            return nil
        }
        let ownPID = getpid()
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: ownWindows)
        let ratio = scDisplay.height > 0 ? CGFloat(scDisplay.width) / CGFloat(scDisplay.height) : 16.0 / 10.0
        let width = max(120, Int(maxWidth))
        let height = max(75, Int(CGFloat(width) / max(0.2, ratio)))
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.showsCursor = false
        config.captureResolution = .nominal
        config.colorSpaceName = CGColorSpace.sRGB
        guard let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    static func audioInputDevices() -> [AudioDeviceInfo] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        return session.devices.map {
            AudioDeviceInfo(id: $0.uniqueID, name: $0.localizedName, isDefault: $0.uniqueID == defaultID)
        }
    }
}
