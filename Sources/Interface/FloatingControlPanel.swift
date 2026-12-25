import AppKit
import SwiftUI

final class FloatingControlPanelController {
    private var panel: NSPanel?
    private weak var controller: AppController?

    var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    init(controller: AppController) {
        self.controller = controller
    }

    func show() {
        guard let controller else { return }
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 410, height: 52),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.sharingType = .none
            p.ignoresMouseEvents = false

            let host = NSHostingView(rootView: FloatingHUDView(controller: controller))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host

            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let f = screen.visibleFrame
                let originX = f.midX - 205
                let originY = f.minY + 26
                p.setFrameOrigin(NSPoint(x: originX, y: originY))
            }
            panel = p
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct FloatingHUDView: View {
    @ObservedObject var controller: AppController
    @State private var pulse = false

    private var isPaused: Bool { controller.phase == .paused }
    private var isStopping: Bool { controller.phase == .stopping }

    var body: some View {
        HStack(spacing: 11) {
            // Drag indicator + recording pulse dot
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                ZStack {
                    if !isPaused && !isStopping {
                        Circle()
                            .fill(Brand.record.opacity(0.35))
                            .frame(width: 14, height: 14)
                            .scaleEffect(pulse ? 1.35 : 0.85)
                            .opacity(pulse ? 0.1 : 0.75)
                    }
                    Circle()
                        .fill(isPaused ? Brand.pause : Brand.record)
                        .frame(width: 9, height: 9)
                }
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }

            // Timer
            Text(elapsedText(controller.stats.elapsed))
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .frame(minWidth: 66, alignment: .leading)

            if isPaused {
                Text("已暂停")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Brand.pause)
            } else if controller.showNoSystemAudioHint {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.pause)
                    .help("开启了系统声音，但暂未检测到声音信号")
            }

            Divider().frame(height: 18).opacity(0.45)

            // Compact live audio meters
            HStack(spacing: 7) {
                if controller.systemAudio {
                    HStack(spacing: 3) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Brand.systemAudio)
                        CompactMeterBar(
                            level: controller.stats.levels.system,
                            active: !isPaused,
                            tint: Brand.systemAudio
                        )
                    }
                    .help("系统声音电平")
                }
                if controller.microphone {
                    HStack(spacing: 3) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Brand.micAudio)
                        CompactMeterBar(
                            level: controller.stats.levels.microphone,
                            active: !isPaused,
                            tint: Brand.micAudio
                        )
                    }
                    .help("麦克风电平")
                }
            }

            Divider().frame(height: 18).opacity(0.45)

            // Pause / Resume
            Button {
                controller.togglePause()
            } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isPaused ? Brand.pause : .primary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(isStopping)
            .help(isPaused ? "继续录制" : "暂停录制")

            // Stop & Save
            Button {
                controller.stopRecording()
            } label: {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                    Text(isStopping ? "保存中" : "结束")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Capsule().fill(Brand.record))
            }
            .buttonStyle(.plain)
            .disabled(isStopping)
            .help("结束并保存 MP4 视频")

            // Cancel / Discard
            Button {
                controller.cancelRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .disabled(isStopping)
            .help("放弃当前录制")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
        )
        .fixedSize()
        .padding(8)
    }
}
