import SwiftUI
import UIKit

struct SubscriptionListView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores
  @Environment(\.openURL) private var openURL

  private var store: SubscriptionsStore { tabStores.subscriptions }
  private var isTabActive: Bool { coordinator.isActive(logicalSection: .subscriptions) }
  private var supportsArchive: Bool { appState.environment?.supportsArchive ?? true }

  @State private var activeSheet: ActiveSheet?
  @State private var pendingCreateRoute: SubscriptionsRoute?
  @State private var pendingImportFromCreateSheet = false
  @State private var showsImporter = false
  @State private var pendingDeletion: PendingDeletion?
  @State private var editMode = EditMode.inactive
  @State private var previewPresentation: ListPreviewPresentation?
  @State private var sharePresentation: ListSharePresentation?
  @State private var previewError: String?
  @State private var previewTask: Task<Void, Never>?
  @State private var copyFeedbackTrigger = 0

  var body: some View {
    @Bindable var store = store

    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreResourceListSkeleton(
          showsSearchBar: true,
          showsChips: true,
          cardCount: 6,
          accessibilityLabel: L10n.tr("正在加载订阅")
        ) {
          SubStoreSkeletonTabHeader(title: L10n.tr("订阅"))
        }
        .transition(.opacity)
      case .failed(let message):
        ScrollView {
          VStack(spacing: 16) {
            TabHello(L10n.tr("订阅"))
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
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          }
          .padding(.bottom, 24)
        }
        .listGround()
        .subStoreScrollEdgeSoftBottom()
        .transition(.opacity)
      default:
        subscriptionList
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    .subStoreTabTopBar {
      topBarTrailing
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .sheet(
      item: $activeSheet,
      onDismiss: {
        if let route = pendingCreateRoute {
          pendingCreateRoute = nil
          activeSheet = .editor(route)
        } else if pendingImportFromCreateSheet {
          pendingImportFromCreateSheet = false
          showsImporter = true
        }
      }
    ) { sheet in
      switch sheet {
      case .export(let item):
        SubscriptionExportSheet(item: item, store: store)
      case .editor(let route):
        NavigationStack {
          SubscriptionEditorView(
            route: route,
            store: store,
            presentedInSheet: true,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifySubscriptionsChanged(source: .subscriptions) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .createType:
        NewSubscriptionTypeSheet(
          onSelect: { route in
            pendingCreateRoute = route
            activeSheet = nil
          },
          onImport: {
            pendingImportFromCreateSheet = true
            activeSheet = nil
          }
        )
      case .shareFile(let file):
        ActivityView(items: [file.url])
          .presentationDetents([.medium])
      case .tagManagement:
        ResourceTagManagementSheet(
          store: store,
          onDidMutate: { syncBus.notifySubscriptionsChanged(source: .subscriptions) }
        )
      case .logs:
        BackendLogsSheet()
      }
    }
    .subStoreDocumentPicker(isPresented: $showsImporter) { result in
      Task { await importFile(result) }
    }
    .sheet(item: $pendingDeletion) { target in
      switch target {
      case .single(let item):
        SubStoreConfirmSheet.resourceDelete(
          title: item.kind == .collection ? L10n.tr("删除组合订阅") : L10n.tr("删除单条订阅"),
          subject: SubStoreConfirmSheet.Subject(
            icon: item.systemImage,
            name: item.displayTitle,
            meta: item.meta
          ),
          reason: L10n.tr("移到归档后可随时从归档回收站恢复；永久删除无法撤销。"),
          legacyReason: L10n.tr("永久删除后无法撤销，请确认继续操作。"),
          supportsArchive: supportsArchive,
          onArchive: {
            delete(item, mode: .archive)
          },
          onDelete: {
            delete(item, mode: .permanent)
          }
        )
      case .batch(let count):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久删除订阅"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "square.stack.3d.up",
            name: L10n.tr("已选 %lld 项订阅", Int64(count)),
            meta: L10n.tr("单条与组合订阅")
          ),
          reason: L10n.tr("将永久删除所选的 %lld 项订阅，删除后无法恢复。", Int64(count)),
          confirmTitle: L10n.tr("永久删除")
        ) {
          deleteSelected(mode: .permanent)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      selectionTray
    }
    .fullScreenCover(item: $previewPresentation) { presentation in
      SubscriptionPreviewView(result: presentation.result, store: store) {
        try await store.preview(kind: presentation.kind, name: presentation.name)
      }
    }
    .fullScreenCover(item: $sharePresentation) { presentation in
      CreateShareFromResourceView(type: presentation.type, name: presentation.name)
    }
    .alert(
      L10n.tr("预览失败"),
      isPresented: Binding(
        get: { previewError != nil },
        set: { if !$0 { previewError = nil } }
      )
    ) {
      Button(L10n.tr("好")) { previewError = nil }
    } message: {
      Text(previewError ?? "")
    }
    .onChange(of: store.writeState) { _, state in
      if case .succeeded(let message) = state, message == L10n.tr("已移到归档") {
        // 归档成功由专用 Undo Toast 负责展示，避免覆盖撤销按钮。
        return
      }
      notifications.update(state, channel: "subscriptions.write")
    }
    .task(id: "\(appState.connectionContextID.uuidString)-\(isTabActive)") {
      guard isTabActive else { return }
      store.bindContext(
        appState.connectionContextID.uuidString,
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL
      )
      await store.loadIfNeeded()
    }
    .refreshable {
      await store.load(force: true)
    }
    .onChange(of: coordinator.target) { _, _ in
      handleNavigationTarget()
    }
    .onAppear(perform: handleNavigationTarget)
    .onChange(of: coordinator.command) { _, command in
      handleCommand(command)
    }
    .onChange(of: store.isFiltering) { _, filtering in
      if filtering && editMode.isEditing {
        editMode = .inactive
      }
    }
    .onDisappear {
      previewTask?.cancel()
    }
    .environment(\.editMode, $editMode)
  }

  // MARK: - 顶栏右侧动作（最多 2 枚 42×42pt 玻璃圆钮）

  @ViewBuilder
  private var topBarTrailing: some View {
    if store.isSelectionMode {
      Button(L10n.tr("完成")) {
        withAnimation(.snappy) {
          store.exitSelectionMode()
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .disabled(store.isRunningBatchOperation)
      .accessibilityIdentifier("完成订阅多选")
    } else if editMode.isEditing {
      Button(L10n.tr("完成")) {
        withAnimation(.snappy) {
          editMode = .inactive
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .accessibilityIdentifier("完成排序")
    } else {
      Menu {
        if !store.subscriptions.isEmpty || !store.collections.isEmpty {
          Button(L10n.tr("进入多选清理"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              editMode = .inactive
              store.isSelectionMode = true
            }
          }
        }
        if !store.isFiltering && (!store.subscriptions.isEmpty || !store.collections.isEmpty) {
          Button(L10n.tr("调整排序"), systemImage: "arrow.up.arrow.down") {
            withAnimation(.snappy) {
              store.exitSelectionMode()
              editMode = .active
            }
          }
        }
        Button(L10n.tr("管理标签"), systemImage: "tag") {
          activeSheet = .tagManagement
        }
        Button(L10n.tr("刷新全部流量"), systemImage: "arrow.clockwise") {
          store.refreshAllFlows()
        }
        Button(L10n.tr("清理后端缓存"), systemImage: "sparkles") {
          refreshBackendCache()
        }
        Divider()
        Button(L10n.tr("打开实时日志"), systemImage: "doc.text.magnifyingglass") {
          activeSheet = .logs
        }
      } label: {
        Image(systemName: "ellipsis")
          .font(SubStoreTypography.icon(17, .medium))
          .foregroundStyle(SubStorePalette.ink)
          .frame(
            minWidth: SubStoreMetrics.Size.glassCircleButton,
            minHeight: SubStoreMetrics.Size.glassCircleButton
          )
          .contentShape(Circle().inset(by: -1))
          .subStoreGlass(.surface, in: Capsule(), interactive: true)
      }
      .accessibilityLabel(L10n.tr("更多操作"))
      .accessibilityIdentifier("订阅更多操作")

      let isBackgroundQuota = preferences.quotaDisplayMode == .progressBackground
      GlassCircleButton(
        systemImage: isBackgroundQuota ? "rectangle.lefthalf.inset.filled" : "chart.pie",
        accessibilityLabel: isBackgroundQuota ? L10n.tr("切换为右上角圆圈进度显示") : L10n.tr("切换为卡片背景进度显示")
      ) {
        withAnimation(.snappy(duration: 0.22)) {
          preferences.quotaDisplayMode = isBackgroundQuota ? .ringAndText : .progressBackground
        }
        copyFeedbackTrigger += 1
      }
      .accessibilityIdentifier("切换流量进度样式")

      GlassCircleButton(
        systemImage: "plus",
        accessibilityLabel: L10n.tr("新建订阅")
      ) {
        activeSheet = .createType
      }
      .accessibilityIdentifier("新建订阅")
    }
  }

  // MARK: - Flat App 主列表

  private var subscriptionList: some View {
    @Bindable var store = store
    return ScrollViewReader { scrollProxy in
      List {
        // 顶部大标题、搜索框与筛选胶囊自然随列表滚动
        VStack(alignment: .leading, spacing: 12) {
          TabHello(L10n.tr("订阅")) {
            Text(
              verbatim:
                L10n.tr("%lld 条单条 · %lld 个组合", Int64(store.subscriptions.count), Int64(store.collections.count))
            )
            .monospacedDigit()
          }
          .accessibilityIdentifier("订阅页面标题")

          SubStoreSearchField(L10n.tr("搜索订阅名称、备注或标签"), text: $store.searchText)
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
            .accessibilityIdentifier("搜索订阅")

          filterChipsRow
        }
        .padding(.bottom, 2)
        .plainRow()

        if store.subscriptions.isEmpty && store.collections.isEmpty {
          EmptyStateCard(
            systemImage: "rectangle.stack.badge.plus",
            title: L10n.tr("还没有订阅"),
            message: L10n.tr("新建远程或本地订阅，或直接导入 Sub-Store JSON 定义。"),
            tone: .blue,
            actionTitle: L10n.tr("新建订阅"),
            actionSystemImage: "plus"
          ) {
            activeSheet = .createType
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 16)
          .plainRow()
        } else if store.filteredSubscriptions.isEmpty && store.filteredCollections.isEmpty {
          EmptyStateCard(
            systemImage: "magnifyingglass",
            title: L10n.tr("没有匹配的订阅"),
            message: L10n.tr("尝试更改搜索词或清除当前筛选条件。"),
            tone: .neutral,
            actionTitle: L10n.tr("清除筛选"),
            actionSystemImage: "xmark.circle"
          ) {
            store.clearFilters()
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 16)
          .plainRow()
        } else {
          if !store.filteredSubscriptions.isEmpty {
            Section {
              if !preferences.subscriptionsSectionCollapsed {
                ForEach(store.filteredSubscriptions) { subscription in
                  subscriptionCell(subscription)
                    .plainRow()
                    .id(Self.subscriptionScrubberID(subscription.name))
                }
                .onMove { offsets, destination in
                  Task { await store.moveSubscriptions(from: offsets, to: destination) }
                }
              }
            } header: {
              collapsibleSectionHeader(
                title: L10n.tr("单条订阅"),
                accessibilityKey: "单条订阅",
                count: store.filteredSubscriptions.count,
                collapsed: preferences.subscriptionsSectionCollapsed,
                topPadding: SubStoreMetrics.Spacing.sectionTopFirst
              ) {
                withAnimation(.snappy(duration: 0.2)) {
                  preferences.subscriptionsSectionCollapsed.toggle()
                }
              }
            }
          }

          if !store.filteredCollections.isEmpty {
            Section {
              if !preferences.collectionsSectionCollapsed {
                ForEach(store.filteredCollections) { collection in
                  collectionCell(collection)
                    .plainRow()
                    .id(Self.collectionScrubberID(collection.name))
                }
                .onMove { offsets, destination in
                  Task { await store.moveCollections(from: offsets, to: destination) }
                }
              }
            } header: {
              collapsibleSectionHeader(
                title: L10n.tr("组合订阅"),
                accessibilityKey: "组合订阅",
                count: store.filteredCollections.count,
                collapsed: preferences.collectionsSectionCollapsed,
                topPadding: store.filteredSubscriptions.isEmpty
                  ? SubStoreMetrics.Spacing.sectionTopFirst
                  : SubStoreMetrics.Spacing.sectionTopSubsequent
              ) {
                withAnimation(.snappy(duration: 0.2)) {
                  preferences.collectionsSectionCollapsed.toggle()
                }
              }
            }
          }
        }
      }
      .plainList(bottomMargin: SubStoreMetrics.Spacing.tabBottomClearance)
      .scrollDismissesKeyboard(.interactively)
      .subStoreListQuickScrubber(items: scrubberItems, scrollProxy: scrollProxy)
    }
  }

  private var scrubberItems: [ListQuickScrubberItem] {
    guard !store.subscriptions.isEmpty || !store.collections.isEmpty else { return [] }
    guard !store.filteredSubscriptions.isEmpty || !store.filteredCollections.isEmpty else {
      return []
    }
    var result: [ListQuickScrubberItem] = []
    if !store.filteredSubscriptions.isEmpty && !preferences.subscriptionsSectionCollapsed {
      result.reserveCapacity(
        store.filteredSubscriptions.count
          + (preferences.collectionsSectionCollapsed ? 0 : store.filteredCollections.count)
      )
      for subscription in store.filteredSubscriptions {
        let title =
          subscription.displayName?
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .nilIfEmpty ?? subscription.name
        result.append(
          ListQuickScrubberItem(
            id: Self.subscriptionScrubberID(subscription.name),
            title: title,
            meta: scrubberMeta(for: subscription)
          )
        )
      }
    }
    if !store.filteredCollections.isEmpty && !preferences.collectionsSectionCollapsed {
      for collection in store.filteredCollections {
        let title =
          collection.displayName?
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .nilIfEmpty ?? collection.name
        result.append(
          ListQuickScrubberItem(
            id: Self.collectionScrubberID(collection.name),
            title: title,
            meta: scrubberMeta(for: collection)
          )
        )
      }
    }
    return result
  }

  private func scrubberMeta(for subscription: Subscription) -> String {
    if let firstTag = orderedUniqueTags([subscription.tag ?? []]).first {
      return L10n.tr("单条 · %@", firstTag)
    }
    return subscription.source == .remote ? L10n.tr("单条 · 远程") : L10n.tr("单条 · 本地")
  }

  private func scrubberMeta(for collection: Collection) -> String {
    if !collection.subscriptions.isEmpty {
      return L10n.tr("组合 · %lld 条", Int64(collection.subscriptions.count))
    }
    if let firstTag = orderedUniqueTags([collection.tag ?? []]).first {
      return L10n.tr("组合 · %@", firstTag)
    }
    return L10n.tr("组合订阅")
  }

  private static func subscriptionScrubberID(_ name: String) -> String {
    "sub:\(name)"
  }

  private static func collectionScrubberID(_ name: String) -> String {
    "col:\(name)"
  }

  private var filterChipsRow: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        SubStoreFilterChip(L10n.tr("全部"), selected: store.listFilter == .all) {
          store.listFilter = .all
        }
        ForEach(store.tags, id: \.self) { tag in
          SubStoreFilterChip(
            Text(verbatim: tag),
            selected: store.listFilter == .tag(tag)
          ) {
            store.listFilter = .tag(tag)
          }
        }
        if store.hasRemoteSubscriptions {
          SubStoreFilterChip(L10n.tr("远程订阅"), selected: store.listFilter == .remote) {
            store.listFilter = .remote
          }
        }
        if store.hasLocalSubscriptions {
          SubStoreFilterChip(L10n.tr("本地订阅"), selected: store.listFilter == .local) {
            store.listFilter = .local
          }
        }
        if !store.tags.isEmpty && store.hasUntaggedItems {
          SubStoreFilterChip(L10n.tr("未分组"), selected: store.listFilter == .untagged) {
            store.listFilter = .untagged
          }
        }
        SubStoreFilterChip(L10n.tr("管理标签"), systemImage: "tag", selected: false) {
          activeSheet = .tagManagement
        }
        .accessibilityIdentifier("订阅管理标签入口")
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func collapsibleSectionHeader(
    title: String,
    accessibilityKey: String,
    count: Int,
    collapsed: Bool,
    topPadding: CGFloat = SubStoreMetrics.Spacing.sectionTopFirst,
    action: @escaping () -> Void
  ) -> some View {
    SubStoreSectionTitle(text: Text(verbatim: title), count: count, topPadding: topPadding) {
      Button(action: action) {
        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
          .font(SubStoreTypography.icon(12, .semibold))
          .foregroundStyle(SubStorePalette.faint)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("\(accessibilityKey)分组开关")
      .accessibilityLabel(collapsed ? L10n.tr("展开分组") : L10n.tr("折叠分组"))
    }
  }

  // MARK: - 列表行与零冲突手势矩阵

  private func subscriptionCell(_ subscription: Subscription) -> some View {
    let previewKey = SubscriptionsStore.previewKey(kind: .subscription, name: subscription.name)
    let isPreviewing = store.previewingKey == previewKey
    let showsRing = preferences.quotaDisplayMode == .ringAndText
    let showsText = preferences.quotaDisplayMode != .hidden
    let usesProgressBackground = preferences.quotaDisplayMode == .progressBackground

    let selectionKey = SubscriptionsStore.SelectionKey.subscription(subscription.name)
    let isSelected = store.selectedKeys.contains(selectionKey)

    return Button {
      if store.isSelectionMode {
        guard !store.isRunningBatchOperation else { return }
        store.toggleSelection(selectionKey)
      } else {
        openExportSheet(for: subscription)
      }
    } label: {
      SubscriptionRowView(
        subscription: subscription,
        flowStates: store.flowStates,
        isPreviewing: isPreviewing,
        isSelectionMode: store.isSelectionMode,
        isSelected: isSelected,
        showsQuotaRing: showsRing,
        showsQuotaText: showsText,
        usesProgressBackground: usesProgressBackground,
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("订阅资源-\(subscription.name)")
    .resourceListCardContextMenu(
      draggable: "substore://subscriptions/\(encoded(subscription.name))"
    ) {
      subscriptionContextMenu(subscription)
    }
    .subStoreVaporizeRemoval(store.vaporizingKeys.contains(selectionKey))
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copyDownloadLink(kind: .subscription, name: subscription.name)
      }
      .tint(SubStorePalette.swipeControl)

      if appState.environment?.supportsShare != false {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          createShare(kind: .subscription, name: subscription.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览节点"), systemImage: "eye") {
        preview(kind: .subscription, name: subscription.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        pendingDeletion = .subscription(subscription)
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        clone(kind: .subscription, name: subscription.name)
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.editSubscription(subscription.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
    .onAppear {
      if subscription.supportsRemoteFlowQuery {
        store.requestFlowIfNeeded(for: subscription.name)
      }
    }
  }

  private func collectionCell(_ collection: Collection) -> some View {
    let previewKey = SubscriptionsStore.previewKey(kind: .collection, name: collection.name)
    let isPreviewing = store.previewingKey == previewKey
    let showsRing = preferences.quotaDisplayMode == .ringAndText
    let showsText = preferences.quotaDisplayMode != .hidden
    let usesProgressBackground = preferences.quotaDisplayMode == .progressBackground

    let selectionKey = SubscriptionsStore.SelectionKey.collection(collection.name)
    let isSelected = store.selectedKeys.contains(selectionKey)

    return Button {
      if store.isSelectionMode {
        guard !store.isRunningBatchOperation else { return }
        store.toggleSelection(selectionKey)
      } else {
        openExportSheet(for: collection)
      }
    } label: {
      SubscriptionRowView(
        collection: collection,
        flowStates: store.flowStates,
        isPreviewing: isPreviewing,
        isSelectionMode: store.isSelectionMode,
        isSelected: isSelected,
        showsQuotaRing: showsRing,
        showsQuotaText: showsText,
        usesProgressBackground: usesProgressBackground,
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("组合订阅资源-\(collection.name)")
    .resourceListCardContextMenu(
      draggable: "substore://collections/\(encoded(collection.name))"
    ) {
      collectionContextMenu(collection)
    }
    .subStoreVaporizeRemoval(store.vaporizingKeys.contains(selectionKey))
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copyDownloadLink(kind: .collection, name: collection.name)
      }
      .tint(SubStorePalette.swipeControl)

      if appState.environment?.supportsShare != false {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          createShare(kind: .collection, name: collection.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览节点"), systemImage: "eye") {
        preview(kind: .collection, name: collection.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        pendingDeletion = .collection(collection)
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        clone(kind: .collection, name: collection.name)
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.editCollection(collection.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
    .onAppear {
      if collection.noFlow != true,
        collection.firstSubFlow != false,
        let first = collection.subscriptions.first
      {
        store.requestFlowIfNeeded(for: first)
      }
    }
  }

  @ViewBuilder
  private func subscriptionContextMenu(_ subscription: Subscription) -> some View {
    let homepageURL = homepageURL(for: subscription.name)

    Button(L10n.tr("导出客户端链接"), systemImage: "square.and.arrow.up.on.square") {
      openExportSheet(for: subscription)
    }
    Button(L10n.tr("即时预览对比"), systemImage: "eye") {
      preview(kind: .subscription, name: subscription.name)
    }
    Button(L10n.tr("编辑"), systemImage: "pencil") {
      activeSheet = .editor(.editSubscription(subscription.name))
    }
    Button(L10n.tr("创建分享"), systemImage: "paperplane") {
      createShare(kind: .subscription, name: subscription.name)
    }
    Button(L10n.tr("克隆配置"), systemImage: "doc.on.doc") {
      Task {
        if await store.cloneSubscription(subscription) != nil {
          syncBus.notifySubscriptionsChanged(source: .subscriptions)
        }
      }
    }
    if subscription.supportsRemoteFlowQuery {
      Button(L10n.tr("刷新单条流量"), systemImage: "arrow.clockwise") {
        Task { await store.refreshFlow(name: subscription.name) }
      }
    }
    if let homepageURL {
      Button(L10n.tr("打开官网"), systemImage: "safari") {
        openURL(homepageURL)
      }
    }
    Divider()
    Button(L10n.tr("导出原始 JSON"), systemImage: "curlybraces") {
      export(kind: .subscription, name: subscription.name, processed: false)
    }
    if supportsArchive {
      Button(L10n.tr("移到归档"), systemImage: "archivebox") {
        archiveWithUndo(kind: .subscription, name: subscription.name)
      }
    }
    Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
      pendingDeletion = .subscription(subscription)
    }
  }

  @ViewBuilder
  private func collectionContextMenu(_ collection: Collection) -> some View {
    let flowName =
      (collection.noFlow != true && collection.firstSubFlow != false)
      ? collection.subscriptions.first
      : nil
    let homepageURL = flowName.flatMap { homepageURL(for: $0) }

    Button(L10n.tr("导出客户端链接"), systemImage: "square.and.arrow.up.on.square") {
      openExportSheet(for: collection)
    }
    Button(L10n.tr("即时预览对比"), systemImage: "eye") {
      preview(kind: .collection, name: collection.name)
    }
    Button(L10n.tr("编辑"), systemImage: "pencil") {
      activeSheet = .editor(.editCollection(collection.name))
    }
    Button(L10n.tr("创建分享"), systemImage: "paperplane") {
      createShare(kind: .collection, name: collection.name)
    }
    Button(L10n.tr("克隆配置"), systemImage: "doc.on.doc") {
      Task {
        if await store.cloneCollection(collection) != nil {
          syncBus.notifySubscriptionsChanged(source: .subscriptions)
        }
      }
    }
    if let flowName {
      Button(L10n.tr("刷新单条流量"), systemImage: "arrow.clockwise") {
        Task { await store.refreshFlow(name: flowName) }
      }
    }
    if let homepageURL {
      Button(L10n.tr("打开官网"), systemImage: "safari") {
        openURL(homepageURL)
      }
    }
    Divider()
    Button(L10n.tr("导出原始 JSON"), systemImage: "curlybraces") {
      export(kind: .collection, name: collection.name, processed: false)
    }
    if supportsArchive {
      Button(L10n.tr("移到归档"), systemImage: "archivebox") {
        archiveWithUndo(kind: .collection, name: collection.name)
      }
    }
    Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
      pendingDeletion = .collection(collection)
    }
  }

  // MARK: - 多选底部玻璃托盘

  @ViewBuilder
  private var selectionTray: some View {
    if let progress = store.batchProgress {
      SubStoreBatchProgressTray(progress: progress)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    } else if store.isSelectionMode {
      HStack(spacing: 8) {
        Button(store.isAllFilteredSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
          store.toggleSelectAll()
        }
        .buttonStyle(.secondary(.regular))
        .disabled(store.visibleSelectionKeys.isEmpty)
        .accessibilityIdentifier("订阅多选全选")

        Spacer(minLength: 4)

        if supportsArchive {
          Button {
            deleteSelected(mode: .archive)
          } label: {
            Label(L10n.tr("归档"), systemImage: "archivebox")
          }
          .buttonStyle(.primary(.regular))
          .disabled(store.selectedCount == 0)
          .accessibilityIdentifier("订阅多选归档")
        }

        Button {
          pendingDeletion = .batch(count: store.selectedCount)
        } label: {
          Label("删除 (\(store.selectedCount))", systemImage: "trash")
        }
        .buttonStyle(.danger(.regular))
        .disabled(store.selectedCount == 0)
        .accessibilityIdentifier("订阅多选删除")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .subStoreGlass(
        .tray,
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous)
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.bottom, 8)
      .transition(.move(edge: .bottom).combined(with: .opacity))
    }
  }

  // MARK: - 行为实现

  private func openExportSheet(for subscription: Subscription) {
    let title = subscription.displayName?.nilIfEmpty ?? subscription.name
    let subtitle: String
    if subscription.noFlow == true {
      subtitle = L10n.tr("不查询流量")
    } else if case .available(let flow) = store.flowStates[subscription.name] {
      subtitle = SubscriptionFlowCaption.formatFlowSummary(flow)
    } else {
      subtitle = subscription.source == .remote ? L10n.tr("远程单条订阅") : L10n.tr("本地单条订阅")
    }
    activeSheet = .export(
      SubscriptionExportTargetItem(
        kind: .subscription,
        name: subscription.name,
        displayTitle: title,
        subtitle: subtitle,
        iconURL: subscription.icon,
        isIconColor: subscription.isIconColor != false,
        iconFit: subscription.iconFit ?? .contain,
        fallbackSystemImage: subscription.source == .remote ? "link" : "doc.plaintext"
      )
    )
  }

  private func openExportSheet(for collection: Collection) {
    let title = collection.displayName?.nilIfEmpty ?? collection.name
    let subtitle: String
    if collection.noFlow != true,
      collection.firstSubFlow != false,
      let first = collection.subscriptions.first,
      case .available(let flow) = store.flowStates[first]
    {
      subtitle = SubscriptionFlowCaption.formatFlowSummary(flow)
    } else {
      subtitle = L10n.tr("组合订阅 · %lld 条来源", Int64(collection.subscriptions.count))
    }
    activeSheet = .export(
      SubscriptionExportTargetItem(
        kind: .collection,
        name: collection.name,
        displayTitle: title,
        subtitle: subtitle,
        iconURL: collection.icon,
        isIconColor: collection.isIconColor != false,
        iconFit: collection.iconFit ?? .contain,
        fallbackSystemImage: "square.stack.3d.up"
      )
    )
  }

  private func homepageURL(for flowName: String) -> URL? {
    guard
      !preferences.hideSubscriptionHomepageButton,
      case .available(let flow) = store.flowStates[flowName],
      let value = flow.appURL,
      let url = URL(string: value),
      ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    else {
      return nil
    }
    return url
  }

  private func archiveWithUndo(kind: SubscriptionResourceKind, name: String) {
    Task {
      let token = await store.delete(kind: kind, name: name, mode: .archive)
      if let token {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
        notifications.show(
          title: L10n.tr("已归档「%@」", name),
          kind: .success,
          duration: 4.5,
          channel: "subscriptions.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await store.restoreArchived(token) {
              syncBus.notifySubscriptionsChanged(source: .subscriptions)
            }
          }
        }
      }
    }
  }

  private func delete(_ value: SingleSubscriptionDeletion, mode: DeleteMode) {
    if mode == .archive {
      archiveWithUndo(kind: value.kind, name: value.name)
    } else {
      Task {
        _ = await store.delete(kind: value.kind, name: value.name, mode: .permanent)
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    }
  }

  private func deleteSelected(mode: DeleteMode) {
    Task {
      let deletedCount = await store.deleteSelected(mode: mode)
      if deletedCount > 0 {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    }
  }

  private func export(
    kind: SubscriptionResourceKind,
    name: String,
    processed: Bool
  ) {
    Task {
      if let url = await store.export(kind: kind, name: name, processed: processed) {
        activeSheet = .shareFile(SharedFile(url: url))
      }
    }
  }

  private func preview(kind: SubscriptionResourceKind, name: String) {
    previewTask?.cancel()
    previewError = nil
    previewTask = Task {
      do {
        let result = try await store.beginPreview(kind: kind, name: name)
        try Task.checkCancellation()
        previewPresentation = ListPreviewPresentation(
          result: result,
          kind: kind,
          name: name
        )
      } catch is CancellationError {
        return
      } catch {
        previewError = error.localizedDescription
      }
      previewTask = nil
    }
  }

  private func copyDownloadLink(kind: SubscriptionResourceKind, name: String) {
    guard
      let url = store.downloadURL(
        kind: kind,
        name: name,
        target: .universal,
        options: preferences.subscriptionDownloadOptions
      )
    else { return }
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    let supportsShare = appState.environment?.supportsShare != false
    notifications.show(
      title: L10n.tr("已复制通用订阅链接"),
      content: supportsShare
        ? L10n.tr("使用分享/同步功能可不泄露路径")
        : L10n.tr("使用同步功能可不泄露路径"),
      kind: .success,
      channel: "subscriptions.copy"
    )
  }

  private func refreshBackendCache() {
    notifications.show(
      title: L10n.tr("正在清理后端缓存…"),
      kind: .progress,
      channel: "backend.cache"
    )
    Task { @MainActor in
      do {
        try await appState.refreshBackendCache()
        syncBus.notifyAllChanged()
        notifications.show(
          title: L10n.tr("后端缓存已刷新"),
          kind: .success,
          channel: "backend.cache"
        )
      } catch {
        notifications.show(
          title: L10n.tr("清理缓存失败：%@", error.localizedDescription),
          kind: .error,
          channel: "backend.cache"
        )
      }
    }
  }

  private func clone(kind: SubscriptionResourceKind, name: String) {
    Task {
      if await store.clone(kind: kind, name: name) {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    }
  }

  private func createShare(kind: SubscriptionResourceKind, name: String) {
    let type: ShareResourceType = kind == .subscription ? .subscription : .collection
    sharePresentation = ListSharePresentation(type: type, name: name)
  }

  private func importFile(_ result: Result<ImportedDocument, Error>) async {
    do {
      let document = try result.get()
      let count = await store.importDefinitions(data: document.data)
      if count > 0 {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    } catch {
      guard !DocumentFileReader.isUserCancelled(error) else { return }
      store.reportWriteError(error)
    }
  }

  private func handleNavigationTarget() {
    guard let target = coordinator.target else { return }
    switch target {
    case .subscription(let name):
      activeSheet = .editor(.editSubscription(name))
    case .collection(let name):
      activeSheet = .editor(.editCollection(name))
    case .importedFile(let url, .subscriptions):
      Task {
        await importFile(Result { try DocumentFileReader.read(url: url) })
        coordinator.consumeTarget {
          if case .importedFile = $0 { return true }
          return false
        }
      }
      return
    default:
      return
    }
    coordinator.consumeTarget { $0 == target }
  }

  private func handleCommand(_ command: NavigationCommand?) {
    guard coordinator.isActive(logicalSection: .subscriptions), let command else { return }
    switch command.kind {
    case .create:
      activeSheet = .createType
    case .refresh:
      Task { await store.load(force: true) }
    }
    coordinator.consumeCommand(command.id)
  }

  private func encoded(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
  }
}

private enum ActiveSheet: Identifiable {
  case export(SubscriptionExportTargetItem)
  case editor(SubscriptionsRoute)
  case createType
  case shareFile(SharedFile)
  case tagManagement
  case logs

  var id: String {
    switch self {
    case .export(let item): "export:\(item.id)"
    case .editor(let route): "editor:\(route.id)"
    case .createType: "createType"
    case .shareFile(let file): "share:\(file.id.uuidString)"
    case .tagManagement: "tagManagement"
    case .logs: "logs"
    }
  }
}

private enum PendingDeletion: Identifiable {
  case single(SingleSubscriptionDeletion)
  case batch(count: Int)

  var id: String {
    switch self {
    case .single(let item): "single:\(item.id.uuidString)"
    case .batch(let count): "batch:\(count)"
    }
  }

  static func subscription(_ subscription: Subscription) -> PendingDeletion {
    .single(SingleSubscriptionDeletion(subscription: subscription))
  }

  static func collection(_ collection: Collection) -> PendingDeletion {
    .single(SingleSubscriptionDeletion(collection: collection))
  }
}

private struct SingleSubscriptionDeletion: Identifiable {
  let id = UUID()
  let kind: SubscriptionResourceKind
  let name: String
  let displayTitle: String
  let meta: String
  let systemImage: String

  init(subscription: Subscription) {
    self.kind = .subscription
    self.name = subscription.name
    self.displayTitle = subscription.displayName?.nilIfEmpty ?? subscription.name
    let sourceLabel = subscription.source == .remote ? L10n.tr("远程单条订阅") : L10n.tr("本地单条订阅")
    self.meta =
      self.displayTitle == subscription.name
      ? sourceLabel
      : "\(sourceLabel) · \(subscription.name)"
    self.systemImage = subscription.source == .remote ? "link" : "doc.plaintext"
  }

  init(collection: Collection) {
    self.kind = .collection
    self.name = collection.name
    self.displayTitle = collection.displayName?.nilIfEmpty ?? collection.name
    let countLabel = L10n.tr("组合订阅 · %lld 条来源", Int64(collection.subscriptions.count))
    self.meta =
      self.displayTitle == collection.name
      ? countLabel
      : "\(countLabel) · \(collection.name)"
    self.systemImage = "square.stack.3d.up"
  }
}

private struct SharedFile: Identifiable {
  let id = UUID()
  let url: URL
}

private struct ListPreviewPresentation: Identifiable {
  let id = UUID()
  let result: SubscriptionPreviewResult
  let kind: SubscriptionResourceKind
  let name: String
}

private struct ListSharePresentation: Identifiable {
  let id = UUID()
  let type: ShareResourceType
  let name: String
}

extension String {
  fileprivate var nilIfEmpty: String? {
    isEmpty ? nil : self
  }
}
