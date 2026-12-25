import AppKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private weak var controller: AppController?
    private let menu = NSMenu()

    init(controller: AppController) {
        self.controller = controller
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        update()
    }

    func update() {
        guard let button = statusItem.button, let controller else { return }
        switch controller.phase {
        case .recording:
            let img = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "录制中")
            let cfg = NSImage.SymbolConfiguration(paletteColors: [NSColor(red: 0.90, green: 0.28, blue: 0.30, alpha: 1)])
            button.image = img?.withSymbolConfiguration(cfg)
            button.title = " " + elapsedText(controller.stats.elapsed)
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        case .paused:
            let img = NSImage(systemSymbolName: "pause.circle.fill", accessibilityDescription: "已暂停")
            let cfg = NSImage.SymbolConfiguration(paletteColors: [NSColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 1)])
            button.image = img?.withSymbolConfiguration(cfg)
            button.title = " 暂停"
            button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        case .countdown(let n):
            button.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "倒计时")
            button.title = " \(n)s"
        case .starting, .stopping:
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "处理中")
            button.title = " …"
        case .idle:
            let img = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "映声录屏")
            img?.isTemplate = true
            button.image = img
            button.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let controller else { return }

        if controller.phase.isCapturing {
            let statusTitle = controller.phase == .paused
                ? "已暂停 · \(elapsedText(controller.stats.elapsed))"
                : "正在录制 · \(elapsedText(controller.stats.elapsed))"
            let infoItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            menu.addItem(infoItem)
            menu.addItem(.separator())

            let pauseItem = NSMenuItem(
                title: controller.phase == .paused ? "继续录制" : "暂停录制",
                action: #selector(togglePause),
                keyEquivalent: ""
            )
            pauseItem.target = self
            menu.addItem(pauseItem)

            let stopItem = NSMenuItem(title: "结束并保存", action: #selector(stopRecording), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)

            let cancelItem = NSMenuItem(title: "放弃录制", action: #selector(cancelRecording), keyEquivalent: "")
            cancelItem.target = self
            menu.addItem(cancelItem)
        } else if case .countdown = controller.phase {
            let cancelCD = NSMenuItem(title: "取消倒计时", action: #selector(cancelCountdown), keyEquivalent: "")
            cancelCD.target = self
            menu.addItem(cancelCD)
        } else {
            let startFull = NSMenuItem(title: "全屏录制", action: #selector(startDisplay), keyEquivalent: "")
            startFull.target = self
            menu.addItem(startFull)

            let startWin = NSMenuItem(title: "窗口录制…", action: #selector(startWindow), keyEquivalent: "")
            startWin.target = self
            menu.addItem(startWin)

            let startRegion = NSMenuItem(title: "框选区域录制…", action: #selector(startRegion), keyEquivalent: "")
            startRegion.target = self
            menu.addItem(startRegion)
        }

        menu.addItem(.separator())

        let audioItem = NSMenuItem(
            title: controller.systemAudio ? "✓ 系统内部声音已开启" : "开启系统内部声音",
            action: #selector(toggleSystemAudio),
            keyEquivalent: ""
        )
        audioItem.target = self
        audioItem.isEnabled = !controller.phase.isCapturing
        menu.addItem(audioItem)

        let micItem = NSMenuItem(
            title: controller.microphone ? "✓ 麦克风解说已开启" : "开启麦克风解说",
            action: #selector(toggleMic),
            keyEquivalent: ""
        )
        micItem.target = self
        micItem.isEnabled = !controller.phase.isCapturing
        menu.addItem(micItem)

        menu.addItem(.separator())

        let openMain = NSMenuItem(title: "打开主控制窗", action: #selector(showMain), keyEquivalent: "")
        openMain.target = self
        menu.addItem(openMain)

        let openHistory = NSMenuItem(title: "录制记录", action: #selector(showHistory), keyEquivalent: "")
        openHistory.target = self
        menu.addItem(openHistory)

        let openFolder = NSMenuItem(title: "打开保存目录", action: #selector(openFolderAction), keyEquivalent: "")
        openFolder.target = self
        menu.addItem(openFolder)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出映声录屏", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func togglePause() { controller?.togglePause() }
    @objc private func stopRecording() { controller?.stopRecording() }
    @objc private func cancelRecording() { controller?.cancelRecording() }
    @objc private func cancelCountdown() { controller?.cancelCountdown() }
    @objc private func startDisplay() { controller?.mode = .display; controller?.startRecording() }
    @objc private func startWindow() { controller?.mode = .window; controller?.launchWindowSelection() }
    @objc private func startRegion() { controller?.mode = .region; controller?.launchRegionSelection() }
    @objc private func toggleSystemAudio() { controller?.systemAudio.toggle() }
    @objc private func toggleMic() { guard let c = controller else { return }; c.toggleMicrophone(!c.microphone) }
    @objc private func showMain() { controller?.onShowMainWindow?() }
    @objc private func showHistory() { controller?.selectedTab = .history; controller?.onShowMainWindow?() }
    @objc private func openFolderAction() { controller?.openSaveFolder() }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
