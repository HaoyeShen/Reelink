import AppKit
import Carbon
import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @State private var recordingHotKey: HotKeyAction?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                storageCard
                shortcutsCard
                permissionsCard
                aboutCard
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private var storageCard: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                Label("保存与录制行为", systemImage: "folder.badge.gearshape")
                    .font(.system(size: 13, weight: .semibold))

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认保存目录")
                            .font(.system(size: 12, weight: .medium))
                        Text(controller.saveFolder.path)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("打开") { controller.openSaveFolder() }
                        .controlSize(.small)
                    Button("更改…") { controller.chooseSaveFolder() }
                        .controlSize(.small)
                }

                Divider().opacity(0.45)

                HStack {
                    Text("录制完成后")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker("", selection: $controller.postRecordAction) {
                        ForEach(PostRecordAction.allCases) { act in
                            Text(act.title).tag(act)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }

                Toggle("开始录制时自动隐藏主控制窗", isOn: $controller.hideMainWindowWhileRecording)
                    .font(.system(size: 12))
                Toggle("录制完成时播放提示音", isOn: $controller.playFinishSound)
                    .font(.system(size: 12))
            }
        }
    }

    private var shortcutsCard: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("全局快捷键", systemImage: "keyboard")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("恢复默认") {
                        recordingHotKey = nil
                        controller.resetHotKeys()
                    }
                    .controlSize(.small)
                }

                ForEach(HotKeyAction.allCases) { action in
                    HStack {
                        Text(action.title)
                            .font(.system(size: 12))
                        Spacer()
                        if let err = controller.hotKeyErrors[action] {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Brand.pause)
                                .help(err)
                        }
                        HotKeyRecorderButton(
                            combo: controller.settings.hotKey(for: action),
                            isRecording: recordingHotKey == action,
                            onStartRecording: { recordingHotKey = action },
                            onCapture: { combo in
                                recordingHotKey = nil
                                controller.updateHotKey(combo, for: action)
                            },
                            onCancel: { recordingHotKey = nil }
                        )
                    }
                }
            }
        }
    }

    private var permissionsCard: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("系统隐私权限", systemImage: "hand.raised.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("刷新状态") {
                        controller.permissions.refresh()
                    }
                    .controlSize(.small)
                }

                HStack {
                    Text("屏幕与系统录音")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    StatusPill(
                        text: controller.permissions.screenRecordingGranted ? "已授权" : "未授权",
                        color: controller.permissions.screenRecordingGranted ? Brand.systemAudio : Brand.pause
                    )
                    Button("打开设置") { controller.permissions.openScreenRecordingSettings() }
                        .controlSize(.small)
                }

                Divider().opacity(0.45)

                HStack {
                    Text("麦克风（可选）")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    StatusPill(
                        text: controller.permissions.microphoneState.label,
                        color: controller.permissions.microphoneState == .granted ? Brand.systemAudio : .secondary
                    )
                    Button("打开设置") { controller.permissions.openMicrophoneSettings() }
                        .controlSize(.small)
                }
            }
        }
    }

    private var aboutCard: some View {
        GlassCard(padding: 14) {
            HStack(spacing: 12) {
                BrandMark(size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text("映声录屏 1.0.0")
                        .font(.system(size: 13.5, weight: .semibold))
                    HStack(spacing: 6) {
                        StatusPill(text: "无广告", color: Brand.systemAudio)
                        StatusPill(text: "无水印", color: Brand.systemAudio)
                        StatusPill(text: "无时长限制", color: Brand.systemAudio)
                        StatusPill(text: "纯本地存储", color: Brand.selection)
                    }
                }
                Spacer()
            }
        }
    }
}

struct HotKeyRecorderButton: View {
    let combo: HotKeyCombo
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onCapture: (HotKeyCombo) -> Void
    let onCancel: () -> Void

    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                onCancel()
            } else {
                onStartRecording()
            }
        } label: {
            Text(isRecording ? "请按下组合键…" : combo.displayString)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isRecording ? Brand.selection : .primary)
                .frame(minWidth: 110)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Brand.selection.opacity(0.14) : Color.primary.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isRecording ? Brand.selection : Color.primary.opacity(0.12), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onChange(of: isRecording) { _, active in
            if active {
                startMonitor()
            } else {
                stopMonitor()
            }
        }
        .onDisappear { stopMonitor() }
    }

    private func startMonitor() {
        stopMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                onCancel()
                return nil
            }
            let mods = HotKeyCombo.modifiers(from: event.modifierFlags)
            guard mods != 0 else { return nil }
            onCapture(HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods))
            return nil
        }
    }

    private func stopMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
