import SwiftUI

struct PermissionSheetView: View {
    @ObservedObject var controller: AppController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                BrandMark(size: 40)
                Text("系统权限")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
            }

            VStack(spacing: 10) {
                permissionRow(
                    icon: "display.and.arrow.down",
                    iconColor: Brand.record,
                    title: "屏幕与系统录音",
                    granted: controller.permissions.screenRecordingGranted,
                    statusLabel: controller.permissions.screenRecordingGranted ? "已授权" : "未授权",
                    primaryTitle: "请求授权",
                    onPrimary: {
                        controller.permissions.requestScreenRecording()
                        if !controller.permissions.screenRecordingGranted {
                            controller.permissions.openScreenRecordingSettings()
                        }
                    },
                    onSettings: {
                        controller.permissions.openScreenRecordingSettings()
                    }
                )

                permissionRow(
                    icon: "mic.fill",
                    iconColor: Brand.micAudio,
                    title: "麦克风（可选）",
                    granted: controller.permissions.microphoneState == .granted,
                    statusLabel: controller.permissions.microphoneState.label,
                    primaryTitle: "允许麦克风",
                    onPrimary: {
                        Task {
                            let ok = await controller.permissions.requestMicrophone()
                            if !ok { controller.permissions.openMicrophoneSettings() }
                        }
                    },
                    onSettings: {
                        controller.permissions.openMicrophoneSettings()
                    }
                )
            }

            HStack {
                Button {
                    Task { await controller.refreshAllSources() }
                } label: {
                    Label("重新检测", systemImage: "arrow.clockwise")
                }
                Spacer()
                Button(controller.permissions.screenRecordingGranted ? "开始使用" : "稍后再说") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
        .onAppear {
            controller.permissions.refresh()
        }
    }

    private func permissionRow(
        icon: String,
        iconColor: Color,
        title: String,
        granted: Bool,
        statusLabel: String,
        primaryTitle: String,
        onPrimary: @escaping () -> Void,
        onSettings: @escaping () -> Void
    ) -> some View {
        GlassCard(padding: 13, highlighted: granted, highlightColor: Brand.systemAudio) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 16))
                        .foregroundStyle(iconColor)
                }

                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    StatusPill(text: statusLabel, color: granted ? Brand.systemAudio : Brand.pause)
                }

                Spacer(minLength: 8)

                if !granted {
                    HStack(spacing: 6) {
                        Button("打开设置", action: onSettings)
                            .controlSize(.small)
                        Button(primaryTitle, action: onPrimary)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Brand.systemAudio)
                }
            }
        }
    }
}
