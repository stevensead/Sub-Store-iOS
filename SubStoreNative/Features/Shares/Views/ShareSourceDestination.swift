import SwiftUI

struct ShareSourceDestination: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss
  let route: ShareSourceRoute

  @State private var subscriptionsStore = SubscriptionsStore()
  @State private var filesStore = FilesStore()
  @State private var isReady = false

  var body: some View {
    ZStack {
      if isReady {
        destination
          .transition(.opacity)
      } else {
        SubStoreFormDeskSkeleton(
          showsSegmented: true,
          showsIconCard: true,
          accessibilityLabelText: "正在加载源资源"
        )
        .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: isReady)
    .task(id: appState.connectionContextID) {
      subscriptionsStore.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL
      )
      filesStore.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL
      )
      switch route.type {
      case .subscription, .collection:
        await subscriptionsStore.load(force: true)
      case .file:
        await filesStore.load(force: true)
      case .unknown:
        break
      }
      isReady = true
    }
  }

  @ViewBuilder
  private var destination: some View {
    switch route.type {
    case .subscription:
      SubscriptionEditorView(
        route: .editSubscription(route.name),
        store: subscriptionsStore,
        presentedInSheet: false,
        onClose: { dismiss() }
      )
    case .collection:
      SubscriptionEditorView(
        route: .editCollection(route.name),
        store: subscriptionsStore,
        presentedInSheet: false,
        onClose: { dismiss() }
      )
    case .file:
      FileEditorView(
        route: .edit(route.name),
        store: filesStore,
        presentedInSheet: false,
        onClose: { dismiss() }
      )
    case .unknown:
      ScrollView {
        EmptyStateCard(
          systemImage: "questionmark.folder",
          title: "无法打开来源",
          message: "该分享使用了当前版本不识别的来源类型。",
          tone: .warn
        )
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.top, 20)
      }
      .background(SubStorePalette.desk.ignoresSafeArea())
    }
  }
}
