import SwiftUI

struct HistoryView: View {
    @ObservedObject var controller: AppController
    @State private var searchText = ""
    @State private var renamingItem: RecordingItem?
    @State private var renameText = ""
    @State private var pendingDelete: RecordingItem?

    private var filteredItems: [RecordingItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return controller.history.items }
        return controller.history.items.filter {
            $0.fileName.lowercased().contains(q) || $0.audioBadge.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("搜索录制文件…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 220)

                Text("共 \(controller.history.items.count) 条记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Spacer()

                if controller.history.items.contains(where: { !$0.exists }) {
                    Button("清理已失效记录") {
                        controller.history.removeMissingEntries()
                    }
                    .controlSize(.small)
                }

                Button {
                    controller.openSaveFolder()
                } label: {
                    Label("打开保存目录", systemImage: "folder")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)

            Divider().opacity(0.45)

            if filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 36))
                        .foregroundStyle(.tertiary)
                    Text(controller.history.items.isEmpty ? "暂无录制记录" : "没有匹配的录制文件")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredItems) { item in
                            HistoryRowCard(
                                item: item,
                                history: controller.history,
                                onPlay: { controller.playingItem = item },
                                onRename: {
                                    renamingItem = item
                                    renameText = item.fileName
                                },
                                onDelete: { pendingDelete = item },
                                onToast: { controller.showToast($0) }
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
        }
        .alert("重命名录制文件", isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            TextField("新文件名", text: $renameText)
            Button("取消", role: .cancel) { renamingItem = nil }
            Button("保存") {
                if let item = renamingItem {
                    do {
                        try controller.history.rename(item: item, to: renameText)
                        controller.showToast("已重命名为“\(renameText).mp4”")
                    } catch {
                        controller.alertMessage = error.localizedDescription
                    }
                }
                renamingItem = nil
            }
        }
        .confirmationDialog("移到废纸篓？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { item in
            Button("移到废纸篓", role: .destructive) {
                controller.history.delete(item: item, moveToTrash: true)
                controller.showToast("已移到废纸篓")
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("“\(item.fullFileName)”将被移到废纸篓。")
        }
    }
}

private struct HistoryRowCard: View {
    let item: RecordingItem
    let history: HistoryStore
    let onPlay: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onToast: (String) -> Void
    @State private var thumbnail: NSImage?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        GlassCard(padding: 10) {
            HStack(spacing: 13) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Color.primary.opacity(0.07)
                                .overlay(
                                    Image(systemName: item.exists ? "film" : "exclamationmark.triangle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(.secondary)
                                )
                        }
                    }
                    .frame(width: 128, height: 74)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if item.exists {
                        Text(elapsedText(item.duration))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.68)))
                            .padding(5)
                    }
                }
                .onTapGesture {
                    if item.exists { onPlay() }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(item.fileName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if !item.exists {
                            StatusPill(text: "文件已移动或删除", color: Brand.record)
                        }
                    }

                    HStack(spacing: 8) {
                        StatusPill(text: item.mode.title, color: Brand.selection, symbol: item.mode.symbol)
                        StatusPill(text: item.audioBadge, color: item.hasSystemAudio ? Brand.systemAudio : .secondary, symbol: item.hasSystemAudio ? "waveform" : "speaker.slash")
                        Text("\(item.resolutionText) · \(item.fps) FPS")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Text("\(Self.dateFormatter.string(from: item.createdAt)) · \(fileSizeText(item.fileSize))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Button(action: onPlay) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(item.exists ? Color.accentColor : Color.gray.opacity(0.4))
                    }
                    .buttonStyle(.borderless)
                    .disabled(!item.exists)
                    .help("内置预览播放")

                    Button {
                        history.revealInFinder(item)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)
                    .disabled(!item.exists)
                    .help("在访达中显示")

                    Menu {
                        Button("在 QuickTime 中打开") { history.openInQuickTime(item) }.disabled(!item.exists)
                        Button("在访达中显示") { history.revealInFinder(item) }.disabled(!item.exists)
                        Button("拷贝文件") {
                            history.copyFileToClipboard(item)
                            onToast("已拷贝视频文件到剪贴板")
                        }.disabled(!item.exists)
                        Divider()
                        Button("重命名…", action: onRename).disabled(!item.exists)
                        Button("移到废纸篓", role: .destructive, action: onDelete)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 24)
                }
            }
        }
        .task(id: item.id) {
            thumbnail = history.cachedThumbnail(for: item)
            if thumbnail == nil {
                thumbnail = await history.loadThumbnail(for: item)
            }
        }
    }
}
