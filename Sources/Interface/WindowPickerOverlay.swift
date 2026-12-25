import AppKit

/// Interactive click-to-pick window overlay across displays.
final class WindowPickerController {
    private var windows: [WindowPickerOverlayWindow] = []
    private var completion: ((WindowEntry?) -> Void)?

    func begin(candidates: [WindowEntry], completion: @escaping (WindowEntry?) -> Void) {
        end()
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)
        let primaryHeight = NSScreen.screens.first(where: { $0.captureID == CGMainDisplayID() })?.frame.height ?? (NSScreen.main?.frame.height ?? 0)

        for screen in NSScreen.screens {
            let win = WindowPickerOverlayWindow(screen: screen)
            let view = WindowPickerOverlayView(
                screenFrame: screen.frame,
                primaryHeight: primaryHeight,
                candidates: candidates
            )
            view.onPick = { [weak self] entry in
                self?.finish(entry)
            }
            view.onCancel = { [weak self] in
                self?.finish(nil)
            }
            win.contentView = view
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(view)
            windows.append(win)
        }
    }

    private func finish(_ entry: WindowEntry?) {
        let cb = completion
        completion = nil
        end()
        cb?(entry)
    }

    func end() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
    }
}

private final class WindowPickerOverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        sharingType = .none
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class WindowPickerOverlayView: NSView {
    private let screenFrame: CGRect
    private let primaryHeight: CGFloat
    private let candidates: [WindowEntry]
    private var hovered: WindowEntry?
    var onPick: ((WindowEntry) -> Void)?
    var onCancel: (() -> Void)?

    init(screenFrame: CGRect, primaryHeight: CGFloat, candidates: [WindowEntry]) {
        self.screenFrame = screenFrame
        self.primaryHeight = primaryHeight
        self.candidates = candidates
        super.init(frame: NSRect(origin: .zero, size: screenFrame.size))
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func localRect(for entry: WindowEntry) -> CGRect {
        let globalAppKit = RegionGeometry.quartzGlobalToAppKit(entry.frame, primaryDisplayHeight: primaryHeight)
        return CGRect(
            x: globalAppKit.minX - screenFrame.minX,
            y: globalAppKit.minY - screenFrame.minY,
            width: globalAppKit.width,
            height: globalAppKit.height
        )
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = candidates.first(where: { localRect(for: $0).contains(pt) })
        if hit?.id != hovered?.id {
            hovered = hit
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let hovered {
            onPick?(hovered)
        } else {
            onCancel?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.26).setFill()
        let bg = NSBezierPath(rect: bounds)
        if let hovered {
            let r = localRect(for: hovered).intersection(bounds)
            if !r.isEmpty {
                bg.appendRect(r)
                bg.windingRule = .evenOdd
            }
        }
        bg.fill()

        if let hovered {
            let r = localRect(for: hovered).intersection(bounds)
            if !r.isEmpty {
                let fill = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
                NSColor(red: 0.19, green: 0.49, blue: 0.96, alpha: 0.16).setFill()
                fill.fill()
                NSColor(red: 0.19, green: 0.49, blue: 0.96, alpha: 0.95).setStroke()
                fill.lineWidth = 3
                fill.stroke()

                let label = "\(hovered.appName) — \(hovered.displayTitle)  (\(Int(hovered.frame.width))×\(Int(hovered.frame.height)))"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
                let textSize = (label as NSString).size(withAttributes: attrs)
                let pillRect = CGRect(
                    x: max(12, min(bounds.width - textSize.width - 40, r.midX - textSize.width / 2 - 14)),
                    y: max(16, min(bounds.height - 46, r.midY - 17)),
                    width: textSize.width + 28,
                    height: 34
                )
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: 17, yRadius: 17)
                NSColor.black.withAlphaComponent(0.75).setFill()
                pill.fill()
                (label as NSString).draw(at: CGPoint(x: pillRect.minX + 14, y: pillRect.minY + 8), withAttributes: attrs)
            }
        } else {
            let hint = "点击任意窗口开始选中 · Esc 取消"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = (hint as NSString).size(withAttributes: attrs)
            let pillRect = CGRect(x: bounds.midX - size.width / 2 - 18, y: bounds.maxY - 90, width: size.width + 36, height: 36)
            let pill = NSBezierPath(roundedRect: pillRect, xRadius: 18, yRadius: 18)
            NSColor.black.withAlphaComponent(0.72).setFill()
            pill.fill()
            (hint as NSString).draw(at: CGPoint(x: pillRect.minX + 18, y: pillRect.minY + 9), withAttributes: attrs)
        }
    }
}
