import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var controller: AppController!
    private var mainWindow: NSWindow!
    private var floatingHUD: FloatingControlPanelController!
    private var regionSelector: RegionSelectorController!
    private var regionBorder: RegionBorderOverlayController!
    private var windowPicker: WindowPickerController!
    private var countdownOverlay: CountdownOverlayController!
    private var statusBar: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        controller = AppController()
        floatingHUD = FloatingControlPanelController(controller: controller)
        regionSelector = RegionSelectorController()
        regionBorder = RegionBorderOverlayController()
        windowPicker = WindowPickerController()
        countdownOverlay = CountdownOverlayController()
        countdownOverlay.onCancel = { [weak controller] in
            controller?.cancelCountdown()
        }
        statusBar = StatusBarController(controller: controller)

        let rootView = MainWindowView(controller: controller)
        let host = NSHostingController(rootView: rootView)
        mainWindow = NSWindow(contentViewController: host)
        mainWindow.title = "映声录屏"
        mainWindow.titleVisibility = .hidden
        mainWindow.titlebarAppearsTransparent = true
        mainWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        mainWindow.isReleasedWhenClosed = false
        mainWindow.center()
        mainWindow.setContentSize(NSSize(width: 840, height: 650))
        mainWindow.delegate = self

        controller.onShowMainWindow = { [weak self] in
            guard let self else { return }
            self.mainWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        controller.onHideMainWindow = { [weak self] in
            self?.mainWindow.orderOut(nil)
        }
        controller.onShowFloatingHUD = { [weak self] in
            self?.floatingHUD.show()
        }
        controller.onHideFloatingHUD = { [weak self] in
            self?.floatingHUD.hide()
        }
        controller.onShowCountdownOverlay = { [weak self] remaining in
            guard let self else { return }
            let total = max(1, self.controller.countdown.rawValue)
            self.countdownOverlay.show(number: remaining, total: total)
        }
        controller.onHideCountdownOverlay = { [weak self] in
            self?.countdownOverlay.hide()
        }
        controller.onShowRegionBorderOverlay = { [weak self] region in
            self?.regionBorder.show(region: region)
        }
        controller.onHideRegionBorderOverlay = { [weak self] in
            self?.regionBorder.hide()
        }
        controller.onLaunchRegionSelector = { [weak self] initial, completion in
            self?.regionSelector.begin(initialRegion: initial, completion: completion)
        }
        controller.onLaunchWindowPicker = { [weak self] candidates, completion in
            self?.windowPicker.begin(candidates: candidates, completion: completion)
        }
        controller.excludedWindowIDsProvider = { [weak self] in
            var ids = Set<CGWindowID>()
            if let hudID = self?.floatingHUD.windowID { ids.insert(hudID) }
            if let borderID = self?.regionBorder.windowID { ids.insert(borderID) }
            if let cdID = self?.countdownOverlay.windowID { ids.insert(cdID) }
            return ids
        }
        controller.onStatusBarUpdate = { [weak self] in
            self?.statusBar.update()
        }

        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindow.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller.phase.isCapturing else {
            controller.stopAudioMonitor()
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = "正在录制中，是否保存并退出？"
        alert.informativeText = "已录制 \(elapsedText(controller.stats.elapsed))。"
        alert.addButton(withTitle: "保存并退出")
        alert.addButton(withTitle: "继续录制")
        let choice = alert.runModal()
        if choice == .alertSecondButtonReturn {
            return .terminateCancel
        }
        controller.onStopFinishedBeforeQuit = {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        controller.stopRecordingForQuit()
        return .terminateLater
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            mainWindow.orderOut(nil)
            return false
        }
        return true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "映声录屏")
        appMenu.addItem(withTitle: "关于映声录屏", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏映声录屏", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出映声录屏", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // Edit menu (for search/rename text fields)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }
}
