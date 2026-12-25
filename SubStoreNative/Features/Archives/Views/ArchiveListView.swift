import SwiftUI

/// 归档回收站（Flat App 风格 `plainList()` + `ResourceIconView` + `ArchiveSnapshotSheet` 快照预览 + 底部多选玻璃托盘）。
struct ArchiveListView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  @State private var store = ArchivesStore()
  @State private var snapshotEntry: ArchiveEntry?
  @State private var pendingAction: ArchiveAction?
  @State private var editMode = EditMode.inactive
  @State private var collapsedTypes = Set<ArchiveItemType>()

  var body: some View {
    @Bindable var store = store

    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreResourceListSkeleton(
          showsSearchBar: true,
          showsChips: true,
          cardCount: 6,
          accessibilityLabel: L10n.tr("正在加载归档")
        )
        .transition(.opacity)
      case .failed(let message):
        ScrollView {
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
          .padding(.top, 20)
        }
        .listGround()
        .transition(.opacity)
      default:
        archiveList
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    .navigationTitle(L10n.tr("归档"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbarContent }
    .sheet(item: $snapshotEntry) { entry in
      ArchiveSnapshotSheet(entry: entry, store: store)
    }
    .sheet(item: $pendingAction) { action in
      switch action {
      case .restore(let entry):
        SubStoreConfirmSheet.attentionConfirm(
          title: L10n.tr("恢复归档"),
          headingIcon: "arrow.uturn.backward.circle.fill",
          subject: SubStoreConfirmSheet.Subject(
            icon: entry.itemType.systemImage,
            name: entry.displayTitle,
            meta: "\(entry.itemType.title) · \(entry.sourceDescription)"
          ),
          reason: L10n.tr("如果存在同名资源，恢复会失败并保留当前归档条目。"),
          confirmTitle: L10n.tr("确认恢复"),
          confirmIcon: "arrow.uturn.backward"
        ) {
          perform(action)
        }
      case .delete(let entry):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久删除归档"),
          subject: SubStoreConfirmSheet.Subject(
            icon: entry.itemType.systemImage,
            name: entry.displayTitle,
            meta: "\(entry.itemType.title) · \(entry.sourceDescription)"
          ),
          reason: L10n.tr("永久删除后无法恢复该归档快照。"),
          confirmTitle: L10n.tr("确认删除")
        ) {
          perform(action)
        }
      case .deleteSelected(let count):
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("批量永久删除归档"),
          subject: SubStoreConfirmSheet.Subject(
            icon: "archivebox",
            name: L10n.tr("已选 %lld 条归档", Int64(count)),
            meta: L10n.tr("归档回收站清理")
          ),
          reason: L10n.tr("将彻底清除所选的 %lld 条归档快照，删除后无法恢复。", Int64(count)),
          confirmTitle: L10n.tr("确认删除")
        ) {
          perform(action)
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      selectionTray
    }
    .onChange(of: store.writeState) { _, state in
      notifications.update(state, channel: "archives.write")
    }
    .task(id: appState.connectionContextID) {
      store.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL,
        contextID: appState.connectionContextID.uuidString
      )
      await store.load(force: true)
    }
    .onChange(of: store.isFiltering) { _, filtering in
      if filtering && editMode.isEditing {
        editMode = .inactive
      }
    }
    .refreshable {
      await store.load(force: true)
    }
    .environment(\.editMode, $editMode)
  }

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    ToolbarItemGroup(placement: .topBarTrailing) {
      if store.isSelectionMode {
        Button(L10n.tr("完成")) {
          withAnimation(.snappy) {
            store.exitSelectionMode()
          }
        }
        .fontWeight(.semibold)
        .disabled(store.isRunningBatchOperation)
      } else if editMode.isEditing {
        Button(L10n.tr("完成")) {
          withAnimation(.snappy) {
            editMode = .inactive
          }
        }
        .fontWeight(.semibold)
      } else if !store.entries.isEmpty {
        Menu {
          Button(L10n.tr("批量选择"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              editMode = .inactive
              store.isSelectionMode = true
            }
          }
          if !store.isFiltering {
            Button(L10n.tr("调整排序"), systemImage: "arrow.up.arrow.down") {
              withAnimation(.snappy) {
                editMode = .active
              }
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .accessibilityLabel(L10n.tr("归档操作"))
      }
    }
  }

  private var archiveList: some View {
    @Bindable var store = store
    return List {
      VStack(alignment: .leading, spacing: 12) {
        SubStoreSegmented(
          selection: $store.selectedCategory,
          options: ArchivesStore.CategoryTab.allCases
        ) { tab in
          Text(verbatim: tab.title)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .accessibilityIdentifier("归档分类分段切换")

        SubStoreSearchField(
          store.selectedCategory.searchPlaceholder,
          text: $store.searchText
        )
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .accessibilityIdentifier("搜索归档")

        if store.hasCategoryFilterChips {
          filterChipsRow
        }
      }
      .padding(.top, 8)
      .padding(.bottom, 2)
      .plainRow()

      if store.entries.isEmpty {
        EmptyStateCard(
          systemImage: "archivebox",
          title: L10n.tr("归档回收站为空"),
          message: L10n.tr("从订阅、文件、同步或分享列表移到归档的资源会暂存在这里，支持随时预览快照与恢复。"),
          tone: .neutral
        )
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .padding(.top, 16)
        .plainRow()
      } else if store.categoryEntries.isEmpty {
        EmptyStateCard(
          systemImage: "archivebox",
          title: store.selectedCategory.emptyTitle,
          message: L10n.tr("当前分类下还没有已归档内容，可切换其他分类查看。"),
          tone: .neutral,
          actionTitle: L10n.tr("查看全部归档"),
          actionSystemImage: "square.grid.2x2"
        ) {
          store.selectedCategory = .all
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .padding(.top, 16)
        .plainRow()
      } else if store.filteredEntries.isEmpty {
        EmptyStateCard(
          systemImage: "magnifyingglass",
          title: L10n.tr("没有匹配的归档"),
          message: L10n.tr("尝试更改搜索词或清除当前分类筛选条件。"),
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
        let visibleKnownTypes = ArchiveItemType.knownCases.filter { type in
          store.filteredEntries.contains { $0.itemType == type }
        }
        ForEach(Array(visibleKnownTypes.enumerated()), id: \.element) { index, type in
          let entries = store.filteredEntries.filter { $0.itemType == type }
          let isCollapsed = collapsedTypes.contains(type)
          Section {
            if !isCollapsed {
              ForEach(entries) { entry in
                archiveRow(entry)
                  .plainRow()
              }
              .onMove { offsets, destination in
                Task {
                  await store.move(type: type, from: offsets, to: destination)
                }
              }
            }
          } header: {
            archiveSectionHeader(
              type: type,
              count: entries.count,
              collapsed: isCollapsed,
              topPadding: index == 0
                ? SubStoreMetrics.Spacing.sectionTopFirst
                : SubStoreMetrics.Spacing.sectionTopSubsequent
            )
          }
        }

        let unknown = store.filteredEntries.filter {
          if case .unknown = $0.itemType { return true }
          return false
        }
        if !unknown.isEmpty {
          Section {
            ForEach(unknown) { entry in
              archiveRow(entry)
                .plainRow()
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
    .plainList()
    .scrollDismissesKeyboard(.interactively)
  }

  /// 当前顶部分类 Tab 对应的专属筛选胶囊条（子类型 + 当前分类标签 + 未分组）。
  private var filterChipsRow: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        SubStoreFilterChip(L10n.tr("全部"), selected: store.listFilter == .all) {
          store.listFilter = .all
        }

        switch store.selectedCategory {
        case .subscriptions:
          if store.hasSingleSubscriptionsInCategory && store.hasCollectionSubscriptionsInCategory {
            SubStoreFilterChip(
              L10n.tr("单条订阅"),
              selected: store.listFilter == .singleSubscription
            ) {
              store.listFilter = .singleSubscription
            }
            SubStoreFilterChip(
              L10n.tr("组合订阅"),
              selected: store.listFilter == .collectionSubscription
            ) {
              store.listFilter = .collectionSubscription
            }
          }
        case .files:
          if store.hasRegularFilesInCategory && store.hasMihomoFilesInCategory {
            SubStoreFilterChip(L10n.tr("普通文件"), selected: store.listFilter == .regularFile) {
              store.listFilter = .regularFile
            }
            SubStoreFilterChip("Mihomo", selected: store.listFilter == .mihomoFile) {
              store.listFilter = .mihomoFile
            }
          }
        case .shares:
          if store.shareResourceTypesInCategory.count > 1 {
            ForEach(store.shareResourceTypesInCategory, id: \.self) { shareType in
              SubStoreFilterChip(
                verbatim: shareType.title,
                selected: store.listFilter == .shareResource(shareType)
              ) {
                store.listFilter = .shareResource(shareType)
              }
            }
          }
        case .all, .artifacts:
          EmptyView()
        }

        ForEach(store.tags, id: \.self) { tag in
          SubStoreFilterChip(verbatim: tag, selected: store.listFilter == .tag(tag)) {
            store.listFilter = .tag(tag)
          }
        }

        if !store.tags.isEmpty && store.hasUntaggedEntriesInCategory {
          SubStoreFilterChip(L10n.tr("未分组"), selected: store.listFilter == .untagged) {
            store.listFilter = .untagged
          }
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 2)
    }
    .scrollIndicators(.hidden)
    .accessibilityIdentifier("归档分类筛选栏")
  }

  private func archiveSectionHeader(
    type: ArchiveItemType,
    count: Int,
    collapsed: Bool,
    topPadding: CGFloat
  ) -> some View {
    SubStoreSectionTitle(text: Text(verbatim: type.title), count: count, topPadding: topPadding) {
      HStack(spacing: 6) {
        if store.isSelectionMode {
          let allSelected = store.isAllSelected(for: type)
          Button(allSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
            store.toggleSelectAll(for: type)
          }
          .font(SubStoreTypography.pill)
          .foregroundStyle(allSelected ? SubStorePalette.ink2 : SubStorePalette.control)
          .buttonStyle(.plain)
          .accessibilityIdentifier("归档分组全选-\(type.rawValue)")
        }

        Button {
          withAnimation(.snappy(duration: 0.22)) {
            if collapsed {
              collapsedTypes.remove(type)
            } else {
              collapsedTypes.insert(type)
            }
          }
        } label: {
          Image(systemName: collapsed ? "chevron.right" : "chevron.down")
            .font(SubStoreTypography.icon(12, .semibold))
            .foregroundStyle(SubStorePalette.faint)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(collapsed ? L10n.tr("展开%@分组", type.title) : L10n.tr("折叠%@分组", type.title))
      }
    }
  }

  private func archiveRow(_ entry: ArchiveEntry) -> some View {
    let iconURL = snapshotString(entry, key: "icon")
    let isIconColor = snapshotBool(entry, key: "isIconColor") ?? preferences.defaultResourceIconColor

    return Button {
      if store.isSelectionMode {
        guard !store.isRunningBatchOperation else { return }
        store.toggleSelection(entry)
      } else {
        snapshotEntry = entry
      }
    } label: {
      HStack(spacing: 12) {
        if store.isSelectionMode {
          Image(
            systemName: store.selectedIDs.contains(entry.id)
              ? "checkmark.circle.fill" : "circle"
          )
          .font(SubStoreTypography.icon(21, .medium))
          .foregroundStyle(
            store.selectedIDs.contains(entry.id)
              ? SubStorePalette.control : SubStorePalette.faint
          )
          .frame(width: 24, height: 24)
        }

        ResourceIconView(
          urlString: preferences.showResourceIcons ? iconURL : nil,
          name: entry.displayTitle,
          isIconColor: isIconColor,
          iconFit: preferences.defaultResourceIconFit,
          fallbackSystemImage: entry.itemType.systemImage,
          size: 36,
          cornerRadius: 10
        )

        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .center, spacing: 6) {
            Text(verbatim: entry.displayTitle)
              .font(SubStoreTypography.rowTitle)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)

            let entryTags = orderedUniqueTags([entry.tag ?? []])
            if !entryTags.isEmpty {
              ResourceCardTagStrip(tags: entryTags)
            }
          }

          Text(verbatim: "\(entry.sourceDescription) · \(archiveDetail(entry))")
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if !store.isSelectionMode {
          Image(systemName: "chevron.right")
            .font(SubStoreTypography.icon(12, .semibold))
            .foregroundStyle(SubStorePalette.faint)
        }
      }
      .resourceListCardSurface()
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("归档-\(entry.displayTitle)")
    .resourceListCardContextMenu {
      Button(L10n.tr("查看快照详情"), systemImage: "doc.text.magnifyingglass") {
        snapshotEntry = entry
      }
      Button(L10n.tr("恢复此归档"), systemImage: "arrow.uturn.backward") {
        pendingAction = .restore(entry)
      }
      Divider()
      Button(L10n.tr("永久删除"), systemImage: "trash", role: .destructive) {
        pendingAction = .delete(entry)
      }
    }
    .subStoreVaporizeRemoval(store.vaporizingIDs.contains(entry.id))
    .swipeActions(edge: .leading, allowsFullSwipe: true) {
      Button {
        pendingAction = .restore(entry)
      } label: {
        Label(L10n.tr("恢复"), systemImage: "arrow.uturn.backward")
      }
      .tint(SubStorePalette.swipeControl)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button {
        pendingAction = .delete(entry)
      } label: {
        Label(L10n.tr("彻底删除"), systemImage: "trash")
      }
      .tint(SubStorePalette.swipeDanger)
    }
  }

  private func archiveDetail(_ entry: ArchiveEntry) -> String {
    guard let date = entry.archivedDate else {
      return entry.remark?.isEmpty == false ? entry.remark! : L10n.tr("已归档")
    }
    let formatted = date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(AppLocalization.currentLocale)
    )
    return L10n.tr("归档于 %@", formatted)
  }

  private func snapshotString(_ entry: ArchiveEntry, key: String) -> String? {
    guard case .object(let dict) = entry.snapshot,
      case .string(let value) = dict[key],
      !value.isEmpty
    else { return nil }
    return value
  }

  private func snapshotBool(_ entry: ArchiveEntry, key: String) -> Bool? {
    guard case .object(let dict) = entry.snapshot else { return nil }
    return dict[key]?.boolValue
  }

  // MARK: - 底部多选玻璃托盘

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
        .disabled(store.visibleSelectionIDs.isEmpty)
        .accessibilityIdentifier("归档多选全选")

        Spacer(minLength: 4)

        Button {
          Task {
            let types = await store.restoreSelected()
            for type in Set(types) {
              ArchivesStore.notifySyncBus(syncBus, for: type)
            }
          }
        } label: {
          Label(L10n.tr("恢复 (%lld)", Int64(store.selectedIDs.count)), systemImage: "arrow.uturn.backward")
        }
        .buttonStyle(.primary(.regular))
        .disabled(store.selectedIDs.isEmpty)
        .accessibilityIdentifier("归档多选恢复")

        Button {
          pendingAction = .deleteSelected(count: store.selectedIDs.count)
        } label: {
          Label("删除 (\(store.selectedIDs.count))", systemImage: "trash")
        }
        .buttonStyle(.danger(.regular))
        .disabled(store.selectedIDs.isEmpty)
        .accessibilityIdentifier("归档多选删除")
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

  private func perform(_ action: ArchiveAction) {
    Task {
      switch action {
      case .restore(let entry):
        if await store.restore(entry) {
          ArchivesStore.notifySyncBus(syncBus, for: entry.itemType)
        }
      case .delete(let entry):
        _ = await store.delete(entry)
      case .deleteSelected:
        await store.deleteSelected()
      }
    }
  }
}

private enum ArchiveAction: Identifiable {
  case restore(ArchiveEntry)
  case delete(ArchiveEntry)
  case deleteSelected(count: Int)

  var id: String {
    switch self {
    case .restore(let entry): "restore-\(entry.id)"
    case .delete(let entry): "delete-\(entry.id)"
    case .deleteSelected(let count): "delete-selected-\(count)"
    }
  }
}
