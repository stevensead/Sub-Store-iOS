import SwiftUI
import UIKit

/// 全局跨模块搜索页（接入 iOS 26 `Tab(role: .search)` 独立搜索圆钮与 iPad 侧栏入口）：
/// - 进入页面即常显搜索框（无需下拉）
/// - 在搜索页再次点击搜索 Tab 按钮（或从其他页双击搜索按钮）立即聚焦搜索框并拉起键盘
/// - 统一搜索订阅（单条 + 组合）、文件、分发（分享 + 同步产物），并完整支持与各主列表一致的左右滑菜单
struct GlobalSearchView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores
  @Environment(\.openURL) private var openURL

  @State private var query = ""
  @State private var isSearchPresented = false
  @State private var scope = GlobalSearchScope.all
  @State private var activeSheet: SearchActiveSheet?
  @State private var confirmSheet: SearchConfirmSheet?
  @State private var pendingShareEditRoute: SharesRoute?
  @State private var subscriptionPreview: SearchSubscriptionPreview?
  @State private var filePreview: SearchFilePreview?
  @State private var createShareTarget: SearchShareTarget?
  @State private var previewError: String?
  @State private var previewTask: Task<Void, Never>?
  @State private var syncTask: Task<Void, Never>?
  @State private var focusTask: Task<Void, Never>?
  @State private var copyFeedbackTrigger = 0
  @State private var isLoadingSources = false

  private var subscriptionsStore: SubscriptionsStore { tabStores.subscriptions }
  private var filesStore: FilesStore { tabStores.files }
  private var sharesStore: SharesStore { tabStores.shares }
  private var artifactsStore: ArtifactsStore { tabStores.artifacts }
  private var isSearchActive: Bool { coordinator.isActive(logicalSection: .search) }
  private var supportsShare: Bool { appState.environment?.supportsShare ?? true }
  private var supportsArchive: Bool { appState.environment?.supportsArchive ?? true }

  private var trimmedQuery: String {
    GlobalSearchMatcher.normalizedQuery(query)
  }

  private var matchedSubscriptions: [Subscription] {
    GlobalSearchMatcher.filterSubscriptions(subscriptionsStore.subscriptions, query: query)
  }

  private var matchedCollections: [Collection] {
    GlobalSearchMatcher.filterCollections(subscriptionsStore.collections, query: query)
  }

  private var matchedFiles: [FileDefinition] {
    GlobalSearchMatcher.filterFiles(filesStore.files, query: query)
  }

  private var matchedShares: [ShareRecord] {
    guard supportsShare else { return [] }
    return GlobalSearchMatcher.filterShares(sharesStore.shares, query: query)
  }

  private var matchedArtifacts: [Artifact] {
    GlobalSearchMatcher.filterArtifacts(artifactsStore.artifacts, query: query)
  }

  private var visibleSubscriptions: [Subscription] {
    scope == .all || scope == .subscriptions ? matchedSubscriptions : []
  }

  private var visibleCollections: [Collection] {
    scope == .all || scope == .subscriptions ? matchedCollections : []
  }

  private var visibleFiles: [FileDefinition] {
    scope == .all || scope == .files ? matchedFiles : []
  }

  private var visibleShares: [ShareRecord] {
    scope == .all || scope == .distribution ? matchedShares : []
  }

  private var visibleArtifacts: [Artifact] {
    scope == .all || scope == .distribution ? matchedArtifacts : []
  }

  private var totalVisibleMatchCount: Int {
    visibleSubscriptions.count
      + visibleCollections.count
      + visibleFiles.count
      + visibleShares.count
      + visibleArtifacts.count
  }

  private var totalSubscriptionMatches: Int {
    matchedSubscriptions.count + matchedCollections.count
  }

  private var totalDistributionMatches: Int {
    matchedShares.count + matchedArtifacts.count
  }

  private var suggestedTags: [String] {
    GlobalSearchMatcher.suggestedTags(
      subscriptions: subscriptionsStore.subscriptions,
      collections: subscriptionsStore.collections,
      files: filesStore.files,
      shares: supportsShare ? sharesStore.shares : [],
      artifacts: artifactsStore.artifacts
    )
  }

  private var totalIndexedSubscriptions: Int {
    subscriptionsStore.subscriptions.count + subscriptionsStore.collections.count
  }

  private var totalIndexedDistribution: Int {
    (supportsShare ? sharesStore.shares.count : 0) + artifactsStore.artifacts.count
  }

  var body: some View {
    List {
      headerBlock
        .plainRow()

      if trimmedQuery.isEmpty {
        idleContent
      } else if totalVisibleMatchCount == 0 {
        EmptyStateCard(
          systemImage: "magnifyingglass",
          title: L10n.tr("没有匹配结果"),
          message: L10n.tr("未在%@中找到「%@」，可尝试切换范围或更换关键词。", scope.title, trimmedQuery),
          tone: .neutral,
          actionTitle: scope == .all ? L10n.tr("清空搜索") : L10n.tr("切换到全部范围"),
          actionSystemImage: scope == .all ? "xmark.circle" : "line.3.horizontal.decrease.circle"
        ) {
          if scope == .all {
            query = ""
          } else {
            scope = .all
          }
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .padding(.top, 16)
        .plainRow()
      } else {
        resultSections
      }
    }
    .plainList(bottomMargin: SubStoreMetrics.Spacing.tabBottomClearance)
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("搜索"))
    .navigationBarTitleDisplayMode(.large)
    .searchable(
      text: $query,
      isPresented: $isSearchPresented,
      placement: .navigationBarDrawer(displayMode: .always),
      prompt: L10n.tr("搜索订阅、文件、分享或同步产物")
    )
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .refreshable {
      await loadAllSources(force: true)
    }
    .task(
      id: "\(appState.connectionContextID.uuidString)-\(isSearchActive)-\(appState.environment?.secretPath ?? "")"
    ) {
      guard isSearchActive else { return }
      await loadAllSources(force: false)
    }
    .onChange(of: coordinator.searchFocusRequestID) { _, _ in
      guard isSearchActive else { return }
      focusSearchBar()
    }
    .onChange(of: isSearchActive) { _, active in
      if !active {
        deactivateSearchPresentation()
      }
    }
    .onDisappear {
      deactivateSearchPresentation()
      previewTask?.cancel()
      syncTask?.cancel()
    }
    .sheet(
      item: $activeSheet,
      onDismiss: {
        if let route = pendingShareEditRoute {
          pendingShareEditRoute = nil
          activeSheet = .shareEditor(route)
        }
      }
    ) { sheet in
      switch sheet {
      case .subscriptionExport(let item):
        SubscriptionExportSheet(item: item, store: subscriptionsStore)
      case .subscriptionEditor(let route):
        NavigationStack {
          SubscriptionEditorView(
            route: route,
            store: subscriptionsStore,
            presentedInSheet: true,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifySubscriptionsChanged(source: .subscriptions) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .fileEditor(let route):
        NavigationStack {
          FileEditorView(
            route: route,
            store: filesStore,
            presentedInSheet: true,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifyFilesChanged(source: .files) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .shareExport(let share):
        ShareExportSheet(share: share, store: sharesStore) {
          guard let token = share.token else { return }
          pendingShareEditRoute = .edit(type: share.type, name: share.name, token: token)
          activeSheet = nil
        }
      case .shareEditor(let route):
        NavigationStack {
          ShareEditorView(
            route: route,
            store: sharesStore,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifySharesChanged(source: .shares) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .shareQR(let title, let url):
        ShareQRCodeSheet(title: title, url: url)
      case .artifactEditor(let route):
        NavigationStack {
          ArtifactEditorView(
            route: route,
            store: artifactsStore,
            isNodeBackend: appState.environment?.backend == "Node",
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifyArtifactsChanged(source: .artifacts) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      }
    }
    .sheet(item: $confirmSheet) { target in
      switch target {
      case .deleteSubscription(let kind, let name, let displayTitle, let meta, let icon):
        SubStoreConfirmSheet.resourceDelete(
          title: kind == .collection ? L10n.tr("删除组合订阅") : L10n.tr("删除单条订阅"),
          subject: SubStoreConfirmSheet.Subject(icon: icon, name: displayTitle, meta: meta),
          reason: L10n.tr("移到归档后可随时从归档回收站恢复；永久删除无法撤销。"),
          legacyReason: L10n.tr("永久删除后无法撤销，请确认继续操作。"),
          supportsArchive: supportsArchive,
          onArchive: {
            deleteSubscription(kind: kind, name: name, displayTitle: displayTitle, mode: .archive)
          },
          onDelete: {
            deleteSubscription(kind: kind, name: name, displayTitle: displayTitle, mode: .permanent)
          }
        )
      case .deleteFile(let file):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除文件"),
          subject: SubStoreConfirmSheet.Subject(
            icon: file.normalizedType.systemImage,
            name: file.displayTitle,
            meta: file.normalizedType.title
          ),
          reason: L10n.tr("移到归档后可随时从归档回收站恢复；永久删除无法撤销。"),
          legacyReason: L10n.tr("永久删除后无法撤销，请确认继续操作。"),
          supportsArchive: supportsArchive,
          onArchive: {
            deleteFile(file, mode: .archive)
          },
          onDelete: {
            deleteFile(file, mode: .permanent)
          }
        )
      case .deleteShare(let share):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除分享"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "square.and.arrow.up",
            name: share.displayTitle,
            meta: share.type.title
          ),
          reason: L10n.tr("移到归档后可随时恢复；永久删除后对应分享链接将立即失效。"),
          legacyReason: L10n.tr("永久删除后对应分享链接将立即失效且无法恢复。"),
          supportsArchive: supportsArchive,
          onArchive: {
            deleteShare(share, mode: .archive)
          },
          onDelete: {
            deleteShare(share, mode: .permanent)
          }
        )
      case .deleteArtifact(let artifact):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除同步产物"),
          subject: SubStoreConfirmSheet.Subject(
            icon: artifact.type?.systemImage ?? "arrow.triangle.2.circlepath",
            name: artifact.displayTitle,
            meta: artifact.platform?.title
          ),
          reason: L10n.tr("移到归档后可随时恢复；本地条目删除后，远程 Gist 清理状态会单独反馈。"),
          legacyReason: L10n.tr("永久删除后无法撤销；若此前上传过，将尝试清理对应远程 Gist 文件。"),
          supportsArchive: supportsArchive,
          onArchive: {
            deleteArtifact(artifact, mode: .archive)
          },
          onDelete: {
            deleteArtifact(artifact, mode: .permanent)
          }
        )
      }
    }
    .fullScreenCover(item: $subscriptionPreview) { presentation in
      SubscriptionPreviewView(result: presentation.result, store: subscriptionsStore) {
        try await subscriptionsStore.preview(kind: presentation.kind, name: presentation.name)
      }
    }
    .fullScreenCover(item: $filePreview) { presentation in
      FilePreviewView(
        fileName: presentation.name,
        result: presentation.result,
        language: presentation.language,
        onRefresh: {
          let draft = try await filesStore.draft(for: .edit(presentation.name))
          return try await filesStore.preview(draft)
        },
        onLanguageChange: { newLanguage in
          await filesStore.persistPreviewLanguage(name: presentation.name, language: newLanguage)
        }
      )
    }
    .fullScreenCover(item: $createShareTarget) { target in
      CreateShareFromResourceView(type: target.type, name: target.name)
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
  }

  private var headerBlock: some View {
    VStack(alignment: .leading, spacing: 10) {
      Group {
        if !trimmedQuery.isEmpty {
          Text(verbatim: L10n.tr("找到 %lld 条结果", Int64(totalVisibleMatchCount)))
            .monospacedDigit()
        } else if isLoadingSources {
          Text(L10n.tr("正在同步各模块数据…"))
        } else {
          Text(
            verbatim:
              L10n.tr(
                "%lld 条订阅 · %lld 个文件 · %lld 项分发",
                Int64(totalIndexedSubscriptions),
                Int64(filesStore.files.count),
                Int64(totalIndexedDistribution)
              )
          )
          .monospacedDigit()
        }
      }
      .font(SubStoreTypography.facts)
      .foregroundStyle(SubStorePalette.ink3)
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.top, 2)
      .accessibilityIdentifier("全局搜索页面标题")

      scopeChipsRow
    }
    .padding(.bottom, 2)
  }

  private var scopeChipsRow: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(GlobalSearchScope.allCases) { item in
          SubStoreFilterChip(
            Text(verbatim: scopeChipTitle(for: item)),
            selected: scope == item
          ) {
            scope = item
          }
          .accessibilityIdentifier("全局搜索范围-\(item.title)")
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func scopeChipTitle(for item: GlobalSearchScope) -> String {
    guard !trimmedQuery.isEmpty else { return item.title }
    let count: Int =
      switch item {
      case .all:
        totalSubscriptionMatches + matchedFiles.count + totalDistributionMatches
      case .subscriptions:
        totalSubscriptionMatches
      case .files:
        matchedFiles.count
      case .distribution:
        totalDistributionMatches
      }
    return count > 0 ? "\(item.title) \(count)" : item.title
  }

  @ViewBuilder
  private var idleContent: some View {
    if !suggestedTags.isEmpty {
      Section {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(suggestedTags, id: \.self) { tag in
              SubStoreFilterChip(
                Text(verbatim: tag),
                systemImage: "tag",
                selected: false
              ) {
                query = tag
              }
            }
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .plainRow()
      } header: {
        SubStoreSectionTitle(
          L10n.tr("按标签快速搜索"),
          count: suggestedTags.count,
          topPadding: SubStoreMetrics.Spacing.sectionTopFirst
        )
      }
    }

    EmptyStateCard(
      systemImage: "magnifyingglass",
      title: L10n.tr("搜索全应用资源"),
      message: L10n.tr("支持直接检索单条订阅、组合订阅、文件、分享与同步产物的名称、备注、标签、链接、来源或 Token；再次点击底栏搜索按钮可快速聚焦输入框。"),
      tone: .blue
    )
    .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.top, suggestedTags.isEmpty ? 16 : 12)
    .plainRow()
  }

  @ViewBuilder
  private var resultSections: some View {
    let showsRing = preferences.quotaDisplayMode == .ringAndText
    let showsText = preferences.quotaDisplayMode != .hidden
    let usesProgressBackground = preferences.quotaDisplayMode == .progressBackground

    if !visibleSubscriptions.isEmpty {
      Section {
        ForEach(visibleSubscriptions) { subscription in
          subscriptionResultRow(
            subscription,
            showsRing: showsRing,
            showsText: showsText,
            usesProgressBackground: usesProgressBackground
          )
          .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          L10n.tr("单条订阅"),
          count: visibleSubscriptions.count,
          topPadding: SubStoreMetrics.Spacing.sectionTopFirst
        )
      }
    }

    if !visibleCollections.isEmpty {
      Section {
        ForEach(visibleCollections) { collection in
          collectionResultRow(
            collection,
            showsRing: showsRing,
            showsText: showsText,
            usesProgressBackground: usesProgressBackground
          )
          .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          L10n.tr("组合订阅"),
          count: visibleCollections.count,
          topPadding: visibleSubscriptions.isEmpty
            ? SubStoreMetrics.Spacing.sectionTopFirst
            : SubStoreMetrics.Spacing.sectionTopSubsequent
        )
      }
    }

    if !visibleFiles.isEmpty {
      Section {
        ForEach(visibleFiles) { file in
          fileResultRow(file)
            .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          L10n.tr("文件"),
          count: visibleFiles.count,
          topPadding: (visibleSubscriptions.isEmpty && visibleCollections.isEmpty)
            ? SubStoreMetrics.Spacing.sectionTopFirst
            : SubStoreMetrics.Spacing.sectionTopSubsequent
        )
      }
    }

    if !visibleShares.isEmpty {
      Section {
        ForEach(visibleShares) { share in
          shareResultRow(share)
            .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          L10n.tr("分享"),
          count: visibleShares.count,
          topPadding: (visibleSubscriptions.isEmpty && visibleCollections.isEmpty
            && visibleFiles.isEmpty)
            ? SubStoreMetrics.Spacing.sectionTopFirst
            : SubStoreMetrics.Spacing.sectionTopSubsequent
        )
      }
    }

    if !visibleArtifacts.isEmpty {
      Section {
        ForEach(visibleArtifacts) { artifact in
          artifactResultRow(artifact)
            .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          L10n.tr("同步产物"),
          count: visibleArtifacts.count,
          topPadding: (visibleSubscriptions.isEmpty && visibleCollections.isEmpty
            && visibleFiles.isEmpty && visibleShares.isEmpty)
            ? SubStoreMetrics.Spacing.sectionTopFirst
            : SubStoreMetrics.Spacing.sectionTopSubsequent
        )
      }
    }
  }

  // MARK: - 各模块搜索结果行（与主列表完全一致的左右滑菜单）

  private func subscriptionResultRow(
    _ subscription: Subscription,
    showsRing: Bool,
    showsText: Bool,
    usesProgressBackground: Bool
  ) -> some View {
    let previewKey = SubscriptionsStore.previewKey(kind: .subscription, name: subscription.name)
    let isPreviewing = subscriptionsStore.previewingKey == previewKey
    let trimmedDisplay = subscription.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let displayTitle = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? subscription.name

    return Button {
      openSubscriptionExport(subscription)
    } label: {
      SubscriptionRowView(
        subscription: subscription,
        flowStates: subscriptionsStore.flowStates,
        isPreviewing: isPreviewing,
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
    .resourceListCardContextMenu {
      Button(L10n.tr("导出 / 复制链接"), systemImage: "square.and.arrow.up") {
        openSubscriptionExport(subscription)
      }
      Button(L10n.tr("预览节点"), systemImage: "eye") {
        previewSubscription(kind: .subscription, name: subscription.name)
      }
      Button(L10n.tr("编辑订阅"), systemImage: "pencil") {
        activeSheet = .subscriptionEditor(.editSubscription(subscription.name))
      }
      Button(L10n.tr("一键克隆"), systemImage: "plus.square.on.square") {
        cloneSubscription(subscription)
      }
      Button(L10n.tr("前往订阅页"), systemImage: "arrow.right.circle") {
        subscriptionsStore.searchText = subscription.name
        coordinator.select(.subscriptions)
      }
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copySubscriptionLink(kind: .subscription, name: subscription.name)
      }
      .tint(SubStorePalette.swipeControl)

      if supportsShare {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          createShareTarget = SearchShareTarget(type: .subscription, name: subscription.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览节点"), systemImage: "eye") {
        previewSubscription(kind: .subscription, name: subscription.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .deleteSubscription(
          kind: .subscription,
          name: subscription.name,
          displayTitle: displayTitle,
          meta: subscription.source.title,
          icon: subscription.source == .remote ? "link" : "doc.plaintext"
        )
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        cloneSubscription(subscription)
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .subscriptionEditor(.editSubscription(subscription.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
  }

  private func collectionResultRow(
    _ collection: Collection,
    showsRing: Bool,
    showsText: Bool,
    usesProgressBackground: Bool
  ) -> some View {
    let previewKey = SubscriptionsStore.previewKey(kind: .collection, name: collection.name)
    let isPreviewing = subscriptionsStore.previewingKey == previewKey
    let trimmedDisplay = collection.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let displayTitle = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? collection.name

    return Button {
      openCollectionExport(collection)
    } label: {
      SubscriptionRowView(
        collection: collection,
        flowStates: subscriptionsStore.flowStates,
        isPreviewing: isPreviewing,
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
    .resourceListCardContextMenu {
      Button(L10n.tr("导出 / 复制链接"), systemImage: "square.and.arrow.up") {
        openCollectionExport(collection)
      }
      Button(L10n.tr("预览节点"), systemImage: "eye") {
        previewSubscription(kind: .collection, name: collection.name)
      }
      Button(L10n.tr("编辑组合订阅"), systemImage: "pencil") {
        activeSheet = .subscriptionEditor(.editCollection(collection.name))
      }
      Button(L10n.tr("一键克隆"), systemImage: "plus.square.on.square") {
        cloneCollection(collection)
      }
      Button(L10n.tr("前往订阅页"), systemImage: "arrow.right.circle") {
        subscriptionsStore.searchText = collection.name
        coordinator.select(.subscriptions)
      }
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copySubscriptionLink(kind: .collection, name: collection.name)
      }
      .tint(SubStorePalette.swipeControl)

      if supportsShare {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          createShareTarget = SearchShareTarget(type: .collection, name: collection.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览节点"), systemImage: "eye") {
        previewSubscription(kind: .collection, name: collection.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .deleteSubscription(
          kind: .collection,
          name: collection.name,
          displayTitle: displayTitle,
          meta: L10n.tr("组合订阅 · %lld 条", Int64(collection.subscriptions.count)),
          icon: "square.stack.3d.up"
        )
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        cloneCollection(collection)
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .subscriptionEditor(.editCollection(collection.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
  }

  private func fileResultRow(_ file: FileDefinition) -> some View {
    Button {
      previewFile(file.name)
    } label: {
      FileRowView(
        file: file,
        isPreviewing: filesStore.previewingFileName == file.name,
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .resourceListCardContextMenu {
      Button(L10n.tr("即时预览"), systemImage: "eye") {
        previewFile(file.name)
      }
      Button(L10n.tr("复制直链"), systemImage: "doc.on.doc") {
        copyFileLink(file)
      }
      Button(L10n.tr("编辑文件"), systemImage: "pencil") {
        activeSheet = .fileEditor(.edit(file.name))
      }
      Button(L10n.tr("一键克隆"), systemImage: "plus.square.on.square") {
        cloneFile(file)
      }
      Button(L10n.tr("前往文件页"), systemImage: "arrow.right.circle") {
        filesStore.searchText = file.name
        coordinator.select(.files)
      }
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copyFileLink(file)
      }
      .tint(SubStorePalette.swipeControl)

      if supportsShare {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          createShareTarget = SearchShareTarget(type: .file, name: file.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览"), systemImage: "eye") {
        previewFile(file.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .deleteFile(file)
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        cloneFile(file)
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .fileEditor(.edit(file.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
  }

  private func shareResultRow(_ share: ShareRecord) -> some View {
    Button {
      activeSheet = .shareExport(share)
    } label: {
      ShareRowView(
        share: share,
        isSelectionMode: false,
        isSelected: false,
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .resourceListCardContextMenu {
      Button(L10n.tr("导出 / 查看链接"), systemImage: "square.and.arrow.up") {
        activeSheet = .shareExport(share)
      }
      if let url = sharesStore.publicURL(for: share) {
        Button(L10n.tr("显示二维码"), systemImage: "qrcode") {
          activeSheet = .shareQR(title: share.displayTitle, url: url)
        }
        Button(L10n.tr("复制分享链接"), systemImage: "doc.on.doc") {
          copyURL(url, title: L10n.tr("已复制「%@」分享链接", share.displayTitle), channel: "search.share.copy")
        }
        Button(L10n.tr("在浏览器打开"), systemImage: "safari") {
          openURL(url)
        }
      }
      if let token = share.token {
        Button(L10n.tr("编辑分享"), systemImage: "pencil") {
          activeSheet = .shareEditor(.edit(type: share.type, name: share.name, token: token))
        }
      }
      Button(L10n.tr("前往分享页"), systemImage: "arrow.right.circle") {
        sharesStore.searchText = share.name
        coordinator.select(.shares)
      }
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      if let url = sharesStore.publicURL(for: share) {
        Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
          copyURL(url, title: L10n.tr("已复制「%@」分享链接", share.displayTitle), channel: "search.share.copy")
        }
        .tint(SubStorePalette.swipeControl)

        Button(L10n.tr("二维码"), systemImage: "qrcode") {
          activeSheet = .shareQR(title: share.displayTitle, url: url)
        }
        .tint(SubStorePalette.swipeViolet)
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .deleteShare(share)
      }
      .tint(SubStorePalette.swipeDanger)

      if let token = share.token {
        Button(L10n.tr("编辑"), systemImage: "pencil") {
          activeSheet = .shareEditor(.edit(type: share.type, name: share.name, token: token))
        }
        .tint(SubStorePalette.swipeControl)
      }
    }
  }

  private func artifactResultRow(_ artifact: Artifact) -> some View {
    let remoteURL: URL? =
      artifact.url
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .flatMap { $0.isEmpty ? nil : URL(string: $0) }

    return ArtifactRowView(
      artifact: artifact,
      showsCustomIcon: preferences.showResourceIcons,
      defaultIconColor: preferences.defaultResourceIconColor,
      defaultIconFit: preferences.defaultResourceIconFit,
      onOpen: {
        activeSheet = .artifactEditor(.edit(artifact.name))
      },
      onToggleSync: { enabled in
        Task {
          await artifactsStore.toggleSync(for: artifact, enabled: enabled)
          syncBus.notifyArtifactsChanged(source: .artifacts)
        }
      }
    )
    .resourceListCardContextMenu {
      Button(L10n.tr("立即同步"), systemImage: "icloud.and.arrow.up") {
        syncArtifact(artifact.name)
      }
      .disabled(artifactsStore.isSyncing)

      if let remoteURL {
        Button(L10n.tr("复制远程直链"), systemImage: "doc.on.doc") {
          copyURL(
            remoteURL,
            title: L10n.tr("已复制「%@」远程直链", artifact.displayTitle),
            channel: "search.artifact.copy"
          )
        }
        Button(L10n.tr("在浏览器打开远端"), systemImage: "safari") {
          openURL(remoteURL)
        }
      }
      Button(L10n.tr("编辑同步产物"), systemImage: "pencil") {
        activeSheet = .artifactEditor(.edit(artifact.name))
      }
      Button(L10n.tr("前往同步页"), systemImage: "arrow.right.circle") {
        artifactsStore.searchText = artifact.name
        coordinator.select(.sync)
      }
    }
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("立即同步"), systemImage: "icloud.and.arrow.up") {
        syncArtifact(artifact.name)
      }
      .tint(SubStorePalette.swipeControl)
      .disabled(artifactsStore.isSyncing)

      if let remoteURL {
        Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
          copyURL(
            remoteURL,
            title: L10n.tr("已复制「%@」远程直链", artifact.displayTitle),
            channel: "search.artifact.copy"
          )
        }
        .tint(SubStorePalette.swipeViolet)
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .deleteArtifact(artifact)
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .artifactEditor(.edit(artifact.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
  }

  // MARK: - 搜索框聚焦与动作处理

  private func focusSearchBar() {
    focusTask?.cancel()
    isSearchPresented = true
    focusTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(60))
      guard !Task.isCancelled, isSearchActive else { return }
      Self.focusActiveSearchField()
    }
  }

  private func deactivateSearchPresentation() {
    focusTask?.cancel()
    focusTask = nil
    if isSearchPresented {
      isSearchPresented = false
    }
    Self.resignActiveSearchField()
  }

  @MainActor
  private static func focusActiveSearchField() {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows where window.isKeyWindow || !window.isHidden {
        if let searchBar = findSearchBar(in: window) {
          searchBar.searchTextField.becomeFirstResponder()
          return
        }
      }
    }
  }

  @MainActor
  private static func resignActiveSearchField() {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows where window.isKeyWindow || !window.isHidden {
        if let searchBar = findSearchBar(in: window), searchBar.searchTextField.isFirstResponder {
          searchBar.searchTextField.resignFirstResponder()
          return
        }
      }
    }
  }

  @MainActor
  private static func findSearchBar(in view: UIView) -> UISearchBar? {
    if let searchBar = view as? UISearchBar, !searchBar.isHidden, searchBar.alpha > 0.01 {
      return searchBar
    }
    for subview in view.subviews {
      if let found = findSearchBar(in: subview) {
        return found
      }
    }
    return nil
  }

  private func openSubscriptionExport(_ subscription: Subscription) {
    let trimmedDisplay = subscription.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? subscription.name
    activeSheet = .subscriptionExport(
      SubscriptionExportTargetItem(
        kind: .subscription,
        name: subscription.name,
        displayTitle: title,
        subtitle: subscription.source.title,
        iconURL: preferences.showResourceIcons ? subscription.icon : nil,
        isIconColor: subscription.isIconColor ?? preferences.defaultResourceIconColor,
        iconFit: subscription.iconFit ?? preferences.defaultResourceIconFit,
        fallbackSystemImage: subscription.source == .remote ? "link" : "doc.plaintext"
      )
    )
  }

  private func openCollectionExport(_ collection: Collection) {
    let trimmedDisplay = collection.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? collection.name
    activeSheet = .subscriptionExport(
      SubscriptionExportTargetItem(
        kind: .collection,
        name: collection.name,
        displayTitle: title,
        subtitle: L10n.tr("组合订阅 · %lld 条", Int64(collection.subscriptions.count)),
        iconURL: preferences.showResourceIcons ? collection.icon : nil,
        isIconColor: collection.isIconColor ?? preferences.defaultResourceIconColor,
        iconFit: collection.iconFit ?? preferences.defaultResourceIconFit,
        fallbackSystemImage: "square.stack.3d.up"
      )
    )
  }

  private func copySubscriptionLink(kind: SubscriptionResourceKind, name: String) {
    guard
      let url = subscriptionsStore.downloadURL(
        kind: kind,
        name: name,
        target: .universal,
        options: preferences.subscriptionDownloadOptions
      )
    else {
      notifications.show(title: L10n.tr("无法生成订阅链接"), kind: .error, channel: "search.sub.copy")
      return
    }
    copyURL(url, title: L10n.tr("已复制「%@」通用订阅链接", name), channel: "search.sub.copy")
  }

  private func copyFileLink(_ file: FileDefinition) {
    guard let url = filesStore.downloadURL(name: file.name) else {
      notifications.show(title: L10n.tr("无法生成下载直链"), kind: .error, channel: "search.file.copy")
      return
    }
    copyURL(url, title: L10n.tr("已复制「%@」直链", file.displayTitle), channel: "search.file.copy")
  }

  private func copyURL(_ url: URL, title: String, channel: String) {
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    notifications.show(title: title, kind: .success, channel: channel)
  }

  private func previewSubscription(kind: SubscriptionResourceKind, name: String) {
    previewTask?.cancel()
    previewError = nil
    previewTask = Task {
      do {
        let result = try await subscriptionsStore.preview(kind: kind, name: name)
        try Task.checkCancellation()
        subscriptionPreview = SearchSubscriptionPreview(kind: kind, name: name, result: result)
      } catch NetworkError.canceled {
        return
      } catch is CancellationError {
        return
      } catch {
        previewError = error.localizedDescription
      }
      previewTask = nil
    }
  }

  private func previewFile(_ name: String) {
    previewTask?.cancel()
    previewError = nil
    previewTask = Task {
      do {
        let (draft, result) = try await filesStore.beginPreview(name: name)
        try Task.checkCancellation()
        filePreview = SearchFilePreview(
          name: name,
          result: result,
          language: draft.kind == .mihomo ? .yaml : draft.editorLanguage
        )
      } catch NetworkError.canceled {
        return
      } catch is CancellationError {
        return
      } catch {
        previewError = error.localizedDescription
      }
      previewTask = nil
    }
  }

  private func cloneSubscription(_ subscription: Subscription) {
    Task {
      if await subscriptionsStore.cloneSubscription(subscription) != nil {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    }
  }

  private func cloneCollection(_ collection: Collection) {
    Task {
      if await subscriptionsStore.cloneCollection(collection) != nil {
        syncBus.notifySubscriptionsChanged(source: .subscriptions)
      }
    }
  }

  private func cloneFile(_ file: FileDefinition) {
    Task {
      if await filesStore.cloneFile(file) != nil {
        syncBus.notifyFilesChanged(source: .files)
      }
    }
  }

  private func syncArtifact(_ name: String) {
    syncTask?.cancel()
    syncTask = Task {
      await artifactsStore.syncOne(name: name)
      syncBus.notifyArtifactsChanged(source: .artifacts)
      syncTask = nil
    }
  }

  private func deleteSubscription(
    kind: SubscriptionResourceKind,
    name: String,
    displayTitle: String,
    mode: DeleteMode
  ) {
    Task {
      let token = await subscriptionsStore.delete(kind: kind, name: name, mode: mode)
      syncBus.notifySubscriptionsChanged(source: .subscriptions)
      if mode == .archive, let token {
        notifications.show(
          title: L10n.tr("已归档「%@」", displayTitle),
          kind: .success,
          duration: 4.5,
          channel: "search.sub.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await subscriptionsStore.restoreArchived(token) {
              syncBus.notifySubscriptionsChanged(source: .subscriptions)
            }
          }
        }
      }
    }
  }

  private func deleteFile(_ file: FileDefinition, mode: DeleteMode) {
    Task {
      let token = await filesStore.delete(name: file.name, mode: mode)
      syncBus.notifyFilesChanged(source: .files)
      if mode == .archive, let token {
        notifications.show(
          title: L10n.tr("已归档「%@」", file.displayTitle),
          kind: .success,
          duration: 4.5,
          channel: "search.file.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await filesStore.restoreArchived(token) {
              syncBus.notifyFilesChanged(source: .files)
            }
          }
        }
      }
    }
  }

  private func deleteShare(_ share: ShareRecord, mode: DeleteMode) {
    Task {
      let token = await sharesStore.delete(share, mode: mode)
      syncBus.notifySharesChanged(source: .shares)
      if mode == .archive, let token {
        notifications.show(
          title: L10n.tr("已归档「%@」", share.displayTitle),
          kind: .success,
          duration: 4.5,
          channel: "search.share.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await sharesStore.restoreArchived(token) {
              syncBus.notifySharesChanged(source: .shares)
            }
          }
        }
      }
    }
  }

  private func deleteArtifact(_ artifact: Artifact, mode: DeleteMode) {
    Task {
      let token = await artifactsStore.delete(name: artifact.name, mode: mode)
      syncBus.notifyArtifactsChanged(source: .artifacts)
      if mode == .archive, let token {
        notifications.show(
          title: L10n.tr("已归档「%@」", artifact.displayTitle),
          kind: .success,
          duration: 4.5,
          channel: "search.artifact.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await artifactsStore.restoreArchived(token) {
              syncBus.notifyArtifactsChanged(source: .artifacts)
            }
          }
        }
      }
    }
  }

  private func loadAllSources(force: Bool) async {
    let contextID = appState.connectionContextID.uuidString
    let client = appState.apiClient
    let baseURL = appState.currentProfile?.baseURL
    let shareBaseURL = appState.currentProfile?.shareBaseURL

    subscriptionsStore.bindContext(contextID, client: client, baseURL: baseURL)
    filesStore.bindContext(contextID, client: client, baseURL: baseURL)
    artifactsStore.bindContext(contextID, client: client, baseURL: baseURL)
    if supportsShare {
      sharesStore.bindContext(
        contextID,
        client: client,
        baseURL: baseURL,
        shareBaseURL: shareBaseURL,
        secretPath: appState.environment?.secretPath
      )
    }

    isLoadingSources = true
    defer { isLoadingSources = false }

    if force {
      await subscriptionsStore.load(force: true)
      await filesStore.load(force: true)
      await artifactsStore.load(force: true)
      if supportsShare {
        await sharesStore.load(force: true)
      }
    } else {
      await subscriptionsStore.loadIfNeeded()
      await filesStore.loadIfNeeded()
      await artifactsStore.loadIfNeeded()
      if supportsShare {
        await sharesStore.loadIfNeeded()
      }
    }
  }
}

private enum SearchActiveSheet: Identifiable {
  case subscriptionExport(SubscriptionExportTargetItem)
  case subscriptionEditor(SubscriptionsRoute)
  case fileEditor(FilesRoute)
  case shareExport(ShareRecord)
  case shareEditor(SharesRoute)
  case shareQR(title: String, url: URL)
  case artifactEditor(ArtifactsRoute)

  var id: String {
    switch self {
    case .subscriptionExport(let item): "sub-export-\(item.id)"
    case .subscriptionEditor(let route): "sub-editor-\(route.id)"
    case .fileEditor(let route): "file-editor-\(route)"
    case .shareExport(let share): "share-export-\(share.id)"
    case .shareEditor(let route): "share-editor-\(route)"
    case .shareQR(let title, let url): "share-qr-\(title)-\(url.absoluteString)"
    case .artifactEditor(let route): "artifact-editor-\(route)"
    }
  }
}

private enum SearchConfirmSheet: Identifiable {
  case deleteSubscription(
    kind: SubscriptionResourceKind,
    name: String,
    displayTitle: String,
    meta: String,
    icon: String
  )
  case deleteFile(FileDefinition)
  case deleteShare(ShareRecord)
  case deleteArtifact(Artifact)

  var id: String {
    switch self {
    case .deleteSubscription(let kind, let name, _, _, _): "del-sub-\(kind.rawValue)-\(name)"
    case .deleteFile(let file): "del-file-\(file.name)"
    case .deleteShare(let share): "del-share-\(share.id)"
    case .deleteArtifact(let artifact): "del-art-\(artifact.name)"
    }
  }
}

private struct SearchSubscriptionPreview: Identifiable {
  let id = UUID()
  let kind: SubscriptionResourceKind
  let name: String
  let result: SubscriptionPreviewResult
}

private struct SearchFilePreview: Identifiable {
  let id = UUID()
  let name: String
  let result: FilePreviewResult
  let language: EditorLanguage
}

private struct SearchShareTarget: Identifiable {
  let id = UUID()
  let type: ShareResourceType
  let name: String
}
