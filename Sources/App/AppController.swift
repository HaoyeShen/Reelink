import AppKit
import AVFoundation
import Combine
import ScreenCaptureKit
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case capture = "录制"
    case history = "录制记录"
    case settings = "设置"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .capture: return "record.circle"
        case .history: return "film.stack"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class AppController: ObservableObject {
    let settings = SettingsStore()
    let permissions = PermissionService()
    let history = HistoryStore()
    private let hotKeys = HotKeyManager()
    private let engine = CaptureEngine()
    private let monitor = AudioMonitor()

    @Published var selectedTab: MainTab = .capture
    @Published var phase: RecordingPhase = .idle

    // Capture configuration
    @Published var mode: CaptureMode { didSet { settings.captureMode = mode } }
    @Published var pictureSize: PictureSize { didSet { settings.pictureSize = pictureSize } }
    @Published var fps: Int { didSet { settings.fps = fps } }
    @Published var showCursor: Bool { didSet { settings.showCursor = showCursor } }
    @Published var showClicks: Bool { didSet { settings.showClicks = showClicks } }
    @Published var systemAudio: Bool {
        didSet {
            settings.systemAudio = systemAudio
            if isMonitoringAudio { restartAudioMonitor() }
        }
    }
    @Published var microphone: Bool {
        didSet {
            settings.microphone = microphone
            if isMonitoringAudio { restartAudioMonitor() }
        }
    }
    @Published var selectedMicID: String? {
        didSet {
            settings.selectedMicID = selectedMicID
            if isMonitoringAudio && microphone { restartAudioMonitor() }
        }
    }
    @Published var windowAudioScope: WindowAudioScope { didSet { settings.windowAudioScope = windowAudioScope } }
    @Published var countdown: CountdownSeconds { didSet { settings.countdown = countdown } }
    @Published var postRecordAction: PostRecordAction { didSet { settings.postRecordAction = postRecordAction } }
    @Published var saveFolder: URL { didSet { settings.saveFolder = saveFolder } }
    @Published var hideMainWindowWhileRecording: Bool { didSet { settings.hideMainWindowWhileRecording = hideMainWindowWhileRecording } }
    @Published var playFinishSound: Bool { didSet { settings.playFinishSound = playFinishSound } }

    // Discovered sources
    @Published var displays: [DisplayEntry] = []
    @Published var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @Published var displayThumbnails: [CGDirectDisplayID: NSImage] = [:]
    @Published var windows: [WindowEntry] = []
    @Published var selectedWindowID: CGWindowID?
    @Published var windowThumbnails: [CGWindowID: NSImage] = [:]
    @Published var selectedRegion: Region? { didSet { settings.savedRegion = selectedRegion } }
    @Published var audioDevices: [AudioDeviceInfo] = []
    @Published var isRefreshingSources = false

    // Live audio / recording stats
    @Published var isMonitoringAudio = false
    @Published var previewLevels = SoundLevels()
    @Published var stats = RecordingStats()
    @Published var activeResolution: PixelSize?
    @Published var showNoSystemAudioHint = false

    // UI state & notifications
    @Published var hotKeyErrors: [HotKeyAction: String] = [:]
    @Published var alertMessage: String?
    @Published var toastMessage: String?
    @Published var showPermissionSheet = false
    @Published var playingItem: RecordingItem?
    @Published var isHUDMinimized = false

    // Callbacks wired by AppDelegate for AppKit overlays & windows
    var onShowMainWindow: (() -> Void)?
    var onHideMainWindow: (() -> Void)?
    var onShowFloatingHUD: (() -> Void)?
    var onHideFloatingHUD: (() -> Void)?
    var onShowCountdownOverlay: ((Int) -> Void)?
    var onHideCountdownOverlay: (() -> Void)?
    var onShowRegionBorderOverlay: ((Region) -> Void)?
    var onHideRegionBorderOverlay: (() -> Void)?
    var onLaunchRegionSelector: ((Region?, @escaping (Region?) -> Void) -> Void)?
    var onLaunchWindowPicker: (([WindowEntry], @escaping (WindowEntry?) -> Void) -> Void)?
    var excludedWindowIDsProvider: (() -> Set<CGWindowID>)?
    var onStatusBarUpdate: (() -> Void)?
    var onStopFinishedBeforeQuit: (() -> Void)?

    private var countdownTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var audioObserver: NSObjectProtocol?
    private var audioDisconnectedObserver: NSObjectProtocol?
    private var activeRecordingDisplayID: CGDirectDisplayID?

    init() {
        mode = settings.captureMode
        pictureSize = settings.pictureSize
        fps = settings.fps
        showCursor = settings.showCursor
        showClicks = settings.showClicks
        systemAudio = settings.systemAudio
        microphone = settings.microphone
        selectedMicID = settings.selectedMicID
        windowAudioScope = settings.windowAudioScope
        countdown = settings.countdown
        postRecordAction = settings.postRecordAction
        saveFolder = settings.saveFolder
        selectedRegion = settings.savedRegion
        hideMainWindowWhileRecording = settings.hideMainWindowWhileRecording
        playFinishSound = settings.playFinishSound

        refreshDisplays()
        refreshAudioDevices()
        registerHotKeys()

        if !permissions.screenRecordingGranted {
            showPermissionSheet = true
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDisplays()
                await self?.refreshDisplayThumbnails()
            }
        }

        audioObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAudioDevices() }
        }
        audioDisconnectedObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAudioDevices() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let audioObserver { NotificationCenter.default.removeObserver(audioObserver) }
        if let audioDisconnectedObserver { NotificationCenter.default.removeObserver(audioDisconnectedObserver) }
    }

    func registerHotKeys() {
        hotKeyErrors = hotKeys.configure(settings: settings) { [weak self] action in
            self?.handleHotKey(action)
        }
    }

    private func handleHotKey(_ action: HotKeyAction) {
        switch action {
        case .startStop:
            if phase.isCapturing {
                stopRecording()
            } else if case .countdown = phase {
                cancelCountdown()
            } else if phase == .idle {
                startRecording()
            }
        case .pauseResume:
            if phase == .recording || phase == .paused {
                togglePause()
            }
        case .pickRegion:
            guard phase == .idle else { return }
            mode = .region
            launchRegionSelection()
        case .pickWindow:
            guard phase == .idle else { return }
            mode = .window
            Task { await refreshWindows(); launchWindowSelection() }
        }
    }

    func updateHotKey(_ combo: HotKeyCombo, for action: HotKeyAction) {
        settings.setHotKey(combo, for: action)
        registerHotKeys()
        showToast("已更新快捷键：\(action.title) \(combo.displayString)")
    }

    func resetHotKeys() {
        settings.resetHotKeys()
        registerHotKeys()
        showToast("已恢复默认快捷键")
    }

    // MARK: - Source discovery

    func refreshDisplays() {
        let list = WindowCatalog.currentDisplays()
        displays = list
        if !list.contains(where: { $0.id == selectedDisplayID }) {
            selectedDisplayID = list.first(where: \.isMain)?.id ?? list.first?.id ?? CGMainDisplayID()
        }
        if let region = selectedRegion {
            if let screen = list.first(where: { $0.id == region.displayID }) {
                selectedRegion = RegionGeometry.sanitize(region, for: screen.framePoints.size)
            } else if let main = list.first(where: \.isMain) ?? list.first {
                selectedRegion = RegionGeometry.centeredPreset(
                    pixelWidth: 1920,
                    pixelHeight: 1080,
                    scale: main.scale,
                    displayID: main.id,
                    displaySize: main.framePoints.size
                )
            }
        }
    }

    func refreshAudioDevices() {
        let devices = WindowCatalog.audioInputDevices()
        audioDevices = devices
        if let id = selectedMicID, !devices.contains(where: { $0.id == id }) {
            selectedMicID = devices.first(where: \.isDefault)?.id ?? devices.first?.id
        } else if selectedMicID == nil {
            selectedMicID = devices.first(where: \.isDefault)?.id ?? devices.first?.id
        }
    }

    func refreshAllSources() async {
        permissions.refresh()
        refreshDisplays()
        refreshAudioDevices()
        guard permissions.screenRecordingGranted else { return }
        isRefreshingSources = true
        await refreshDisplayThumbnails()
        await refreshWindows()
        isRefreshingSources = false
    }

    func refreshDisplayThumbnails() async {
        guard permissions.screenRecordingGranted else { return }
        for display in displays {
            if let img = await WindowCatalog.displayThumbnail(for: display.id, maxWidth: 420) {
                displayThumbnails[display.id] = img
            }
        }
    }

    func refreshWindows() async {
        guard permissions.screenRecordingGranted else { return }
        do {
            let list = try await WindowCatalog.listWindows()
            windows = list
            if let id = selectedWindowID, !list.contains(where: { $0.id == id }) {
                selectedWindowID = list.first?.id
            } else if selectedWindowID == nil {
                selectedWindowID = list.first?.id
            }
            for entry in list.prefix(16) {
                if let img = await WindowCatalog.thumbnail(for: entry.scWindow, maxWidth: 360) {
                    windowThumbnails[entry.id] = img
                }
            }
        } catch {
            // Leave existing list intact.
        }
    }

    var selectedDisplay: DisplayEntry? {
        displays.first(where: { $0.id == selectedDisplayID }) ?? displays.first
    }

    var selectedWindow: WindowEntry? {
        windows.first(where: { $0.id == selectedWindowID })
    }

    var currentOutputEstimate: PixelSize? {
        switch mode {
        case .display:
            guard let d = selectedDisplay else { return nil }
            return pictureSize.dimensions(for: d.framePoints.size, scale: d.scale)
        case .window:
            guard let w = selectedWindow else { return nil }
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            return pictureSize.dimensions(for: w.frame.size, scale: scale)
        case .region:
            guard let r = selectedRegion else { return nil }
            let scale = displays.first(where: { $0.id == r.displayID })?.scale ?? 2.0
            return pictureSize.dimensions(for: r.rect.size, scale: scale)
        }
    }

    var displayedLevels: SoundLevels {
        phase.isCapturing ? stats.levels : previewLevels
    }

    // MARK: - Interactive Selection

    func launchRegionSelection() {
        onHideMainWindow?()
        onLaunchRegionSelector?(selectedRegion) { [weak self] region in
            guard let self else { return }
            if let region {
                self.selectedRegion = region
                self.selectedDisplayID = region.displayID
                self.showToast("已选定区域：\(Int(region.rect.width)) × \(Int(region.rect.height)) pt")
            }
            self.onShowMainWindow?()
        }
    }

    func applyRegionPreset(pixelWidth: CGFloat, pixelHeight: CGFloat) {
        guard let d = selectedDisplay else { return }
        selectedRegion = RegionGeometry.centeredPreset(
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            scale: d.scale,
            displayID: d.id,
            displaySize: d.framePoints.size
        )
        mode = .region
    }

    func launchWindowSelection() {
        guard permissions.screenRecordingGranted else {
            showPermissionSheet = true
            return
        }
        onHideMainWindow?()
        Task {
            await refreshWindows()
            self.onLaunchWindowPicker?(self.windows) { [weak self] picked in
                guard let self else { return }
                if let picked {
                    self.selectedWindowID = picked.id
                    self.mode = .window
                    self.showToast("已选择窗口：\(picked.appName) — \(picked.displayTitle)")
                }
                self.onShowMainWindow?()
            }
        }
    }

    // MARK: - Audio Testing / Monitoring

    func toggleAudioMonitor() {
        if isMonitoringAudio {
            stopAudioMonitor()
        } else {
            startAudioMonitor()
        }
    }

    func startAudioMonitor() {
        permissions.refresh()
        guard permissions.screenRecordingGranted else {
            showPermissionSheet = true
            return
        }
        if !systemAudio && !microphone {
            showToast("请先开启“系统声音”或“麦克风”")
            return
        }
        Task {
            if microphone {
                let ok = await permissions.requestMicrophone()
                if !ok {
                    microphone = false
                    alertMessage = "未获得麦克风权限，已暂时关闭麦克风。可在“系统设置 › 隐私与安全性 › 麦克风”中开启。"
                }
            }
            guard systemAudio || microphone else { return }
            do {
                try await monitor.start(systemAudio: systemAudio, microphone: microphone, micID: selectedMicID) { [weak self] levels in
                    Task { @MainActor in
                        self?.previewLevels = levels
                    }
                }
                isMonitoringAudio = true
            } catch {
                isMonitoringAudio = false
                alertMessage = "无法启动音频监听：\(error.localizedDescription)"
            }
        }
    }

    func stopAudioMonitor() {
        isMonitoringAudio = false
        previewLevels = SoundLevels()
        monitor.stopTestChime()
        Task { await monitor.stop() }
    }

    private func restartAudioMonitor() {
        Task {
            await monitor.stop()
            isMonitoringAudio = false
            previewLevels = SoundLevels()
            if systemAudio || microphone {
                startAudioMonitor()
            }
        }
    }

    func playSystemTestChime() {
        if !isMonitoringAudio && systemAudio && permissions.screenRecordingGranted {
            startAudioMonitor()
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                self.monitor.playExternalTestChime()
            }
        } else {
            monitor.playExternalTestChime()
        }
        showToast("正在播放外部测试音，请观察“系统声音”电平条跳动")
    }

    // MARK: - Save folder

    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择文件夹"
        panel.message = "选择映声录屏的默认视频保存位置"
        panel.directoryURL = saveFolder
        if panel.runModal() == .OK, let url = panel.url {
            saveFolder = url
            showToast("保存位置已更新为“\(url.lastPathComponent)”")
        }
    }

    func openSaveFolder() {
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(saveFolder)
    }

    // MARK: - Recording Lifecycle

    func toggleMicrophone(_ enabled: Bool) {
        if enabled {
            Task {
                let granted = await permissions.requestMicrophone()
                if granted {
                    refreshAudioDevices()
                    microphone = true
                } else {
                    microphone = false
                    alertMessage = "未获得麦克风权限。请在“系统设置 › 隐私与安全性 › 麦克风”中允许映声录屏后重试。"
                }
            }
        } else {
            microphone = false
        }
    }

    func startRecording() {
        guard phase == .idle else { return }
        permissions.refresh()
        guard permissions.screenRecordingGranted else {
            showPermissionSheet = true
            return
        }

        // Validate save folder upfront before countdown.
        do {
            try saveFolder.checkRecordingFolder()
        } catch {
            alertMessage = error.localizedDescription
            return
        }

        // Validate target source.
        if mode == .window {
            guard selectedWindow != nil else {
                alertMessage = "请先选择一个要录制的窗口。"
                return
            }
        } else if mode == .region && selectedRegion == nil {
            launchRegionSelection()
            return
        }

        stopAudioMonitor()

        Task {
            if microphone {
                let ok = await permissions.requestMicrophone()
                if !ok {
                    alertMessage = "未获得麦克风权限。你可以关闭麦克风仅录系统声音，或前往系统设置授权。"
                    return
                }
            }

            if countdown == .off {
                await beginCaptureNow()
            } else {
                runCountdown(seconds: countdown.rawValue)
            }
        }
    }

    private func runCountdown(seconds: Int) {
        phase = .countdown(seconds)
        onStatusBarUpdate?()
        if hideMainWindowWhileRecording {
            onHideMainWindow?()
        }
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            guard let self else { return }
            for remaining in stride(from: seconds, through: 1, by: -1) {
                self.phase = .countdown(remaining)
                self.onShowCountdownOverlay?(remaining)
                self.onStatusBarUpdate?()
                if self.settings.showCountdownBeep {
                    NSSound(named: "Tink")?.play()
                }
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    self.onHideCountdownOverlay?()
                    return
                }
            }
            self.onHideCountdownOverlay?()
            await self.beginCaptureNow()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        onHideCountdownOverlay?()
        phase = .idle
        onStatusBarUpdate?()
        onShowMainWindow?()
    }

    private func beginCaptureNow() async {
        phase = .starting
        stats = RecordingStats()
        showNoSystemAudioHint = false
        onStatusBarUpdate?()

        let source: CaptureSource
        var regionBorder: Region?
        switch mode {
        case .display:
            source = .display(selectedDisplayID)
            activeRecordingDisplayID = selectedDisplayID
        case .region:
            guard let region = selectedRegion else {
                phase = .idle
                onShowMainWindow?()
                return
            }
            source = .region(region)
            regionBorder = region
            activeRecordingDisplayID = region.displayID
        case .window:
            guard let content = try? await WindowCatalog.shareableContent(onScreenOnly: false),
                  let window = content.windows.first(where: { $0.windowID == selectedWindowID }) else {
                phase = .idle
                onShowMainWindow?()
                alertMessage = "找不到目标窗口，可能已被关闭。请刷新窗口列表后重试。"
                return
            }
            source = .window(SCContentFilter(desktopIndependentWindow: window))
            activeRecordingDisplayID = nil
        }

        let options = CaptureOptions(
            pictureSize: pictureSize,
            fps: fps,
            cursor: showCursor,
            clicks: showClicks,
            systemAudio: systemAudio,
            onlyWindowApplication: mode == .window && windowAudioScope == .appOnly,
            microphone: microphone,
            micID: selectedMicID,
            folder: saveFolder
        )

        if hideMainWindowWhileRecording {
            onHideMainWindow?()
        }
        onShowFloatingHUD?()
        if let regionBorder {
            onShowRegionBorderOverlay?(regionBorder)
        }

        // Wait one run-loop beat so AppKit windows finish ordering in and expose their CGWindowIDs.
        try? await Task.sleep(for: .milliseconds(60))
        let excludedIDs = excludedWindowIDsProvider?() ?? []

        do {
            let outputSize = try await engine.start(
                source: source,
                options: options,
                excludedWindowIDs: excludedIDs
            ) { [weak self] event in
                Task { @MainActor in
                    self?.handleEngineEvent(event)
                }
            }
            activeResolution = outputSize
            phase = .recording
            onStatusBarUpdate?()
        } catch {
            onHideFloatingHUD?()
            onHideRegionBorderOverlay?()
            phase = .idle
            activeResolution = nil
            onStatusBarUpdate?()
            onShowMainWindow?()
            alertMessage = error.localizedDescription
        }
    }

    private func handleEngineEvent(_ event: CaptureEngineEvent) {
        switch event {
        case .stats(let newStats):
            stats = newStats
            showNoSystemAudioHint = systemAudio && !newStats.heardSystem && newStats.elapsed > 5.0 && phase == .recording
            onStatusBarUpdate?()
        case .stoppedUnexpectedly(let message):
            onHideFloatingHUD?()
            onHideRegionBorderOverlay?()
            phase = .idle
            activeResolution = nil
            onStatusBarUpdate?()
            onShowMainWindow?()
            alertMessage = message
        }
    }

    func togglePause() {
        switch phase {
        case .recording:
            engine.setPaused(true)
            phase = .paused
            onStatusBarUpdate?()
        case .paused:
            engine.setPaused(false)
            phase = .recording
            onStatusBarUpdate?()
        default:
            break
        }
    }

    func stopRecordingForQuit() {
        guard phase.isCapturing else {
            onStopFinishedBeforeQuit?()
            onStopFinishedBeforeQuit = nil
            return
        }
        phase = .stopping
        onStatusBarUpdate?()
        engine.stop { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.onHideFloatingHUD?()
                self.onHideRegionBorderOverlay?()
                self.phase = .idle
                if case .success(let movie) = result {
                    self.history.add(movie: movie)
                }
                let cb = self.onStopFinishedBeforeQuit
                self.onStopFinishedBeforeQuit = nil
                cb?()
            }
        }
    }

    func stopRecording() {
        guard phase.isCapturing else { return }
        phase = .stopping
        onStatusBarUpdate?()
        engine.stop { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.onHideFloatingHUD?()
                self.onHideRegionBorderOverlay?()
                self.phase = .idle
                self.activeResolution = nil
                self.showNoSystemAudioHint = false
                self.onStatusBarUpdate?()

                switch result {
                case .success(let movie):
                    if self.playFinishSound {
                        NSSound(named: "Glass")?.play()
                    }
                    let item = self.history.add(movie: movie)
                    self.showToast("已保存：\(item.fullFileName)（\(elapsedText(item.duration))）")
                    switch self.postRecordAction {
                    case .openHistory:
                        self.selectedTab = .history
                        self.onShowMainWindow?()
                    case .revealInFinder:
                        self.history.revealInFinder(item)
                        self.onShowMainWindow?()
                    case .doNothing:
                        self.onShowMainWindow?()
                    }
                case .failure(let error):
                    self.onShowMainWindow?()
                    self.alertMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelRecording() {
        guard phase.isCapturing || phase == .starting else { return }
        let shouldConfirm = stats.elapsed >= 3.0
        if shouldConfirm {
            let alert = NSAlert()
            alert.messageText = "放弃当前录制？"
            alert.informativeText = "已录制 \(elapsedText(stats.elapsed))，放弃后将不会保存视频文件。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "继续录制")
            alert.addButton(withTitle: "放弃录制")
            alert.buttons.last?.hasDestructiveAction = true
            let response = alert.runModal()
            if response == .alertFirstButtonReturn { return }
        }
        phase = .stopping
        onStatusBarUpdate?()
        engine.cancel { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.onHideFloatingHUD?()
                self.onHideRegionBorderOverlay?()
                self.phase = .idle
                self.activeResolution = nil
                self.showNoSystemAudioHint = false
                self.stats = RecordingStats()
                self.onStatusBarUpdate?()
                self.onShowMainWindow?()
                self.showToast("已放弃录制")
            }
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }
}
