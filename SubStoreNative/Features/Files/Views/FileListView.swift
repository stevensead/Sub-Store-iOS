import SwiftUI
import UIKit

struct FileListView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus
  @Environment(AppTabStores.self) private var tabStores

  private var store: FilesStore { tabStores.files }
  private var isTabActive: Bool { coordinator.isActive(logicalSection: .files) }
  private var supportsArchive: Bool { appState.environment?.supportsArchive ?? true }

  @State private var activeSheet: ActiveSheet?
  @State private var pendingCreateRoute: FilesRoute?
  @State private var pendingImportFromCreateSheet = false
  @State private var showsImporter = false
  @State private var deletion: FileDeletion?
  @State private var previewPresentation: FileListPreviewPresentation?
  @State private var sharePresentation: FileShareResourcePresentation?
  @State private var previewError: String?
  @State private var previewTask: Task<Void, Never>?
  @State private var editMode = EditMode.inactive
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
          accessibilityLabel: L10n.tr("正在加载文件")
        ) {
          SubStoreSkeletonTabHeader(title: L10n.tr("文件"))
        }
        .transition(.opacity)
      case .failed(let message):
        ScrollView {
          VStack(spacing: 16) {
            TabHello(L10n.tr("文件"))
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
        fileList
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
      case .createType:
        NewFileTypeSheet(
          onSelect: { route in
            pendingCreateRoute = route
            activeSheet = nil
          },
          onImport: {
            pendingImportFromCreateSheet = true
            activeSheet = nil
          }
        )
      case .editor(let route):
        NavigationStack {
          FileEditorView(
            route: route,
            store: store,
            presentedInSheet: true,
            onClose: { activeSheet = nil },
            onDidMutate: { syncBus.notifyFilesChanged(source: .files) }
          )
        }
        .tint(SubStorePalette.control)
        .subStoreSheet(desk: true)
      case .shareFile(let item):
        ActivityView(items: [item.url])
          .presentationDetents([.medium])
      case .tagManagement:
        ResourceTagManagementSheet(
          store: store,
          onDidMutate: { syncBus.notifyFilesChanged(source: .files) }
        )
      case .logs:
        BackendLogsSheet()
      }
    }
    .subStoreDocumentPicker(isPresented: $showsImporter) { result in
      Task { await importFile(result) }
    }
    .sheet(item: $deletion) { target in
      switch target {
      case .single(let item):
        SubStoreConfirmSheet.resourceDelete(
          title: L10n.tr("删除文件"),
          subject: SubStoreConfirmSheet.Subject(
            icon: item.systemImage,
            name: item.displayTitle,
            meta: item.meta
          ),
          reason: L10n.tr("移到归档后可随时从归档回收站恢复；永久删除无法撤销。"),
          legacyReason: L10n.tr("永久删除后无法撤销，请确认继续操作。"),
          supportsArchive: supportsArchive,
          onArchive: {
            archiveWithUndo(item.name)
          },
          onDelete: {
            deletePermanently(item.name)
          }
        )
      case .batch(let count):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久删除文件"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "doc.on.doc",
            name: L10n.tr("已选 %lld 个文件", Int64(count)),
            meta: L10n.tr("普通文件与 Mihomo 配置")
          ),
          reason: L10n.tr("将永久删除所选的 %lld 个文件，删除后无法恢复。", Int64(count)),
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
      FilePreviewView(
        fileName: presentation.name,
        result: presentation.result,
        language: presentation.language,
        onRefresh: {
          let draft = try await store.draft(for: .edit(presentation.name))
          return try await store.preview(draft)
        },
        onLanguageChange: { newLanguage in
          await store.persistPreviewLanguage(name: presentation.name, language: newLanguage)
        }
      )
    }
    .fullScreenCover(item: $sharePresentation) { presentation in
      CreateShareFromResourceView(type: .file, name: presentation.name)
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
        return
      }
      notifications.update(state, channel: "files.write")
      if case .succeeded = state {
        syncBus.notifyFilesChanged(source: .files)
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
    .refreshable {
      await store.load(force: true)
    }
    .onChange(of: store.isFiltering) { _, filtering in
      if filtering && editMode.isEditing {
        editMode = .inactive
      }
    }
    .onDisappear {
      previewTask?.cancel()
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
      .accessibilityIdentifier("完成文件多选")
    } else if editMode.isEditing {
      Button(L10n.tr("完成")) {
        withAnimation(.snappy) {
          editMode = .inactive
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .accessibilityIdentifier("完成文件排序")
    } else {
      Menu {
        if !store.files.isEmpty {
          Button(L10n.tr("进入多选清理"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              editMode = .inactive
              store.isSelectionMode = true
            }
          }
        }
        if !store.isFiltering && !store.files.isEmpty {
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
      .accessibilityIdentifier("文件更多操作")

      GlassCircleButton(
        systemImage: "plus",
        accessibilityLabel: L10n.tr("新建文件")
      ) {
        activeSheet = .createType
      }
      .accessibilityIdentifier("新建文件")
    }
  }

  // MARK: - Flat App 主列表

  private var fileList: some View {
    @Bindable var store = store
    return ScrollViewReader { scrollProxy in
      List {
        VStack(alignment: .leading, spacing: 12) {
          TabHello(L10n.tr("文件")) {
            let mihomoCount = store.files.filter { $0.normalizedType == .mihomo }.count
            let regularCount = store.files.count - mihomoCount
            Text(verbatim: L10n.tr("%lld 个普通文件 · %lld 个 Mihomo 配置", Int64(regularCount), Int64(mihomoCount)))
              .monospacedDigit()
          }
          .accessibilityIdentifier("文件页面标题")

          SubStoreSearchField(L10n.tr("搜索文件名称、备注或标签"), text: $store.searchText)
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
            .accessibilityIdentifier("搜索文件")

          filterChipsRow
        }
        .padding(.bottom, 2)
        .plainRow()

        if store.files.isEmpty {
          EmptyStateCard(
            systemImage: "doc.badge.plus",
            title: L10n.tr("还没有文件"),
            message: L10n.tr("新建普通文件、Mihomo 配置，或直接导入 Sub-Store JSON 定义。"),
            tone: .blue,
            actionTitle: L10n.tr("新建文件"),
            actionSystemImage: "plus"
          ) {
            activeSheet = .createType
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 16)
          .plainRow()
        } else if store.filteredFiles.isEmpty {
          EmptyStateCard(
            systemImage: "magnifyingglass",
            title: L10n.tr("没有匹配的文件"),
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
            ForEach(store.filteredFiles) { file in
              fileCell(file)
                .plainRow()
                .id(file.id)
            }
            .onMove { offsets, destination in
              Task { await store.move(from: offsets, to: destination) }
            }
          } header: {
            SubStoreSectionTitle(
              L10n.tr("全部文件"),
              count: store.filteredFiles.count,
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
    guard !store.files.isEmpty, !store.filteredFiles.isEmpty else { return [] }
    return store.filteredFiles.map { file in
      let meta: String =
        if file.normalizedType == .mihomo {
          L10n.tr("Mihomo 配置")
        } else {
          file.source == "remote" ? L10n.tr("远程文件") : L10n.tr("本地文件")
        }
      return ListQuickScrubberItem(id: file.id, title: file.displayTitle, meta: meta)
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
        if store.hasRemoteFiles {
          SubStoreFilterChip(L10n.tr("远程"), selected: store.listFilter == .remote) {
            store.listFilter = .remote
          }
        }
        if store.hasLocalFiles {
          SubStoreFilterChip(L10n.tr("本地"), selected: store.listFilter == .local) {
            store.listFilter = .local
          }
        }
        if store.hasMihomoFiles {
          SubStoreFilterChip("Mihomo", selected: store.listFilter == .mihomo) {
            store.listFilter = .mihomo
          }
        }
        if !store.tags.isEmpty && store.hasUntaggedFiles {
          SubStoreFilterChip(L10n.tr("未分组"), selected: store.listFilter == .untagged) {
            store.listFilter = .untagged
          }
        }
        SubStoreFilterChip(L10n.tr("管理标签"), systemImage: "tag", selected: false) {
          activeSheet = .tagManagement
        }
        .accessibilityIdentifier("文件管理标签入口")
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
  }

  private func fileCell(_ file: FileDefinition) -> some View {
    Button {
      if store.isSelectionMode {
        guard !store.isRunningBatchOperation else { return }
        store.toggleSelection(file)
      } else if editMode.isEditing {
        activeSheet = .editor(.edit(file.name))
      } else {
        preview(file.name)
      }
    } label: {
      FileRowView(
        file: file,
        isPreviewing: store.previewingFileName == file.name,
        isSelectionMode: store.isSelectionMode,
        isSelected: store.selectedNames.contains(file.name),
        showsCustomIcon: preferences.showResourceIcons,
        defaultIconColor: preferences.defaultResourceIconColor,
        defaultIconFit: preferences.defaultResourceIconFit
      )
      .equatable()
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("文件资源-\(file.name)")
    .resourceListCardContextMenu(
      draggable: "substore://files/\(encoded(file.name))"
    ) {
      fileContextMenu(for: file)
    }
    .subStoreVaporizeRemoval(store.vaporizingNames.contains(file.name))
    .swipeActions(edge: .leading, allowsFullSwipe: false) {
      Button(L10n.tr("复制链接"), systemImage: "doc.on.doc") {
        copyDirectLink(for: file)
      }
      .tint(SubStorePalette.swipeControl)

      if appState.environment?.supportsShare != false {
        Button(L10n.tr("分享"), systemImage: "square.and.arrow.up") {
          sharePresentation = FileShareResourcePresentation(name: file.name)
        }
        .tint(SubStorePalette.swipeSuccess)
      }

      Button(L10n.tr("预览"), systemImage: "eye") {
        preview(file.name)
      }
      .tint(SubStorePalette.swipeViolet)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(L10n.tr("删除"), systemImage: "trash") {
        deletion = .file(file)
      }
      .tint(SubStorePalette.swipeDanger)

      Button(L10n.tr("复制"), systemImage: "plus.square.on.square") {
        Task {
          if await store.cloneFile(file) != nil {
            syncBus.notifyFilesChanged(source: .files)
          }
        }
      }
      .tint(SubStorePalette.swipeAttention)

      Button(L10n.tr("编辑"), systemImage: "pencil") {
        activeSheet = .editor(.edit(file.name))
      }
      .tint(SubStorePalette.swipeControl)
    }
  }

  @ViewBuilder
  private func fileContextMenu(for file: FileDefinition) -> some View {
    Button(L10n.tr("即时预览"), systemImage: "eye") {
      preview(file.name)
    }
    Button(L10n.tr("复制直链"), systemImage: "doc.on.doc") {
      copyDirectLink(for: file)
    }
    Button(L10n.tr("编辑"), systemImage: "pencil") {
      activeSheet = .editor(.edit(file.name))
    }
    Button(L10n.tr("创建分享"), systemImage: "square.and.arrow.up") {
      sharePresentation = FileShareResourcePresentation(name: file.name)
    }
    Button(L10n.tr("一键克隆"), systemImage: "plus.square.on.square") {
      Task {
        if await store.cloneFile(file) != nil {
          syncBus.notifyFilesChanged(source: .files)
        }
      }
    }
    Divider()
    Button(L10n.tr("下载处理结果"), systemImage: "arrow.down.circle") {
      export(file.name, processed: true)
    }
    Button(L10n.tr("导出原始 JSON"), systemImage: "arrow.up.doc") {
      export(file.name, processed: false)
    }
    Divider()
    if supportsArchive {
      Button(L10n.tr("移到归档"), systemImage: "archivebox") {
        archiveWithUndo(file.name)
      }
    }
    Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
      deletion = .file(file)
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
        .accessibilityIdentifier("文件多选全选")

        Spacer(minLength: 4)

        if supportsArchive {
          Button {
            deleteSelected(mode: .archive)
          } label: {
            Label(L10n.tr("归档"), systemImage: "archivebox")
          }
          .buttonStyle(.primary(.regular))
          .disabled(store.selectedCount == 0)
          .accessibilityIdentifier("文件多选归档")
        }

        Button {
          deletion = .batch(count: store.selectedCount)
        } label: {
          Label("删除 (\(store.selectedCount))", systemImage: "trash")
        }
        .buttonStyle(.danger(.regular))
        .disabled(store.selectedCount == 0)
        .accessibilityIdentifier("文件多选删除")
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

  private func copyDirectLink(for file: FileDefinition) {
    guard let url = store.downloadURL(name: file.name) else {
      notifications.show(title: L10n.tr("无法生成下载直链"), kind: .error, channel: "files.copy")
      return
    }
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制「%@」直链", file.displayTitle),
      kind: .success,
      channel: "files.copy"
    )
  }

  private func archiveWithUndo(_ name: String) {
    Task {
      let token = await store.delete(name: name, mode: .archive)
      if let token {
        syncBus.notifyFilesChanged(source: .files)
        notifications.show(
          title: L10n.tr("已归档「%@」", name),
          kind: .success,
          duration: 4.5,
          channel: "files.archive",
          actionTitle: L10n.tr("撤销")
        ) {
          Task { @MainActor in
            if await store.restoreArchived(token) {
              syncBus.notifyFilesChanged(source: .files)
            }
          }
        }
      }
    }
  }

  private func deletePermanently(_ name: String) {
    Task {
      _ = await store.delete(name: name, mode: .permanent)
      syncBus.notifyFilesChanged(source: .files)
    }
  }

  private func deleteSelected(mode: DeleteMode) {
    Task {
      let deletedCount = await store.deleteSelected(mode: mode)
      if deletedCount > 0 {
        syncBus.notifyFilesChanged(source: .files)
      }
    }
  }

  private func export(_ name: String, processed: Bool) {
    Task {
      if let url = await store.export(name: name, processed: processed) {
        activeSheet = .shareFile(FileShareItem(url: url))
      }
    }
  }

  private func preview(_ name: String) {
    previewTask?.cancel()
    previewError = nil
    previewTask = Task {
      do {
        let (draft, result) = try await store.beginPreview(name: name)
        try Task.checkCancellation()
        previewPresentation = FileListPreviewPresentation(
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

  private func importFile(_ result: Result<ImportedDocument, Error>) async {
    do {
      let document = try result.get()
      let count = await store.importDefinitions(document.data)
      if count > 0 {
        syncBus.notifyFilesChanged(source: .files)
      }
    } catch {
      guard !DocumentFileReader.isUserCancelled(error) else { return }
      store.report(error)
    }
  }

  private func handleNavigationTarget() {
    guard let target = coordinator.target else { return }
    switch target {
    case .file(let name):
      activeSheet = .editor(.edit(name))
    case .importedFile(let url, .files):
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
    guard coordinator.isActive(logicalSection: .files), let command else { return }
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
  case createType
  case editor(FilesRoute)
  case shareFile(FileShareItem)
  case tagManagement
  case logs

  var id: String {
    switch self {
    case .createType: "createType"
    case .editor(let route): "editor-\(route)"
    case .shareFile(let item): "share-\(item.id.uuidString)"
    case .tagManagement: "tagManagement"
    case .logs: "logs"
    }
  }
}

private enum FileDeletion: Identifiable {
  case single(SingleFileDeletion)
  case batch(count: Int)

  var id: String {
    switch self {
    case .single(let item): "single:\(item.id.uuidString)"
    case .batch(let count): "batch:\(count)"
    }
  }

  static func file(_ file: FileDefinition) -> FileDeletion {
    .single(SingleFileDeletion(file: file))
  }
}

private struct SingleFileDeletion: Identifiable {
  let id = UUID()
  let name: String
  let displayTitle: String
  let meta: String
  let systemImage: String

  init(file: FileDefinition) {
    self.name = file.name
    self.displayTitle = file.displayTitle
    let kindTitle = file.normalizedType.title
    let sourceLabel = file.source == "remote" ? L10n.tr("远程") : L10n.tr("本地")
    self.meta =
      file.displayTitle == file.name
      ? "\(kindTitle) · \(sourceLabel)"
      : "\(kindTitle) · \(file.name)"
    self.systemImage = file.normalizedType.systemImage
  }
}

private struct FileShareItem: Identifiable {
  let id = UUID()
  let url: URL
}

private struct FileListPreviewPresentation: Identifiable {
  let id = UUID()
  let name: String
  let result: FilePreviewResult
  let language: EditorLanguage
}

private struct FileShareResourcePresentation: Identifiable {
  let id = UUID()
  let name: String
}
