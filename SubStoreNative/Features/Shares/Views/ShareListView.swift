import SwiftUI
import UIKit

struct ShareListView: View {
  var inDistributionShell = false

  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores
  @Environment(\.openURL) private var openURL

  private var store: SharesStore { tabStores.shares }
  private var isTabActive: Bool { coordinator.isActive(logicalSection: .shares) }

  @State private var activeSheet: ActiveSheet?
  @State private var pendingEditRoute: SharesRoute?
  @State private var deletion: ShareDeletion?
  @State private var sourceRoute: ShareSourceRoute?
  @State private var editMode = EditMode.inactive
  @State private var copyFeedbackTrigger = 0

  private var supportsShare: Bool {
    appState.environment?.supportsShare ?? true
  }

  var body: some View {
    @Bindable var store = store

    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreResourceListSkeleton(
          showsSearchBar: true,
          showsChips: true,
          cardCount: 5,
          trailingKind: .chevron,
          accessibilityLabel: L10n.tr("正在加载分享")
        ) {
          headerTitleBlock
        }
        .transition(.opacity)
      case .failed(let message):
        ScrollView {
          VStack(spacing: 16) {
            headerTitleBlock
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
        shareList
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    .subStoreTabTopBar {
      topBarTrailing
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .navigationDestination(item: $sourceRoute) { route in
      ShareSourceDestination(route: route)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
    .sheet(
      item: $activeSheet,
      onDismiss: {
        if let route = pendingEditRoute {
          pendingEditRoute = nil
          activeSheet = .editor(route)
        }
      }
    ) { sheet in
      switch sheet {
      case .export(let share):
        ShareExportSheet(share: share, store: store) {
          guard let token = share.token else { return }
          pendingEditRoute = .edit(type: share.type, name: share.name, token: token)
          activeSheet = nil
        }
      case .editor(let route):
        NavigationStack {
          ShareEditorView(
            route: route,
            store: store,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifySharesChanged(source: .shares) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .qr(let presentation):
        ShareQRCodeSheet(title: presentation.title, url: presentation.url)
      case .tagManagement:
        ResourceTagManagementSheet(
          store: store,
          onDidMutate: { syncBus.notifySharesChanged(source: .shares) }
        )
      case .logs:
        BackendLogsSheet()
      }
    }
    .sheet(item: $deletion) { item in
      switch item {
      case .single(let share):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除分享"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "square.and.arrow.up",
            name: share.displayTitle,
            meta: shareDeletionMeta(share)
          ),
          reason: L10n.tr("移到归档后可随时从归档回收站恢复；永久删除无法撤销，原分享链接将立即失效。"),
          legacyReason: L10n.tr("永久删除后无法撤销，原分享链接将立即失效。"),
          supportsArchive: appState.environment?.supportsArchive ?? true,
          onArchive: {
            archiveWithUndo(share)
          },
          onDelete: {
            deletePermanently(share)
          }
        )
      case .batch(let count):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久删除分享"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "square.and.arrow.up.on.square",
            name: L10n.tr("已选 %lld 条分享", Int64(count)),
            meta: L10n.tr("公开分享链接")
          ),
          reason: L10n.tr("将永久删除所选的 %lld 条分享，原分享链接将立即失效且无法恢复。", Int64(count)),
          confirmTitle: L10n.tr("永久删除")
        ) {
          Task {
            let deletedCount = await store.deleteSelected(mode: .permanent)
            if deletedCount > 0 {
              syncBus.notifySharesChanged(source: .shares)
            }
          }
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      selectionTray
    }
    .onChange(of: store.writeState) { _, state in
      if case .succeeded(let message) = state, message == L10n.tr("已移到归档") {
        return
      }
      notifications.update(state, channel: "shares.write")
      if case .succeeded = state {
        syncBus.notifySharesChanged(source: .shares)
      }
    }
    .task(
      id: "\(appState.connectionContextID.uuidString)-\(isTabActive)-\(appState.environment?.secretPath ?? "")"
    ) {
      guard isTabActive else { return }
      store.bindContext(
        appState.connectionContextID.uuidString,
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL,
        shareBaseURL: appState.currentProfile?.shareBaseURL,
        secretPath: appState.environment?.secretPath
      )
      await store.loadIfNeeded()
    }
    .onChange(of: store.isFiltering) { _, filtering in
      if filtering && editMode.isEditing {
        editMode = .inactive
      }
    }
    .refreshable {
      await store.load(force: true)
    }
    .onChange(of: coordinator.target) { _, target in
      handleNavigationTarget(target)
    }
    .onAppear {
      handleNavigationTarget(coordinator.target)
    }
    .onChange(of: coordinator.command) { _, command in
      handleCommand(command)
    }
    .environment(\.editMode, $editMode)
  }

  // MARK: - 顶栏右侧动作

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
      .accessibilityIdentifier("完成分享多选")
    } else if editMode.isEditing {
      Button(L10n.tr("完成")) {
        withAnimation(.snappy) {
          editMode = .inactive
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .accessibilityIdentifier("完成分享排序")
    } else {
      Menu {
        if !store.shares.isEmpty {
          Button(L10n.tr("进入多选清理"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              editMode = .inactive
              store.isSelectionMode = true
            }
          }
        }
        if !store.isFiltering && !store.shares.isEmpty {
          Button(L10n.tr("调整排序"), systemImage: "arrow.up.arrow.down") {
            withAnimation(.snappy) {
              editMode = .active
            }
          }
        }
        Button(L10n.tr("管理标签"), systemImage: "tag") {
          activeSheet = .tagManagement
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
      .accessibilityLabel(L10n.tr("分享更多操作"))
      .accessibilityIdentifier("分享更多操作")

      GlassCircleButton(
        systemImage: "plus",
        accessibilityLabel: L10n.tr("新建分享")
      ) {
        activeSheet = .editor(.create)
      }
      .accessibilityIdentifier("新建分享")
    }
  }

  // MARK: - 头部大标题与分段

  private var headerTitleBlock: some View {
    @Bindable var coordinator = coordinator
    return VStack(alignment: .leading, spacing: 12) {
      TabHello(inDistributionShell ? L10n.tr("分发") : L10n.tr("分享")) {
        let expired = store.shares.filter(\.isExpired).count
        if expired > 0 {
          Text(verbatim: L10n.tr("%lld 条分享 · %lld 条已过期", Int64(store.shares.count), Int64(expired)))
            .monospacedDigit()
        } else {
          Text(verbatim: L10n.tr("%lld 条公开分享链接", Int64(store.shares.count)))
            .monospacedDigit()
        }
      }
      .accessibilityIdentifier(inDistributionShell ? "分发页面标题" : "分享页面标题")

      if inDistributionShell && supportsShare {
        SubStoreSegmented(
          selection: $coordinator.distributionSubTab,
          options: DistributionSubTab.allCases
        ) { tab in
          Text(tab.title)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .accessibilityIdentifier("分发分段切换")
      }
    }
  }

  // MARK: - Flat App 主列表

  private var shareList: some View {
    @Bindable var store = store
    return ScrollViewReader { scrollProxy in
      List {
        VStack(alignment: .leading, spacing: 12) {
          headerTitleBlock

          SubStoreSearchField(L10n.tr("搜索分享名称、备注或 Token"), text: $store.searchText)
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
            .accessibilityIdentifier("搜索分享")

          if !store.shares.isEmpty || !store.tags.isEmpty {
            filterChipsRow
          }
        }
        .padding(.bottom, 2)
        .plainRow()

        if store.shares.isEmpty {
          EmptyStateCard(
            systemImage: "square.and.arrow.up",
            title: L10n.tr("还没有分享"),
            message: L10n.tr("为订阅或文件生成带过期时间或次数限制的独立分享链接。"),
            tone: .blue,
            actionTitle: L10n.tr("新建分享"),
            actionSystemImage: "plus"
          ) {
            activeSheet = .editor(.create)
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 16)
          .plainRow()
        } else if store.filteredShares.isEmpty {
          EmptyStateCard(
            systemImage: "magnifyingglass",
            title: L10n.tr("没有匹配的分享"),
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
          let visibleKnownTypes = ShareResourceType.knownCases.filter { type in
            store.filteredShares.contains { $0.type == type }
          }
          ForEach(Array(visibleKnownTypes.enumerated()), id: \.element) { index, type in
            let shares = store.filteredShares.filter { $0.type == type }
            Section {
              ForEach(shares) { share in
                shareCell(share)
                  .plainRow()
                  .id(share.id)
              }
              .onMove { offsets, destination in
                Task { await store.move(type: type, from: offsets, to: destination) }
              }
            } header: {
              SubStoreSectionTitle(
                verbatim: type.title,
                count: shares.count,
                topPadding: index == 0
                  ? SubStoreMetrics.Spacing.sectionTopFirst
                  : SubStoreMetrics.Spacing.sectionTopSubsequent
              )
            }
          }

          let unknown = store.filteredShares.filter {
            if case .unknown = $0.type { return true }
            return false
          }
          if !unknown.isEmpty {
            Section {
              ForEach(unknown) { share in
                shareCell(share)
                  .plainRow()
                  .id(share.id)
              }
            } header: {
              SubStoreSectionTitle(
                L10n.tr("未知类型"),
                count: unknown.count,
                topPadding: visibleKnownTypes.isEmpty
                  ? SubStoreMetrics.Spacing.sectionTopFirst
                  : SubStoreMetrics.Spacing.sectionTopSubsequent
              )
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
    guard !store.shares.isEmpty, !store.filteredShares.isEmpty else { return [] }
    var ordered: [ShareRecord] = []
    ordered.reserveCapacity(store.filteredShares.count)
    for type in ShareResourceType.knownCases {
      ordered.append(contentsOf: store.filteredShares.filter { $0.type == type })
    }
    ordered.append(
      contentsOf: store.filteredShares.filter {
        if case .unknown = $0.type { return true }
        return false
      }
    )
    return ordered.map { share in
      let status = share.expirationStatus
      let meta = status == .valid ? share.type.title : "\(share.type.title) · \(status.title)"
      return ListQuickScrubberItem(id: share.id, title: share.displayTitle, meta: meta)
    }
  }

  private var filterChipsRow: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        SubStoreFilterChip(L10n.tr("全部"), selected: store.listFilter == .all) {
          store.listFilter = .all
        }
        ForEach(store.tags, id: \.self) { tag in
          SubStoreFilterChip(verbatim: tag, selected: store.listFilter == .tag(tag)) {
            store.listFilter = .tag(tag)
          }
        }
        if !store.tags.isEmpty && store.hasUntaggedShares {
          SubStoreFilterChip(L10n.tr("未分组"), selected: store.listFilter == .untagged) {
            store.listFilter = .untagged
          }
        }
        SubStoreFilterChip(L10n.tr("管理标签"), systemImage: "tag", selected: false) {
          activeSheet = .tagManagement
        }
        .accessibilityIdentifier("分享管理标签入口")
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func shareCell(_ share: ShareRecord) -> some View {
    Button {
      if store.isSelectionMode {
        guard !store.isRunningBatchOperation else { return }
        store.toggleSelection(share)
      } else if editMode.isEditing {
        if let token = share.token {
          activeSheet = .editor(.edit(type: share.type, name: share.name, token: token))
        }
      } else {
        activeSheet = .export(share)
      }
    } label: {
      ShareRowView(
        share: share,
        isSelectionMode: store.isSelectionMode,
        isSelected: store.selectedIDs.contains(share.id),
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("分享-\(share.name)")
    .resourceListCardContextMenu(
      draggable: store.publicURL(for: share)?.absoluteString ?? "substore://shares"
    ) {
      shareContextMenu(share)
    }
    .subStoreVaporizeRemoval(store.vaporizingIDs.contains(share.id))
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      if let url = store.publicURL(for: share) {
        Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
          copyLink(url, title: share.displayTitle)
        }
        .tint(SubStorePalette.swipeControl)

        Button(L10n.tr("二维码"), systemImage: "qrcode") {
          activeSheet = .qr(ShareQRPresentation(title: share.displayTitle, url: url))
        }
        .tint(SubStorePalette.swipeViolet)
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        deletion = .single(share)
      }
      .tint(SubStorePalette.swipeDanger)

      if let token = share.token {
        Button(L10n.tr("编辑"), systemImage: "pencil") {
          activeSheet = .editor(.edit(type: share.type, name: share.name, token: token))
        }
        .tint(SubStorePalette.swipeControl)
      }
    }
  }

  @ViewBuilder
  private func shareContextMenu(_ share: ShareRecord) -> some View {
    Button(L10n.tr("导出客户端链接"), systemImage: "square.and.arrow.up.on.square") {
      activeSheet = .export(share)
    }
    if let url = store.publicURL(for: share) {
      Button(L10n.tr("显示二维码"), systemImage: "qrcode") {
        activeSheet = .qr(ShareQRPresentation(title: share.displayTitle, url: url))
      }
      Button(L10n.tr("复制分享链接"), systemImage: "doc.on.doc") {
        copyLink(url, title: share.displayTitle)
      }
      Button(L10n.tr("在浏览器打开"), systemImage: "safari") {
        openURL(url)
      }
    }
    if let token = share.token {
      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.edit(type: share.type, name: share.name, token: token))
      }
    }
    Button(L10n.tr("跳转源资源"), systemImage: "arrow.up.forward.app") {
      sourceRoute = ShareSourceRoute(type: share.type, name: share.name)
    }
    Divider()
    if appState.environment?.supportsArchive ?? true {
      Button(L10n.tr("移到归档"), systemImage: "archivebox") {
        archiveWithUndo(share)
      }
    }
    Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
      deletion = .single(share)
    }
  }

  // MARK: - 多选底部玻璃托盘

  @ViewBuilder
  private var selectionTray: some View {
    if let progress = store.batchProgress {
      SubStoreBatchProgressTray(progress: progress)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    } else if store.isSelectionMode {
      let supportsArchive = appState.environment?.supportsArchive ?? true
      VStack(spacing: 8) {
        if store.expiredCount > 0 {
          HStack(spacing: 8) {
            Image(systemName: "clock.badge.exclamationmark")
              .font(SubStoreTypography.icon(13, .semibold))
              .foregroundStyle(SubStorePalette.attention)
            Text(verbatim: L10n.tr("发现 %lld 条已过期分享", Int64(store.expiredCount)))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink2)
            Spacer(minLength: 4)
            Button(L10n.tr("一键选中")) {
              store.selectExpired()
            }
            .buttonStyle(.secondary(.small))
            .accessibilityIdentifier("一键选中已过期分享")
          }
        }

        HStack(spacing: 8) {
          Button(store.isAllFilteredSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
            store.toggleSelectAll()
          }
          .buttonStyle(.secondary(.regular))
          .disabled(store.visibleSelectionIDs.isEmpty)
          .accessibilityIdentifier("分享多选全选")

          Spacer(minLength: 4)

          if supportsArchive {
            Button {
              Task {
                let archivedCount = await store.deleteSelected(mode: .archive)
                if archivedCount > 0 {
                  syncBus.notifySharesChanged(source: .shares)
                }
              }
            } label: {
              Label(L10n.tr("归档"), systemImage: "archivebox")
            }
            .buttonStyle(.primary(.regular))
            .disabled(store.selectedCount == 0)
            .accessibilityIdentifier("分享多选归档")
          }

          Button {
            deletion = .batch(count: store.selectedCount)
          } label: {
            Label("删除 (\(store.selectedCount))", systemImage: "trash")
          }
          .buttonStyle(.danger(.regular))
          .disabled(store.selectedCount == 0)
          .accessibilityIdentifier("分享多选删除")
        }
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

  // MARK: - 业务操作

  private func copyLink(_ url: URL, title: String) {
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制「%@」分享链接", title),
      kind: .success,
      channel: "shares.copy"
    )
  }

  private func shareDeletionMeta(_ share: ShareRecord) -> String {
    if let token = share.token, !token.isEmpty {
      let preview = token.count > 10 ? "\(token.prefix(6))…\(token.suffix(4))" : token
      return "\(share.type.title) · \(preview)"
    }
    return "\(share.type.title) · \(share.name)"
  }

  private func archiveWithUndo(_ share: ShareRecord) {
    Task {
      let token = await store.delete(share, mode: .archive)
      if let token {
        syncBus.notifySharesChanged(source: .shares)
        notifications.show(
          title: L10n.tr("已归档「%@」", share.displayTitle),
          kind: .success,
          duration: 4.5,
          channel: "shares.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await store.restoreArchived(token) {
              syncBus.notifySharesChanged(source: .shares)
            }
          }
        }
      }
    }
  }

  private func deletePermanently(_ share: ShareRecord) {
    Task {
      _ = await store.delete(share, mode: .permanent)
      syncBus.notifySharesChanged(source: .shares)
    }
  }

  private func handleNavigationTarget(_ target: DeepLinkTarget?) {
    guard case .share(let type, let name, let token) = target else { return }
    if let type, let name {
      let route: SharesRoute =
        token.map {
          .edit(type: type, name: name, token: $0)
        } ?? .createSource(type: type, name: name)
      activeSheet = .editor(route)
    }
    coordinator.consumeTarget {
      if case .share = $0 { return true }
      return false
    }
  }

  private func handleCommand(_ command: NavigationCommand?) {
    guard coordinator.isActive(logicalSection: .shares), let command else { return }
    switch command.kind {
    case .create:
      activeSheet = .editor(.create)
    case .refresh:
      Task { await store.load(force: true) }
    }
    coordinator.consumeCommand(command.id)
  }
}

private enum ActiveSheet: Identifiable {
  case export(ShareRecord)
  case editor(SharesRoute)
  case qr(ShareQRPresentation)
  case tagManagement
  case logs

  var id: String {
    switch self {
    case .export(let share): "export-\(share.id)"
    case .editor(let route): "editor-\(route)"
    case .qr(let qr): "qr-\(qr.id.uuidString)"
    case .tagManagement: "tagManagement"
    case .logs: "logs"
    }
  }
}

private enum ShareDeletion: Identifiable {
  case single(ShareRecord)
  case batch(count: Int)

  var id: String {
    switch self {
    case .single(let share): "single-\(share.id)"
    case .batch(let count): "batch-\(count)"
    }
  }
}

private struct ShareQRPresentation: Identifiable {
  let id = UUID()
  let title: String
  let url: URL
}
