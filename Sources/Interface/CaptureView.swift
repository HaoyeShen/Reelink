import AppKit
import SwiftUI

struct CaptureView: View {
    @ObservedObject var controller: AppController
    @State private var windowSearch = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    if !controller.permissions.screenRecordingGranted {
                        permissionWarningBanner
                    }

                    modeSelectorRow
                    targetPickerCard
                    audioSectionRow
                    parametersCard
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }

            Divider().opacity(0.55)
            bottomActionBar
        }
    }

    // MARK: - Permission Banner

    private var permissionWarningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(Brand.pause)
            Text("尚未授予屏幕与系统录音权限")
                .font(.system(size: 12.5, weight: .semibold))
            Spacer()
            Button("去授权") {
                controller.showPermissionSheet = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.pause)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Brand.pause.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Brand.pause.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Mode Cards

    private var modeSelectorRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptureMode.allCases) { item in
                let selected = controller.mode == item
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        controller.mode = item
                    }
                    if item == .window {
                        Task { await controller.refreshWindows() }
                    } else if item == .display {
                        Task { await controller.refreshDisplayThumbnails() }
                    }
                } label: {
                    HStack(spacing: 11) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? Brand.record.opacity(0.16) : Color.primary.opacity(0.06))
                                .frame(width: 40, height: 40)
                            Image(systemName: item.symbol)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(selected ? Brand.record : .secondary)
                        }
                        Text("\(item.title)录制")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(Brand.record)
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(selected ? 0.92 : 0.60))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(selected ? Brand.record.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Target Picker Card

    private var targetPickerCard: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label(targetHeaderTitle, systemImage: controller.mode.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    if controller.mode == .window {
                        TextField("搜索窗口或应用…", text: $windowSearch)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 170)
                        Button {
                            controller.launchWindowSelection()
                        } label: {
                            Label("点选窗口", systemImage: "cursorarrow.click.2")
                        }
                        .controlSize(.small)
                    } else if controller.mode == .region {
                        Button {
                            controller.launchRegionSelection()
                        } label: {
                            Label(controller.selectedRegion == nil ? "框选区域" : "重新框选", systemImage: "viewfinder")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    if controller.mode != .region {
                        Button {
                            Task { await controller.refreshAllSources() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderless)
                        .help("刷新显示器与窗口列表")
                    }
                }

                switch controller.mode {
                case .display:
                    displayPickerContent
                case .window:
                    windowPickerContent
                case .region:
                    regionPickerContent
                }
            }
        }
    }

    private var targetHeaderTitle: String {
        switch controller.mode {
        case .display: return "选择显示器"
        case .window: return "选择目标窗口"
        case .region: return "录制区域"
        }
    }

    private var displayPickerContent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(controller.displays) { display in
                    let selected = controller.selectedDisplayID == display.id
                    Button {
                        controller.selectedDisplayID = display.id
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if let thumb = controller.displayThumbnails[display.id] {
                                        Image(nsImage: thumb)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                    } else {
                                        LinearGradient(
                                            colors: [Color.accentColor.opacity(0.28), Color.indigo.opacity(0.22)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        .overlay(
                                            Image(systemName: "display")
                                                .font(.system(size: 26))
                                                .foregroundStyle(.secondary)
                                        )
                                    }
                                }
                                .frame(width: 210, height: 126)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                if display.isMain {
                                    Text("主显示器")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.black.opacity(0.55)))
                                        .padding(6)
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selected ? Brand.selection : Color.primary.opacity(0.12), lineWidth: selected ? 2.2 : 0.8)
                            )

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(display.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Text("\(display.pixelSize.description) · \(Int(display.scale))x Retina")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Brand.selection)
                                        .font(.system(size: 14))
                                }
                            }
                            .frame(width: 210)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var filteredWindows: [WindowEntry] {
        let q = windowSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return controller.windows }
        return controller.windows.filter {
            $0.appName.lowercased().contains(q) || $0.displayTitle.lowercased().contains(q)
        }
    }

    private var windowPickerContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if filteredWindows.isEmpty {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(controller.permissions.screenRecordingGranted ? "未找到可录制窗口，请打开目标应用后点击刷新" : "授权屏幕录制后可显示窗口列表")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 28)
                    Spacer()
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 11) {
                        ForEach(filteredWindows) { win in
                            let selected = controller.selectedWindowID == win.id
                            Button {
                                controller.selectedWindowID = win.id
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottomLeading) {
                                        Group {
                                            if let thumb = controller.windowThumbnails[win.id] {
                                                Image(nsImage: thumb)
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fit)
                                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                    .background(Color.black.opacity(0.08))
                                            } else {
                                                Color.primary.opacity(0.05)
                                                    .overlay(
                                                        Image(systemName: "macwindow")
                                                            .font(.system(size: 22))
                                                            .foregroundStyle(.secondary)
                                                    )
                                            }
                                        }
                                        .frame(width: 168, height: 104)
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                        if let appIcon = NSRunningApplication(processIdentifier: win.pid)?.icon {
                                            Image(nsImage: appIcon)
                                                .resizable()
                                                .frame(width: 22, height: 22)
                                                .shadow(radius: 3)
                                                .padding(5)
                                        }
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(selected ? Brand.selection : Color.primary.opacity(0.1), lineWidth: selected ? 2.2 : 0.8)
                                    )

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(win.displayTitle)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .lineLimit(1)
                                        Text("\(win.appName) · \(Int(win.frame.width))×\(Int(win.frame.height))")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 168, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Divider().opacity(0.45)

            HStack(spacing: 12) {
                Label("窗口声音范围", systemImage: "waveform.badge.magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                Picker("", selection: $controller.windowAudioScope) {
                    ForEach(WindowAudioScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 250)
                .help(controller.windowAudioScope.subtitle)
                Spacer()
            }
        }
    }

    private var regionPickerContent: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 210, height: 118)
                if let region = controller.selectedRegion,
                   let screen = controller.displays.first(where: { $0.id == region.displayID }) {
                    let previewW: CGFloat = 190
                    let previewH: CGFloat = 104
                    let scaleX = previewW / max(1, screen.framePoints.width)
                    let scaleY = previewH / max(1, screen.framePoints.height)
                    let fit = min(scaleX, scaleY)
                    let boxW = screen.framePoints.width * fit
                    let boxH = screen.framePoints.height * fit
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.black.opacity(0.18))
                            .frame(width: boxW, height: boxH)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Brand.selection.opacity(0.28))
                            .overlay(
                                RoundedRectangle(cornerRadius: 2)
                                    .strokeBorder(Brand.selection, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
                            )
                            .frame(width: max(8, region.rect.width * fit), height: max(8, region.rect.height * fit))
                            .offset(x: region.rect.minX * fit, y: region.rect.minY * fit)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "rectangle.dashed")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("尚未框选区域")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if let region = controller.selectedRegion {
                    let scale = controller.displays.first(where: { $0.id == region.displayID })?.scale ?? 2.0
                    let pxW = Int((region.rect.width * scale).rounded())
                    let pxH = Int((region.rect.height * scale).rounded())
                    Text("\(pxW) × \(pxH) px")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                }

                HStack(spacing: 7) {
                    Text("预设")
                        .font(.system(size: 11.5, weight: .medium))
                    presetButton("1080p", w: 1920, h: 1080)
                    presetButton("720p", w: 1280, h: 720)
                    presetButton("竖屏 9:16", w: 1080, h: 1920)
                    presetButton("方形 1:1", w: 1080, h: 1080)
                }
            }
            Spacer()
        }
    }

    private func presetButton(_ title: String, w: CGFloat, h: CGFloat) -> some View {
        Button(title) {
            controller.applyRegionPreset(pixelWidth: w, pixelHeight: h)
        }
        .controlSize(.small)
    }

    // MARK: - Audio Cards

    private var audioSectionRow: some View {
        HStack(spacing: 12) {
            // System Audio Card
            GlassCard(padding: 13, highlighted: controller.systemAudio, highlightColor: Brand.systemAudio) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: controller.systemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(controller.systemAudio ? Brand.systemAudio : .secondary)
                            .frame(width: 22)
                        Text("系统内部声音")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Toggle("", isOn: $controller.systemAudio)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .tint(Brand.systemAudio)
                            .help("免虚拟声卡，关闭麦克风也能录制电脑播放的声音")
                    }

                    HStack(spacing: 10) {
                        SegmentedMeterView(
                            level: controller.displayedLevels.system,
                            active: controller.systemAudio && (controller.isMonitoringAudio || controller.phase.isCapturing),
                            segments: 20,
                            height: 8,
                            tint: Brand.systemAudio
                        )
                        Button {
                            controller.toggleAudioMonitor()
                        } label: {
                            Text(controller.isMonitoringAudio ? "停止检测" : "音量检测")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .controlSize(.small)

                        Button {
                            controller.playSystemTestChime()
                        } label: {
                            Label("测试音", systemImage: "play.fill")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .controlSize(.small)
                        .help("通过外部播放器发出轻柔测试音，验证系统内录电平是否正常跳动")
                    }
                }
            }

            // Microphone Card
            GlassCard(padding: 13, highlighted: controller.microphone, highlightColor: Brand.micAudio) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: controller.microphone ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(controller.microphone ? Brand.micAudio : .secondary)
                            .frame(width: 22)
                        Text("麦克风解说")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { controller.microphone },
                            set: { controller.toggleMicrophone($0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(Brand.micAudio)
                        .help("与系统声音实时混音为立体声音轨")
                    }

                    HStack(spacing: 10) {
                        SegmentedMeterView(
                            level: controller.displayedLevels.microphone,
                            active: controller.microphone && (controller.isMonitoringAudio || controller.phase.isCapturing),
                            segments: 10,
                            height: 8,
                            tint: Brand.micAudio
                        )

                        Picker("", selection: Binding(
                            get: { controller.selectedMicID ?? "" },
                            set: { controller.selectedMicID = $0.isEmpty ? nil : $0 }
                        )) {
                            if controller.audioDevices.isEmpty {
                                Text("未检测到设备").tag("")
                            } else {
                                ForEach(controller.audioDevices) { dev in
                                    Text(dev.isDefault ? "\(dev.name)（默认）" : dev.name).tag(dev.id)
                                }
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 175)
                        .disabled(!controller.microphone || controller.audioDevices.isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Parameters Card

    private var parametersCard: some View {
        GlassCard(padding: 12) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("分辨率")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $controller.pictureSize) {
                        ForEach(PictureSize.allCases) { size in
                            Text(size.shortName).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 168)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("帧率")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $controller.fps) {
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 132)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("倒计时")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $controller.countdown) {
                        ForEach(CountdownSeconds.allCases) { cd in
                            Text(cd.label).tag(cd)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                }

                Spacer()

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("显示指针", isOn: $controller.showCursor)
                        .font(.system(size: 11.5))
                        .controlSize(.small)
                    Toggle("点击效果", isOn: $controller.showClicks)
                        .font(.system(size: 11.5))
                        .controlSize(.small)
                        .help("在点击鼠标处绘制柔和圆环提示（启用时采用 BGRA 采集以保证原生圆环渲染）")
                }
            }
        }
    }

    // MARK: - Sticky Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 14) {
            Button {
                controller.chooseSaveFolder()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.secondary)
                    Text(controller.saveFolder.lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }
            .buttonStyle(.plain)
            .help("保存位置：\(controller.saveFolder.path)（点击更改）")

            Button {
                controller.openSaveFolder()
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("在访达中打开保存目录")

            Spacer()

            if let est = controller.currentOutputEstimate {
                Text("\(est.description) · \(controller.fps) FPS")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .help("\(est.codecName) 硬件编码 · MP4")
            }

            Button {
                controller.startRecording()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                    Text("开始录制")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(controller.settings.hotKey(for: .startStop).displayString)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .buttonStyle(RecordButtonStyle(disabledLook: controller.phase.isBusy))
            .disabled(controller.phase.isBusy)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }
}
