import SwiftUI

/// 从订阅或文件上下文直接发起创建分享的通用弹窗容器。
struct CreateShareFromResourceView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(ResourceSyncBus.self) private var syncBus

  let type: ShareResourceType
  let name: String

  @State private var store = SharesStore()

  var body: some View {
    NavigationStack {
      ZStack {
        switch store.loadState {
        case .idle, .loading:
          SubStoreFormDeskSkeleton(
            showsSegmented: true,
            showsIconCard: false,
            accessibilityLabelText: L10n.tr("正在加载分享配置")
          )
          .transition(.opacity)
        case .failed(let message):
          VStack {
            Spacer()
            EmptyStateCard(
              systemImage: "exclamationmark.triangle",
              title: L10n.tr("加载失败"),
              message: "\(message)",
              tone: .bad,
              actionTitle: L10n.tr("重试"),
              actionSystemImage: "arrow.clockwise"
            ) {
              Task { await store.load(force: true) }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
            Spacer()
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .deskGround()
          .transition(.opacity)
        default:
          ShareEditorView(
            route: .createSource(type: type, name: name),
            store: store,
            onClose: { dismiss() },
            onDidMutate: { syncBus.notifySharesChanged() }
          )
          .transition(.opacity)
        }
      }
      .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    }
    .tint(SubStorePalette.control)
    .task(id: "\(appState.connectionContextID.uuidString)-\(appState.environment?.secretPath ?? "")") {
      store.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL,
        shareBaseURL: appState.currentProfile?.shareBaseURL,
        secretPath: appState.environment?.secretPath
      )
      await store.load(force: true)
    }
  }
}
