import Carbon
import Foundation

/// Global hotkey manager built on Carbon RegisterEventHotKey.
/// Requires ZERO Accessibility or Input Monitoring permissions on macOS.
final class HotKeyManager {
    static let signature: OSType = 0x59534C50 // 'YSLP' (映声录屏)
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private var onTrigger: ((HotKeyAction) -> Void)?

    init() {
        installHandler()
    }

    deinit {
        unregisterAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    func configure(settings: SettingsStore, onTrigger: @escaping (HotKeyAction) -> Void) -> [HotKeyAction: String] {
        self.onTrigger = onTrigger
        unregisterAll()
        var errors: [HotKeyAction: String] = [:]
        for action in HotKeyAction.allCases {
            let combo = settings.hotKey(for: action)
            if let error = register(action: action, combo: combo) {
                errors[action] = error
            }
        }
        return errors
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == HotKeyManager.signature,
                      let action = HotKeyAction(rawValue: hotKeyID.id) else {
                    return noErr
                }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onTrigger?(action)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPointer,
            &handlerRef
        )
    }

    private func register(action: HotKeyAction, combo: HotKeyCombo) -> String? {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[action] = ref
            return nil
        }
        return "快捷键 \(combo.displayString) 可能与其他应用冲突（错误码 \(status)）。"
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
