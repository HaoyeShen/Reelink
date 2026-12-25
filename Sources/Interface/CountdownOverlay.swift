import AppKit
import SwiftUI

final class CountdownOverlayController {
    private var window: NSWindow?
    private let state = CountdownViewState()
    var onCancel: (() -> Void)?

    var windowID: CGWindowID? {
        guard let num = window?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    func show(number: Int, total: Int) {
        state.number = number
        state.total = max(1, total)

        if window == nil {
            let size: CGFloat = 176
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            win.level = .screenSaver
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = true
            win.ignoresMouseEvents = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            win.sharingType = .none

            let host = NSHostingView(rootView: CountdownBadgeView(state: state, onCancel: { [weak self] in
                self?.onCancel?()
            }))
            win.contentView = host
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let f = screen.frame
                win.setFrameOrigin(NSPoint(x: f.midX - size / 2, y: f.midY - size / 2))
            }
            window = win
        }
        window?.orderFrontRegardless()
    }

    func hide() {
        window?.orderOut(nil)
    }
}

private final class CountdownViewState: ObservableObject {
    @Published var number: Int = 3
    @Published var total: Int = 3
}

private struct CountdownBadgeView: View {
    @ObservedObject var state: CountdownViewState
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.35), radius: 22, y: 8)
            Circle()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 5)
                .padding(14)
            Circle()
                .trim(from: 0, to: CGFloat(state.number) / CGFloat(max(1, state.total)))
                .stroke(Brand.record, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(14)
                .animation(.easeInOut(duration: 0.45), value: state.number)
            VStack(spacing: 4) {
                Text("\(state.number)")
                    .font(.system(size: 62, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.25), value: state.number)
                Button("取消") { onCancel() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(width: 164, height: 164)
        .padding(6)
    }
}
