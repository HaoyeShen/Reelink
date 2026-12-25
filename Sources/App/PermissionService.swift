import AppKit
import AVFoundation
import CoreGraphics

enum PermissionState: Equatable {
    case granted
    case denied
    case notDetermined

    var label: String {
        switch self {
        case .granted: return "已授权"
        case .denied: return "未授权"
        case .notDetermined: return "待授权"
        }
    }
}

@MainActor
final class PermissionService: ObservableObject {
    @Published private(set) var screenRecordingGranted = false
    @Published private(set) var microphoneState: PermissionState = .notDetermined

    init() {
        refresh()
    }

    func refresh() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            microphoneState = .granted
        case .denied, .restricted:
            microphoneState = .denied
        case .notDetermined:
            microphoneState = .notDetermined
        @unknown default:
            microphoneState = .notDetermined
        }
    }

    @discardableResult
    func requestScreenRecording() -> Bool {
        let granted = CGRequestScreenCaptureAccess()
        refresh()
        return granted
    }

    func requestMicrophone() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .audio)
        if current == .authorized {
            refresh()
            return true
        }
        if current == .denied || current == .restricted {
            refresh()
            return false
        }
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
        return granted
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}
