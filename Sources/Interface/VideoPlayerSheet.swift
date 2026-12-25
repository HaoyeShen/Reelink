import AVKit
import SwiftUI

struct VideoPlayerSheet: View {
    let item: RecordingItem
    let history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fullFileName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text("\(item.resolutionText) · \(item.fps) FPS")
                        Text("·")
                        Text(elapsedText(item.duration))
                        Text("·")
                        Text(item.audioBadge)
                        Text("·")
                        Text(fileSizeText(item.fileSize))
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    history.openInQuickTime(item)
                } label: {
                    Label("QuickTime 打开", systemImage: "arrow.up.right.square")
                }
                .controlSize(.small)

                Button {
                    history.revealInFinder(item)
                } label: {
                    Label("访达定位", systemImage: "folder")
                }
                .controlSize(.small)

                Button("关闭") {
                    player?.pause()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial)

            Divider()

            if let player {
                VideoPlayer(player: player)
                    .frame(minWidth: 720, minHeight: 420)
            } else {
                Color.black
                    .frame(minWidth: 720, minHeight: 420)
            }
        }
        .onAppear {
            let avPlayer = AVPlayer(url: item.url)
            player = avPlayer
            avPlayer.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
