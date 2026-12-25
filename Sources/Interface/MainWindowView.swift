import SwiftUI

struct MainWindowView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.55)
                Group {
                    switch controller.selectedTab {
                    case .capture:
                        CaptureView(controller: controller)
                    case .history:
                        HistoryView(controller: controller)
                    case .settings:
                        SettingsView(controller: controller)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .macWindowBackground()

            if let toast = controller.toastMessage {
                ToastBanner(message: toast)
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: controller.toastMessage)
        .frame(minWidth: 780, idealWidth: 840, maxWidth: 1060, minHeight: 600, idealHeight: 650, maxHeight: 840)
        .task {
            await controller.refreshAllSources()
        }
        .sheet(isPresented: $controller.showPermissionSheet) {
            PermissionSheetView(controller: controller)
        }
        .sheet(item: $controller.playingItem) { item in
            VideoPlayerSheet(item: item, history: controller.history)
        }
        .alert("提示", isPresented: Binding(
            get: { controller.alertMessage != nil },
            set: { if !$0 { controller.alertMessage = nil } }
        )) {
            Button("好", role: .cancel) { controller.alertMessage = nil }
        } message: {
            Text(controller.alertMessage ?? "")
        }
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 9) {
                BrandMark(size: 26)
                Text("映声录屏")
                    .font(.system(size: 14.5, weight: .semibold))
            }

            Spacer()

            HStack(spacing: 3) {
                ForEach(MainTab.allCases) { tab in
                    let active = controller.selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            controller.selectedTab = tab
                        }
                        if tab == .history {
                            controller.history.load()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                            if tab == .history && !controller.history.items.isEmpty {
                                Text("\(controller.history.items.count)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.10)))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(active ? .white : .primary)
                        .background(
                            Capsule()
                                .fill(active ? Color.accentColor : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.06))
            )

            Spacer()

            Button {
                controller.permissions.refresh()
                controller.showPermissionSheet = true
            } label: {
                let ok = controller.permissions.screenRecordingGranted
                HStack(spacing: 5) {
                    Circle()
                        .fill(ok ? Brand.systemAudio : Brand.pause)
                        .frame(width: 7, height: 7)
                    Text(ok ? "权限就绪" : "需授权")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill((ok ? Brand.systemAudio : Brand.pause).opacity(0.12))
                )
                .foregroundStyle(ok ? Brand.systemAudio : Brand.pause)
            }
            .buttonStyle(.plain)
            .help("查看或配置系统隐私权限")
        }
        .padding(.horizontal, 18)
        .padding(.top, 22)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }
}

private struct ToastBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Brand.systemAudio)
                .font(.system(size: 13))
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.7)
        )
    }
}
