import AppKit

/// Interactive multi-display region selector supporting:
/// - Click-drag to draw a new region
/// - 8 resize handles (corners & edges)
/// - Drag inside selection to move
/// - Arrow keys to nudge (Shift + Arrow = 10pt)
/// - Enter to confirm, Escape to cancel
final class RegionSelectorController {
    private var windows: [RegionOverlayWindow] = []
    private var completion: ((Region?) -> Void)?
    private var activeScreenID: CGDirectDisplayID?

    func begin(initialRegion: Region?, completion: @escaping (Region?) -> Void) {
        end()
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)

        for screen in NSScreen.screens {
            let win = RegionOverlayWindow(screen: screen)
            let view = RegionSelectorView(screen: screen)
            if let initialRegion, initialRegion.displayID == screen.captureID {
                let local = RegionGeometry.sourceRectToLocalAppKit(initialRegion.rect, displaySize: screen.frame.size)
                view.selection = local
                activeScreenID = screen.captureID
            }
            view.onSelectionStarted = { [weak self] displayID in
                self?.activeScreenID = displayID
                self?.clearOtherScreens(except: displayID)
            }
            view.onConfirm = { [weak self] region in
                self?.finish(with: region)
            }
            view.onCancel = { [weak self] in
                self?.finish(with: nil)
            }
            win.contentView = view
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(view)
            windows.append(win)
        }
    }

    private func clearOtherScreens(except displayID: CGDirectDisplayID) {
        for win in windows {
            if let v = win.contentView as? RegionSelectorView, v.displayID != displayID {
                v.selection = nil
                v.needsDisplay = true
            }
        }
    }

    private func finish(with region: Region?) {
        let cb = completion
        completion = nil
        end()
        cb?(region)
    }

    func end() {
        for win in windows {
            win.orderOut(nil)
        }
        windows.removeAll()
    }
}

private final class RegionOverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        sharingType = .none
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private enum DragMode {
    case none
    case creating(CGPoint)
    case moving(startPoint: CGPoint, original: CGRect)
    case resizing(handle: Handle, original: CGRect)
}

private enum Handle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

private final class RegionSelectorView: NSView {
    let displayID: CGDirectDisplayID
    let screenScale: CGFloat
    let displaySize: CGSize
    var selection: CGRect? { didSet { layoutToolbar(); needsDisplay = true } }
    var onSelectionStarted: ((CGDirectDisplayID) -> Void)?
    var onConfirm: ((Region) -> Void)?
    var onCancel: (() -> Void)?

    private var dragMode: DragMode = .none
    private let toolbar = NSVisualEffectView()
    private let confirmBtn = NSButton(title: "确定选区", target: nil, action: nil)
    private let cancelBtn = NSButton(title: "取消", target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "")

