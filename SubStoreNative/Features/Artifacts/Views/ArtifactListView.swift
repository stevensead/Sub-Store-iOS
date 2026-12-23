import SwiftUI
import UIKit

struct ArtifactListView: View {
  var inDistributionShell = false

  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores
  @Environment(\.openURL) private var openURL

  private var store: ArtifactsStore { tabStores.artifacts }
  private var isTabActive: Bool { coordinator.isActive(logicalSection: .sync) }

  @State private var activeSheet: ActiveSheet?
  @State private var confirmSheet: ArtifactConfirmSheet?
  @State private var editMode = EditMode.inactive
  @State private var syncTask: Task<Void, Never>?
  @State private var copyFeedbackTrigger = 0

  private var supportsShare: Bool {
    appState.environment?.supportsShare ?? true
  }

  private var supportsArchive: Bool {
    appState.environment?.supportsArchive ?? true
  }

  var body: some View {
    @Bindable var store = store

    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreResourceListSkeleton(
          showsSearchBar: true,
          showsChips: false,
          cardCount: 5,
          trailingKind: .toggle,
          accessibilityLabel: L10n.tr("正在加载同步产物")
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
        artifactList
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    .subStoreTabTopBar {
      topBarTrailing
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .sheet(item: $activeSheet) { sheet in
      switch sheet {
      case .editor(let route):
        NavigationStack {
          ArtifactEditorView(
            route: route,
            store: store,
            isNodeBackend: appState.environment?.backend == "Node",
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifyArtifactsChanged(source: .artifacts) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .tagManagement:
        ResourceTagManagementSheet(
          store: store,
          onDidMutate: { syncBus.notifyArtifactsChanged(source: .artifacts) }
        )
      case .logs:
        BackendLogsSheet()
      }
    }
    .sheet(item: $confirmSheet) { sheet in
      switch sheet {
      case .delete(let item):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除同步产物"),
          subject: SubStoreConfirmSheet.Subject(
            icon: item.systemImage,
            name: item.displayTitle,
            meta: item.meta
          ),
          reason: L10n.tr("移到归档后可随时恢复；本地条目删除后，远程 Gist 清理状态会单独反馈。"),
          legacyReason: L10n.tr("永久删除后无法撤销；若此前上传过，将尝试清理对应远程 Gist 文件。"),
          supportsArchive: supportsArchive,
          onArchive: {
            archiveWithUndo(item.name)
          },
          onDelete: {
            deletePermanently(item.name)
          }
        )
      case .batchDelete(let count):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久删除同步产物"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "arrow.triangle.2.circlepath",
            name: L10n.tr("已选 %lld 项同步产物", Int64(count)),
            meta: L10n.tr("云端同步配置")
          ),
          reason: L10n.tr("将永久删除所选的 %lld 项同步产物且无法恢复；若此前上传过，将尝试清理对应远程 Gist 文件。", Int64(count)),
          confirmTitle: L10n.tr("永久删除")
        ) {
          deleteSelected(mode: .permanent)
        }
      case .restoreGist:
        SubStoreConfirmSheet.attentionConfirm(
          title: L10n.tr("从云端 Gist 恢复"),
          headingIcon: "icloud.and.arrow.down.fill",
          subject: SubStoreConfirmSheet.Subject(
            icon: "arrow.triangle.2.circlepath",
            name: L10n.tr("Artifact 云端 Gist 列表"),
            meta: L10n.tr("补充或更新本地同步产物")
          ),
          reason: L10n.tr("将读取后端已配置的 Artifact Gist 文件列表，并补充或更新本地条目。"),
          confirmTitle: L10n.tr("确认恢复"),
          confirmIcon: "icloud.and.arrow.down"
        ) {
          Task { await store.restore() }
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) {
        syncStatusBanner
        selectionTray
      }
    }
    .onChange(of: store.writeState) { _, state in
      if case .succeeded(let message) = state, message.hasPrefix(L10n.tr("已移到归档")) {
        return
      }
      notifications.update(state, channel: "artifacts.write")
      if case .succeeded = state {
        syncBus.notifyArtifactsChanged(source: .artifacts)
      }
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
    .onChange(of: store.isFiltering) { _, filtering in
      if filtering && editMode.isEditing {
        editMode = .inactive
      }
    }
    .onDisappear {
      syncTask?.cancel()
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
      .accessibilityIdentifier("完成同步多选")
    } else if editMode.isEditing {
      Button(L10n.tr("完成")) {
        withAnimation(.snappy) {
          editMode = .inactive
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .accessibilityIdentifier("完成Artifact排序")
    } else {
      Menu {
        if !store.artifacts.isEmpty {
          Button(L10n.tr("进入多选清理"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              editMode = .inactive
              store.isSelectionMode = true
            }
          }
        }

        Button(L10n.tr("全部立即同步"), systemImage: "icloud.and.arrow.up") {
          startSyncAll()
        }
        .disabled(store.artifacts.isEmpty || store.isSyncing)

        Button(L10n.tr("从云端 Gist 恢复"), systemImage: "icloud.and.arrow.down") {
          confirmSheet = .restoreGist
        }
        .disabled(store.isSyncing)

        if !store.isFiltering && !store.artifacts.isEmpty {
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

        if let repoURL = store.cloudRepositoryURL {
          Button(L10n.tr("打开云端仓库"), systemImage: "safari") {
            openURL(repoURL)
          }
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
      .accessibilityLabel(L10n.tr("同步更多操作"))
      .accessibilityIdentifier("同步更多操作")

      GlassCircleButton(
        systemImage: "plus",
        accessibilityLabel: L10n.tr("新建 Artifact")
      ) {
        activeSheet = .editor(.create)
      }
      .accessibilityIdentifier("新建 Artifact")
    }
  }

  // MARK: - 头部大标题与分段

  private var headerTitleBlock: some View {
    @Bindable var coordinator = coordinator
    return VStack(alignment: .leading, spacing: 12) {
      TabHello(inDistributionShell ? L10n.tr("分发") : L10n.tr("同步")) {
        let enabledCount = store.artifacts.filter { $0.sync == true }.count
        Text(verbatim: L10n.tr("%lld 项同步产物 · %lld 项自动同步", Int64(store.artifacts.count), Int64(enabledCount)))
          .monospacedDigit()
      }
      .accessibilityIdentifier(inDistributionShell ? "分发页面标题" : "同步页面标题")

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

  private var artifactList: some View {
    @Bindable var store = store
    return ScrollViewReader { scrollProxy in
      List {
        VStack(alignment: .leading, spacing: 12) {
          headerTitleBlock

          SubStoreSearchField(L10n.tr("搜索产物名称、备注或来源"), text: $store.searchText)
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
            .accessibilityIdentifier("搜索 Artifact")

          if !store.artifacts.isEmpty || !store.tags.isEmpty {
            filterChipsRow
          }

          if appState.environment?.backend == "Node" {
            SubStoreBanner(tone: .blue, systemImage: "clock.badge.checkmark") {
              Text(L10n.tr("当前为 Node 后端，支持为每项同步产物配置独立 Cron 定时表达式。"))
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          }
        }
        .padding(.bottom, 2)
        .plainRow()

        if store.artifacts.isEmpty {
          EmptyStateCard(
            systemImage: "arrow.triangle.2.circlepath",
            title: L10n.tr("还没有同步配置"),
            message: L10n.tr("新建 Artifact 将订阅或文件自动同步至云端 Gist，或从已有 Gist 恢复。"),
            tone: .blue,
            actionTitle: L10n.tr("新建 Artifact"),
            actionSystemImage: "plus"
          ) {
            activeSheet = .editor(.create)
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 16)
          .plainRow()
        } else if store.filteredArtifacts.isEmpty {
          EmptyStateCard(
            systemImage: "magnifyingglass",
            title: L10n.tr("没有匹配的同步产物"),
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
          Section {
            ForEach(store.filteredArtifacts) { artifact in
              artifactCell(artifact)
                .plainRow()
                .id(artifact.id)
            }
            .onMove { offsets, destination in
              Task { await store.move(from: offsets, to: destination) }
            }
          } header: {
            SubStoreSectionTitle(
              L10n.tr("同步产物"),
              count: store.filteredArtifacts.count,
              topPadding: SubStoreMetrics.Spacing.sectionTopFirst
            )
          }
        }
      }
      .plainList(bottomMargin: SubStoreMetrics.Spacing.tabBottomClearance)
      .scrollDismissesKeyboard(.interactively)
      .subStoreListQuickScrubber(items: scrubberItems, scrollProxy: scrollProxy)
    }
  }

  private var scrubberItems: [ListQuickScrubberItem] {
    guard !store.artifacts.isEmpty, !store.filteredArtifacts.isEmpty else { return [] }
    return store.filteredArtifacts.map { artifact in
      let meta = artifact.platform?.title ?? artifact.type?.title ?? L10n.tr("同步产物")
      return ListQuickScrubberItem(id: artifact.id, title: artifact.displayTitle, meta: meta)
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
        if !store.tags.isEmpty && store.hasUntaggedArtifacts {
          SubStoreFilterChip(L10n.tr("未分组"), selected: store.listFilter == .untagged) {
            store.listFilter = .untagged
          }
        }
        SubStoreFilterChip(L10n.tr("管理标签"), systemImage: "tag", selected: false) {
          activeSheet = .tagManagement
        }
        .accessibilityIdentifier("同步产物管理标签入口")
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func artifactCell(_ artifact: Artifact) -> some View {
    ArtifactRowView(
      artifact: artifact,
      isSelectionMode: store.isSelectionMode,
      isSelected: store.selectedNames.contains(artifact.name),
      showsCustomIcon: preferences.showResourceIcons,
      defaultIconColor: preferences.defaultResourceIconColor,
      defaultIconFit: preferences.defaultResourceIconFit,
      onOpen: {
        if store.isSelectionMode {
          guard !store.isRunningBatchOperation else { return }
          store.toggleSelection(artifact)
        } else {
          activeSheet = .editor(.edit(artifact.name))
        }
      },
      onToggleSync: { enabled in
        Task {
          await store.toggleSync(for: artifact, enabled: enabled)
        }
      }
    )
    .resourceListCardContextMenu(
      draggable: "substore://artifacts/\(encoded(artifact.name))"
    ) {
      Button(L10n.tr("立即同步"), systemImage: "icloud.and.arrow.up") {
        startSyncOne(artifact.name)
      }
      .disabled(store.isSyncing)

      if let remoteURL = remoteURL(for: artifact) {
        Button(L10n.tr("复制远程直链"), systemImage: "doc.on.doc") {
          copyRemoteURL(remoteURL, title: artifact.displayTitle)
        }
        Button(L10n.tr("在浏览器打开远端"), systemImage: "safari") {
          openURL(remoteURL)
        }
      }

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.edit(artifact.name))
      }

      Button(
        artifact.sync == true ? L10n.tr("退出全部同步") : L10n.tr("加入全部同步"),
        systemImage: artifact.sync == true ? "pause.circle" : "play.circle"
      ) {
        Task {
          await store.toggleSync(for: artifact, enabled: artifact.sync != true)
        }
      }

      Divider()

      if supportsArchive {
        Button(L10n.tr("移到归档"), systemImage: "archivebox") {
          archiveWithUndo(artifact.name)
        }
      }

      Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
        confirmSheet = .delete(ArtifactDeletion(artifact: artifact))
      }
    }
    .subStoreVaporizeRemoval(store.vaporizingNames.contains(artifact.name))
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("立即同步"), systemImage: "icloud.and.arrow.up") {
        startSyncOne(artifact.name)
      }
      .tint(SubStorePalette.swipeControl)
      .disabled(store.isSyncing)

      if let remoteURL = remoteURL(for: artifact) {
        Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
          copyRemoteURL(remoteURL, title: artifact.displayTitle)
        }
        .tint(SubStorePalette.swipeViolet)
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        confirmSheet = .delete(ArtifactDeletion(artifact: artifact))
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.edit(artifact.name))
      }
      .tint(SubStorePalette.swipeControl)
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
        .disabled(store.visibleSelectionNames.isEmpty)
        .accessibilityIdentifier("同步多选全选")

        Spacer(minLength: 4)

        if supportsArchive {
          Button {
            deleteSelected(mode: .archive)
          } label: {
            Label(L10n.tr("归档"), systemImage: "archivebox")
          }
          .buttonStyle(.primary(.regular))
          .disabled(store.selectedCount == 0)
          .accessibilityIdentifier("同步多选归档")
        }

        Button {
          confirmSheet = .batchDelete(count: store.selectedCount)
        } label: {
          Label("删除 (\(store.selectedCount))", systemImage: "trash")
        }
        .buttonStyle(.danger(.regular))
        .disabled(store.selectedCount == 0)
        .accessibilityIdentifier("同步多选删除")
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

  // MARK: - SubStoreBanner 同步进度条

  @ViewBuilder
  private var syncStatusBanner: some View {
    switch store.syncState {
    case .idle:
      EmptyView()
    case .running(let name, let completed, let total):
      SubStoreBanner(tone: .blue, systemImage: "icloud.and.arrow.up") {
        HStack(spacing: 10) {
          ProgressView()
            .controlSize(.small)
          VStack(alignment: .leading, spacing: 2) {
            Text(name.map { L10n.tr("正在同步「%@」", $0) } ?? L10n.tr("正在同步全部产物"))
              .font(SubStoreTypography.button)
              .foregroundStyle(SubStorePalette.ink)
            Text(total > 0 ? L10n.tr("进度 %lld / %lld", Int64(completed), Int64(total)) : L10n.tr("等待后端生成与上传…"))
              .font(SubStoreTypography.facts)
              .monospacedDigit()
              .foregroundStyle(SubStorePalette.ink2)
          }
          Spacer(minLength: 4)
          Button(L10n.tr("取消")) {
            syncTask?.cancel()
          }
          .buttonStyle(.secondary(.small))
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 8)
      .accessibilityIdentifier("Artifact 同步进度")
    case .finished(let summary):
      let tone: SubStoreTone =
        switch summary.outcome {
        case .succeeded: .ok
        case .canceled, .partiallyFailed: .warn
        case .failed: .bad
        }
      let icon =
        switch summary.outcome {
        case .succeeded: "checkmark.circle.fill"
        case .canceled: "xmark.circle.fill"
        case .partiallyFailed, .failed: "exclamationmark.triangle.fill"
        }
      SubStoreBanner(tone: tone, systemImage: icon) {
        HStack(spacing: 8) {
          Text(verbatim: summary.message)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink)
          Spacer(minLength: 4)
          Button(L10n.tr("关闭")) {
            store.clearSyncState()
          }
          .buttonStyle(.quiet(.small))
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 8)
      .accessibilityIdentifier("Artifact 同步结果")
    }
  }

  // MARK: - 操作逻辑

  private func remoteURL(for artifact: Artifact) -> URL? {
    guard artifact.upload != false, let raw = artifact.url, !raw.isEmpty else { return nil }
    return URL(string: raw)
  }

  private func copyRemoteURL(_ url: URL, title: String) {
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制「%@」远程直链", title),
      kind: .success,
      channel: "artifacts.copy"
    )
  }

  private func startSyncOne(_ name: String) {
    syncTask?.cancel()
    syncTask = Task { await store.syncOne(name: name) }
  }

  private func startSyncAll() {
    syncTask?.cancel()
    syncTask = Task { await store.syncAll() }
  }

  private func archiveWithUndo(_ name: String) {
    Task {
      let token = await store.delete(name: name, mode: .archive)
      if let token {
        syncBus.notifyArtifactsChanged(source: .artifacts)
        notifications.show(
          title: L10n.tr("已归档「%@」", name),
          kind: .success,
          duration: 4.5,
          channel: "artifacts.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await store.restoreArchived(token) {
              syncBus.notifyArtifactsChanged(source: .artifacts)
            }
          }
        }
      }
    }
  }

  private func deletePermanently(_ name: String) {
    Task {
      _ = await store.delete(name: name, mode: .permanent)
      syncBus.notifyArtifactsChanged(source: .artifacts)
    }
  }

  private func deleteSelected(mode: DeleteMode) {
    Task {
      let deletedCount = await store.deleteSelected(mode: mode)
      if deletedCount > 0 {
        syncBus.notifyArtifactsChanged(source: .artifacts)
      }
    }
  }

  private func handleNavigationTarget() {
    guard case .artifact(let name) = coordinator.target else { return }
    activeSheet = .editor(.edit(name))
    coordinator.consumeTarget {
      if case .artifact = $0 { return true }
      return false
    }
  }

  private func handleCommand(_ command: NavigationCommand?) {
    guard coordinator.isActive(logicalSection: .sync), let command else { return }
    switch command.kind {
    case .create:
      activeSheet = .editor(.create)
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
  case editor(ArtifactsRoute)
  case tagManagement
  case logs

  var id: String {
    switch self {
    case .editor(let route): "editor-\(route)"
    case .tagManagement: "tagManagement"
    case .logs: "logs"
    }
  }
}

private enum ArtifactConfirmSheet: Identifiable {
  case delete(ArtifactDeletion)
  case batchDelete(count: Int)
  case restoreGist

  var id: String {
    switch self {
    case .delete(let deletion): "delete-\(deletion.id.uuidString)"
    case .batchDelete(let count): "batch-delete-\(count)"
    case .restoreGist: "restore-gist"
    }
  }
}

private struct ArtifactDeletion: Identifiable {
  let id = UUID()
  let name: String
  let displayTitle: String
  let meta: String
  let systemImage: String

  init(artifact: Artifact) {
    self.name = artifact.name
    self.displayTitle = artifact.displayTitle
    let platform = artifact.platform?.title ?? L10n.tr("同步产物")
    let source = artifact.source ?? artifact.name
    self.meta = "\(platform) · \(source)"
    self.systemImage = artifact.type?.systemImage ?? "arrow.triangle.2.circlepath"
  }
}
