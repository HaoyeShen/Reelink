import AppKit
import Carbon
import Foundation

struct HotKeyCombo: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let startStopDefault = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(controlKey | shiftKey | cmdKey)
    )
    static let pauseResumeDefault = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_P),
        modifiers: UInt32(controlKey | shiftKey | cmdKey)
    )
    static let regionDefault = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(controlKey | shiftKey | cmdKey)
    )
    static let windowDefault = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_W),
        modifiers: UInt32(controlKey | shiftKey | cmdKey)
    )

    var displayString: String {
        var out = ""
        if modifiers & UInt32(controlKey) != 0 { out += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { out += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { out += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { out += "⌘" }
        out += Self.keyLabel(for: keyCode)
        return out
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C", UInt32(kVK_ANSI_D): "D",
            UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F", UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H",
            UInt32(kVK_ANSI_I): "I", UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_P): "P",
            UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R", UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T",
            UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2", UInt32(kVK_ANSI_3): "3",
            UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5", UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7",
            UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_9): "9",
            UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Escape): "Esc",
            UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
            UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
            UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12"
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }
}

enum HotKeyAction: UInt32, CaseIterable, Identifiable {
    case startStop = 1
    case pauseResume = 2
    case pickRegion = 3
    case pickWindow = 4

    var id: Self { self }
    var title: String {
        switch self {
        case .startStop: return "开始 / 停止录制"
        case .pauseResume: return "暂停 / 继续录制"
        case .pickRegion: return "框选区域录制"
        case .pickWindow: return "选择窗口录制"
        }
    }
}

final class SettingsStore {
    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    var captureMode: CaptureMode {
        get { defaults.string(forKey: "captureMode").flatMap(CaptureMode.init) ?? .display }
        set { defaults.set(newValue.rawValue, forKey: "captureMode") }
    }

    var pictureSize: PictureSize {
        get { defaults.string(forKey: "pictureSize").flatMap(PictureSize.init) ?? .original }
        set { defaults.set(newValue.rawValue, forKey: "pictureSize") }
    }

    var fps: Int {
        get {
            let v = defaults.integer(forKey: "fps")
            return (v == 60) ? 60 : 30
        }
        set { defaults.set(newValue == 60 ? 60 : 30, forKey: "fps") }
    }

    var showCursor: Bool {
        get { defaults.object(forKey: "showCursor") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showCursor") }
    }

    var showClicks: Bool {
        get { defaults.object(forKey: "showClicks") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showClicks") }
    }

    var systemAudio: Bool {
        get { defaults.object(forKey: "systemAudio") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "systemAudio") }
    }

    var microphone: Bool {
        get { defaults.object(forKey: "microphone") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "microphone") }
    }

    var selectedMicID: String? {
        get { defaults.string(forKey: "selectedMicID") }
        set { defaults.set(newValue, forKey: "selectedMicID") }
    }

    var windowAudioScope: WindowAudioScope {
        get { defaults.string(forKey: "windowAudioScope").flatMap(WindowAudioScope.init) ?? .allSystem }
        set { defaults.set(newValue.rawValue, forKey: "windowAudioScope") }
    }

    var countdown: CountdownSeconds {
        get {
            guard defaults.object(forKey: "countdown") != nil else { return .three }
            return CountdownSeconds(rawValue: defaults.integer(forKey: "countdown")) ?? .three
        }
        set { defaults.set(newValue.rawValue, forKey: "countdown") }
    }

    var postRecordAction: PostRecordAction {
        get { defaults.string(forKey: "postRecordAction").flatMap(PostRecordAction.init) ?? .openHistory }
        set { defaults.set(newValue.rawValue, forKey: "postRecordAction") }
    }

    var saveFolder: URL {
        get {
            if let path = defaults.string(forKey: "saveFolder"), !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return .defaultRecordings
        }
        set { defaults.set(newValue.path, forKey: "saveFolder") }
    }

    var savedRegion: Region? {
        get {
            guard let data = defaults.data(forKey: "savedRegion") else { return nil }
            return try? decoder.decode(Region.self, from: data)
        }
        set {
            if let newValue, let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: "savedRegion")
            } else {
                defaults.removeObject(forKey: "savedRegion")
            }
        }
    }

    var hideMainWindowWhileRecording: Bool {
        get { defaults.object(forKey: "hideMainWindowWhileRecording") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hideMainWindowWhileRecording") }
    }

    var showCountdownBeep: Bool {
        get { defaults.object(forKey: "showCountdownBeep") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "showCountdownBeep") }
    }

    var playFinishSound: Bool {
        get { defaults.object(forKey: "playFinishSound") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "playFinishSound") }
    }

    func hotKey(for action: HotKeyAction) -> HotKeyCombo {
        if let data = defaults.data(forKey: "hotkey.\(action.rawValue)"),
           let combo = try? decoder.decode(HotKeyCombo.self, from: data) {
            return combo
        }
        switch action {
        case .startStop: return .startStopDefault
        case .pauseResume: return .pauseResumeDefault
        case .pickRegion: return .regionDefault
        case .pickWindow: return .windowDefault
        }
    }

    func setHotKey(_ combo: HotKeyCombo, for action: HotKeyAction) {
        if let data = try? encoder.encode(combo) {
            defaults.set(data, forKey: "hotkey.\(action.rawValue)")
        }
    }

    func resetHotKeys() {
        for action in HotKeyAction.allCases {
            defaults.removeObject(forKey: "hotkey.\(action.rawValue)")
        }
    }
}