    init(screen: NSScreen) {
        displayID = screen.captureID
        screenScale = screen.backingScaleFactor
        displaySize = screen.frame.size
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        setupToolbar()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    private func setupToolbar() {
        toolbar.material = .hudWindow
        toolbar.blendingMode = .withinWindow
        toolbar.state = .active
        toolbar.wantsLayer = true
        toolbar.layer?.cornerRadius = 10
        toolbar.layer?.masksToBounds = true
        toolbar.isHidden = true

        sizeLabel.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        sizeLabel.textColor = .white

        cancelBtn.bezelStyle = .rounded
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelTapped)

        confirmBtn.bezelStyle = .rounded
        confirmBtn.keyEquivalent = "\r"
        confirmBtn.bezelColor = NSColor(red: 0.90, green: 0.28, blue: 0.30, alpha: 1)
        confirmBtn.target = self
        confirmBtn.action = #selector(confirmTapped)

        let stack = NSStackView(views: [sizeLabel, cancelBtn, confirmBtn])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        toolbar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: toolbar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor)
        ])
        addSubview(toolbar)
    }

    @objc private func confirmTapped() {
        guard let sel = selection else { return }
        let sourceRect = RegionGeometry.localAppKitToSourceRect(sel, displaySize: displaySize)
        onConfirm?(Region(displayID: displayID, rect: sourceRect, displaySize: displaySize))
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    private func layoutToolbar() {
        guard let sel = selection else {
            toolbar.isHidden = true
            return
        }
        let pxW = Int((sel.width * screenScale).rounded())
        let pxH = Int((sel.height * screenScale).rounded())
        sizeLabel.stringValue = "\(pxW) × \(pxH) px"
        toolbar.layoutSubtreeIfNeeded()
        let barSize = toolbar.fittingSize
        var x = sel.midX - barSize.width / 2
        x = max(12, min(bounds.width - barSize.width - 12, x))
        var y = sel.minY - barSize.height - 12
        if y < 12 {
            y = min(bounds.height - barSize.height - 12, sel.maxY + 12)
        }
        toolbar.frame = CGRect(x: x, y: y, width: barSize.width, height: barSize.height)
        toolbar.isHidden = false
    }

    private func handlePoints(for rect: CGRect) -> [(Handle, CGPoint)] {
        [
            (.topLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.top, CGPoint(x: rect.midX, y: rect.maxY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.maxY)),
            (.right, CGPoint(x: rect.maxX, y: rect.midY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.bottom, CGPoint(x: rect.midX, y: rect.minY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.left, CGPoint(x: rect.minX, y: rect.midY))
        ]
    }

    private func hitTestHandle(at pt: CGPoint, in rect: CGRect) -> Handle? {
        let hitRadius: CGFloat = 10
        for (handle, hPt) in handlePoints(for: rect) {
            if hypot(pt.x - hPt.x, pt.y - hPt.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.38).setFill()
        let maskPath = NSBezierPath(rect: bounds)
        if let sel = selection {
            maskPath.appendRect(sel)
            maskPath.windingRule = .evenOdd
        }
        maskPath.fill()

        if let sel = selection {
            let border = NSBezierPath(rect: sel.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 2
            NSColor(red: 0.23, green: 0.56, blue: 1.0, alpha: 1).setStroke()
            border.stroke()

            let dash = NSBezierPath(rect: sel.insetBy(dx: 0.5, dy: 0.5))
            dash.lineWidth = 1
            dash.setLineDash([5, 4], count: 2, phase: 0)
            NSColor.white.withAlphaComponent(0.85).setStroke()
            dash.stroke()

            // Resize handles
            for (_, hPt) in handlePoints(for: sel) {
                let knob = CGRect(x: hPt.x - 5, y: hPt.y - 5, width: 10, height: 10)
                let path = NSBezierPath(ovalIn: knob)
                NSColor.white.setFill()
                path.fill()
                NSColor(red: 0.19, green: 0.49, blue: 0.96, alpha: 1).setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
        } else {
            // Hint pill
            let hint = "拖拽框选录制区域 · 支持调整大小与拖动位置 · Esc 取消"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = (hint as NSString).size(withAttributes: attrs)
            let pillRect = CGRect(
                x: bounds.midX - size.width / 2 - 20,
                y: bounds.midY - size.height / 2 - 10,
                width: size.width + 40,
                height: size.height + 20
            )
            let pill = NSBezierPath(roundedRect: pillRect, xRadius: 12, yRadius: 12)
            NSColor.black.withAlphaComponent(0.68).setFill()
            pill.fill()
            (hint as NSString).draw(
                at: CGPoint(x: pillRect.minX + 20, y: pillRect.minY + 10),
                withAttributes: attrs
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let sel = selection {
            if let handle = hitTestHandle(at: pt, in: sel) {
                dragMode = .resizing(handle: handle, original: sel)
                return
            }
            if sel.contains(pt) {
                dragMode = .moving(startPoint: pt, original: sel)
                return
            }
        }
        onSelectionStarted?(displayID)
        dragMode = .creating(pt)
        selection = CGRect(x: pt.x, y: pt.y, width: 1, height: 1)
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .creating(let start):
            let raw = CGRect(x: min(start.x, pt.x), y: min(start.y, pt.y), width: abs(pt.x - start.x), height: abs(pt.y - start.y))
            selection = raw.intersection(bounds)
        case .moving(let start, let orig):
            let dx = pt.x - start.x
            let dy = pt.y - start.y
            let nx = max(0, min(bounds.width - orig.width, orig.minX + dx))
            let ny = max(0, min(bounds.height - orig.height, orig.minY + dy))
            selection = CGRect(x: nx, y: ny, width: orig.width, height: orig.height)
        case .resizing(let handle, let orig):
            var minX = orig.minX, maxX = orig.maxX, minY = orig.minY, maxY = orig.maxY
            switch handle {
            case .topLeft: minX = pt.x; maxY = pt.y
            case .top: maxY = pt.y
            case .topRight: maxX = pt.x; maxY = pt.y
            case .right: maxX = pt.x
            case .bottomRight: maxX = pt.x; minY = pt.y
            case .bottom: minY = pt.y
            case .bottomLeft: minX = pt.x; minY = pt.y
            case .left: minX = pt.x
            }
            let minSide = RegionGeometry.minimumSide
            let x0 = max(0, min(minX, maxX - minSide))
            let x1 = min(bounds.width, max(maxX, minX + minSide))
            let y0 = max(0, min(minY, maxY - minSide))
            let y1 = min(bounds.height, max(maxY, minY + minSide))
            selection = CGRect(x: x0, y: y0, width: max(minSide, x1 - x0), height: max(minSide, y1 - y0))
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = .none
        if let sel = selection, (sel.width < RegionGeometry.minimumSide || sel.height < RegionGeometry.minimumSide) {
            let clampedW = max(RegionGeometry.minimumSide, sel.width)
            let clampedH = max(RegionGeometry.minimumSide, sel.height)
            let x = max(0, min(bounds.width - clampedW, sel.minX))
            let y = max(0, min(bounds.height - clampedH, sel.minY))
            selection = CGRect(x: x, y: y, width: clampedW, height: clampedH)
        }
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: // Esc
            onCancel?()
        case 36, 76: // Return / Enter
            confirmTapped()
        case 123: // Left
            nudge(dx: -step, dy: 0)
        case 124: // Right
            nudge(dx: step, dy: 0)
        case 125: // Down
            nudge(dx: 0, dy: -step)
        case 126: // Up
            nudge(dx: 0, dy: step)
        default:
            super.keyDown(with: event)
        }
    }

    private func nudge(dx: CGFloat, dy: CGFloat) {
        guard let sel = selection else { return }
        let nx = max(0, min(bounds.width - sel.width, sel.minX + dx))
        let ny = max(0, min(bounds.height - sel.height, sel.minY + dy))
        selection = CGRect(x: nx, y: ny, width: sel.width, height: sel.height)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}

/// Click-through recording frame border shown around the active region (excluded from video capture).
final class RegionBorderOverlayController {
    private var window: NSWindow?

    var windowID: CGWindowID? {
        guard let num = window?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    func show(region: Region) {
        hide()
        guard let screen = NSScreen.screens.first(where: { $0.captureID == region.displayID }) else { return }
        let globalRect = RegionGeometry.regionToGlobalAppKit(region, screenFrame: screen.frame)
        let padded = globalRect.insetBy(dx: -3, dy: -3)

        let win = NSWindow(contentRect: padded, styleMask: .borderless, backing: .buffered, defer: false)
        win.level = .statusBar
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.sharingType = .none

        let borderView = DashedBorderView(frame: NSRect(origin: .zero, size: padded.size))
        win.contentView = borderView
        win.orderFrontRegardless()
        window = win
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }
}

private final class DashedBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2.0
        path.setLineDash([7, 4], count: 2, phase: 0)
        NSColor(red: 0.90, green: 0.28, blue: 0.30, alpha: 0.95).setStroke()
        path.stroke()
    }
}
