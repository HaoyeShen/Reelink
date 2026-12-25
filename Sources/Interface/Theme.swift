import SwiftUI

enum Brand {
    static let record = Color(red: 0.90, green: 0.28, blue: 0.30)
    static let recordDark = Color(red: 0.78, green: 0.19, blue: 0.22)
    static let pause = Color(red: 0.96, green: 0.65, blue: 0.14)
    static let systemAudio = Color(red: 0.07, green: 0.70, blue: 0.56)
    static let micAudio = Color(red: 0.23, green: 0.51, blue: 0.96)
    static let selection = Color(red: 0.19, green: 0.49, blue: 0.96)

    static let cardCorner: CGFloat = 14
    static let controlCorner: CGFloat = 10
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 14
    var cornerRadius: CGFloat = Brand.cardCorner
    var highlighted: Bool = false
    var highlightColor: Color = Brand.record
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
                    .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        highlighted ? highlightColor.opacity(0.65) : Color.primary.opacity(0.08),
                        lineWidth: highlighted ? 1.5 : 0.75
                    )
            )
    }
}

struct SegmentedMeterView: View {
    let level: Float
    let active: Bool
    var segments: Int = 18
    var height: CGFloat = 7
    var tint: Color = Brand.systemAudio

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let totalSpacing = spacing * CGFloat(max(0, segments - 1))
            let segW = max(2, (geo.size.width - totalSpacing) / CGFloat(segments))
            HStack(spacing: spacing) {
                ForEach(0..<segments, id: \.self) { index in
                    let threshold = Float(index + 1) / Float(segments)
                    let lit = active && level >= threshold - 0.035
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(lit ? color(for: threshold) : Color.primary.opacity(0.09))
                        .frame(width: segW, height: height)
                        .animation(.easeOut(duration: 0.06), value: lit)
                }
            }
        }
        .frame(height: height)
    }

    private func color(for fraction: Float) -> Color {
        if fraction > 0.86 { return Brand.record }
        if fraction > 0.68 { return Brand.pause }
        return tint
    }
}

struct CompactMeterBar: View {
    let level: Float
    let active: Bool
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                Capsule()
                    .fill(level > 0.88 ? Brand.record : (level > 0.70 ? Brand.pause : tint))
                    .frame(width: active ? max(0, geo.size.width * CGFloat(min(1, level))) : 0)
                    .animation(.easeOut(duration: 0.06), value: level)
            }
        }
        .frame(width: 34, height: 5)
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(color.opacity(0.12))
        )
    }
}

struct RecordButtonStyle: ButtonStyle {
    var disabledLook = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: disabledLook
                                ? [Color.gray.opacity(0.6), Color.gray.opacity(0.5)]
                                : (configuration.isPressed ? [Brand.recordDark, Brand.recordDark] : [Brand.record, Brand.recordDark]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: disabledLook ? .clear : Brand.record.opacity(0.32), radius: configuration.isPressed ? 2 : 8, y: configuration.isPressed ? 1 : 3)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.12, green: 0.14, blue: 0.22), Color(red: 0.06, green: 0.07, blue: 0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Brand.record.opacity(0.95), Color(red: 1.0, green: 0.45, blue: 0.35)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.5, size * 0.09)
                )
                .padding(size * 0.18)
            HStack(spacing: max(1, size * 0.06)) {
                Capsule().fill(Color.white.opacity(0.92)).frame(width: max(1.5, size * 0.08), height: size * 0.20)
                Capsule().fill(Brand.record).frame(width: max(1.5, size * 0.08), height: size * 0.34)
                Capsule().fill(Brand.systemAudio).frame(width: max(1.5, size * 0.08), height: size * 0.24)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        )
    }
}

extension View {
    func macWindowBackground() -> some View {
        background(
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .underPageBackgroundColor).opacity(0.65)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}
