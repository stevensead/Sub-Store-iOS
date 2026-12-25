import SwiftUI
import UIKit

/// 统一全局资源标签管理弹窗（对齐 Sub-Store 2.46.0 & Front-End 2.35.0）：
/// - 支持全局模式（设置中心入口）与模块上下文入口（订阅 / 文件 / 同步 / 分享列表或编辑器选择器）；
/// - 展示跨模块计数徽章（订阅 / 分享 / 文件 / 同步）与组合订阅 `subscriptionTags` 关联引用计数；
/// - 支持全局拖拽排序并持久化到服务端（新后端 `POST /api/tags/order`，旧后端降级 `PATCH /api/settings`）；
/// - 重命名、独立多选合并、删除均接入防抖 `/api/tags/preview` 影响预览与 `expectedImpact` 乐观校验，
///   遇 `TAG_IMPACT_CHANGED` 自动刷新预览并提示用户重新确认；
/// - 旧后端（`< 2.46.0`）自动降级为逐条 `PATCH` 兼容同步，保证功能不退化。
struct ResourceTagManagementSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(AppTabStores.self) private var tabStores
  @Environment(ResourceSyncBus.self) private var syncBus

  private let scopedStore: (any ResourceTagManageable)?
  private let onDidMutate: (() -> Void)?
  private let onMessage: ((String, Bool) -> Void)?

  @State private var manager: GlobalTagManager?
  @State private var searchText = ""
  @State private var isWorking = false
  @State private var workingLabel = L10n.tr("正在同步标签…")
  @State private var inlineBanner: (message: String, isSuccess: Bool)?
  @State private var bannerDismissTask: Task<Void, Never>?
  @State private var showsCreateSheet = false
  @State private var mergeInitialSource: MergeSheetPresentation?
  @State private var renamingTag: String?
  @State private var deletingTag: String?
  @State private var showsResetOrderConfirm = false
  @State private var inspectedTag: TagNavigationItem?
  @State private var editMode = EditMode.active

  /// 全局模式入口（例如设置页工具箱或跨模块入口）。
  init(
    onDidMutate: (() -> Void)? = nil,
    onMessage: ((String, Bool) -> Void)? = nil
  ) {
    self.scopedStore = nil
    self.onDidMutate = onDidMutate
    self.onMessage = onMessage
  }

  /// 模块上下文入口（保留筛选快捷入口与单模块条目批量绑定详情页）。
  init<Store: ResourceTagManageable>(
    store: Store,
    onDidMutate: (() -> Void)? = nil,
    onMessage: ((String, Bool) -> Void)? = nil
  ) {
    self.scopedStore = store
    self.onDidMutate = onDidMutate
    self.onMessage = onMessage
  }

  private var activeManager: GlobalTagManager {
    if let manager { return manager }
    let fallback = GlobalTagManager(tabStores: tabStores, syncBus: syncBus)
    fallback.configure(
      contextID: appState.connectionContextID.uuidString,
      client: appState.apiClient,
      baseURL: appState.currentProfile?.baseURL,
      profileID: appState.currentProfile?.id,
      supportsTags: appState.environment?.supportsTags ?? false,
      includeShares: appState.environment?.supportsShare ?? true
    )
    return fallback
  }

  private var supportsTags: Bool {
    manager?.supportsTags ?? (appState.environment?.supportsTags ?? false)
  }

  private var includeShares: Bool {
    appState.environment?.supportsShare ?? true
  }

  private var isSearching: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var summaries: [GlobalTagSummaryItem] {
    activeManager.summaries
  }

  private var visibleSummaries: [GlobalTagSummaryItem] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return summaries }
    return summaries.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
  }

  var body: some View {
    ZStack(alignment: .bottom) {
      NavigationStack {
        ZStack {
          tagListView

          if isWorking {
            workingOverlay
          }
        }
        .navigationTitle(L10n.tr("标签管理"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $inspectedTag) { item in
          if let scopedStore {
            ResourceTagDetailView(
              tag: item.tag,
              store: scopedStore,
              onRenameRequested: { target in
                renamingTag = target
              },
              onDeleteRequested: { target in
                deletingTag = target
              },
              onFilterAndClose: { target in
                scopedStore.selectTagFilter(target)
                dismiss()
              },
              onSaveAssignments: { target, selectedIDs in
                await performAssignmentUpdate(for: target, assignedIDs: selectedIDs)
              }
            )
          }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(L10n.tr("完成")) { dismiss() }
              .disabled(isWorking)
              .accessibilityIdentifier("完成标签管理")
          }
          ToolbarItemGroup(placement: .topBarTrailing) {
            if summaries.count >= 2 {
              Button {
                mergeInitialSource = MergeSheetPresentation(initialSource: nil)
              } label: {
                Image(systemName: "arrow.triangle.merge")
              }
              .disabled(isWorking)
              .accessibilityLabel(L10n.tr("合并标签"))
              .accessibilityIdentifier("合并管理标签")
            }
            if activeManager.hasCustomGlobalOrder {
              Button {
                showsResetOrderConfirm = true
              } label: {
                Image(systemName: "arrow.counterclockwise")
              }
              .disabled(isWorking)
              .accessibilityLabel(L10n.tr("重置排序"))
              .accessibilityIdentifier("恢复默认标签顺序")
            }
            Button {
              showsCreateSheet = true
            } label: {
              Image(systemName: "plus")
            }
            .disabled(isWorking)
            .accessibilityLabel(L10n.tr("新建标签"))
            .accessibilityIdentifier("新建管理标签")
          }
        }
        .sheet(isPresented: $showsCreateSheet) {
          GlobalTagCreateSheet(
            scopeTitle: scopedStore?.tagScope.title,
            existingTags: summaries.map(\.name),
            resources: scopedStore?.tagBindableResources ?? []
          ) { name, assignedIDs in
            await performCreate(name: name, assignedIDs: assignedIDs)
          }
        }
        .sheet(item: $mergeInitialSource) { presentation in
          GlobalTagMergeSheet(
            summaries: summaries,
            initialSource: presentation.initialSource,
            manager: activeManager
          ) { outcome in
            handleMutationOutcome(outcome)
          }
        }
        .sheet(
          isPresented: Binding(
            get: { renamingTag != nil },
            set: { if !$0 { renamingTag = nil } }
          )
        ) {
          if let oldTag = renamingTag {
            GlobalTagRenameSheet(
              oldTag: oldTag,
              existingTags: summaries.map(\.name),
              manager: activeManager
            ) { newTag, outcome in
              if case .succeeded = outcome, inspectedTag?.tag == oldTag {
                inspectedTag = TagNavigationItem(tag: newTag)
              }
              handleMutationOutcome(outcome)
            }
          }
        }
        .sheet(
          isPresented: Binding(
            get: { deletingTag != nil },
            set: { if !$0 { deletingTag = nil } }
          )
        ) {
          if let tag = deletingTag {
            GlobalTagDeleteSheet(
              tag: tag,
              manager: activeManager
            ) { outcome in
              if case .succeeded = outcome, inspectedTag?.tag == tag {
                inspectedTag = nil
              }
              handleMutationOutcome(outcome)
            }
          }
        }
        .sheet(isPresented: $showsResetOrderConfirm) {
          SubStoreConfirmSheet.attentionConfirm(
            title: L10n.tr("重置全局标签排序"),
            headingIcon: "arrow.counterclockwise",
            subject: SubStoreConfirmSheet.Subject(
              icon: "list.bullet",
              name: L10n.tr("全局标签顺序"),
              meta: L10n.tr("%lld 个标签", Int64(summaries.count))
            ),
            reason: L10n.tr("确认清除自定义的全局标签顺序并恢复默认排序吗？"),
            confirmTitle: L10n.tr("确认"),
            confirmIcon: "arrow.counterclockwise"
          ) {
            Task { await performResetOrder() }
          }
        }
      }

      if let banner = inlineBanner {
        feedbackToast(message: banner.message, isSuccess: banner.isSuccess)
          .padding(.horizontal, 16)
          .padding(.bottom, 14)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.large])
    .subStoreSheet(desk: true)
    .task(id: appState.connectionContextID) {
      let instance = manager ?? GlobalTagManager(tabStores: tabStores, syncBus: syncBus)
      instance.configure(
        contextID: appState.connectionContextID.uuidString,
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL,
        profileID: appState.currentProfile?.id,
        supportsTags: appState.environment?.supportsTags ?? false,
        includeShares: includeShares
      )
      manager = instance
      await instance.loadSummaries()
    }
  }

  private func feedbackToast(message: String, isSuccess: Bool) -> some View {
    HStack(spacing: 10) {
      Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        .font(SubStoreTypography.icon(17, .semibold))
        .foregroundStyle(isSuccess ? SubStorePalette.success : SubStorePalette.danger)
      Text(message)
        .font(SubStoreTypography.banner)
        .foregroundStyle(SubStorePalette.ink)
        .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .subStoreGlass(.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
  }

  private var tagListView: some View {
    List {
      if !supportsTags {
        Section {
          HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
              .font(SubStoreTypography.icon(16, .medium))
              .foregroundStyle(SubStorePalette.attention)
              .padding(.top, 2)
            Text(L10n.tr("当前后端版本较低（< 2.46.0），重命名、合并与删除将通过兼容模式逐条同步，暂不支持变更前影响预览。"))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink2)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.vertical, 2)
        }
      }

      if activeManager.isLoadingSummaries && summaries.isEmpty {
        Section {
          HStack(spacing: 10) {
            ProgressView()
            Text(L10n.tr("正在加载全局标签…"))
              .font(SubStoreTypography.body)
              .foregroundStyle(SubStorePalette.ink2)
          }
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.vertical, 16)
        }
      } else if let loadError = activeManager.loadError, summaries.isEmpty {
        Section {
          EmptyStateCard(
            systemImage: "exclamationmark.triangle",
            title: L10n.tr("加载失败"),
            message: loadError,
            tone: .bad,
            actionTitle: L10n.tr("重试"),
            actionSystemImage: "arrow.clockwise"
          ) {
            Task { await activeManager.loadSummaries() }
          }
          .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      } else if summaries.isEmpty {
        Section {
          EmptyStateCard(
            systemImage: "tag",
            title: L10n.tr("暂无标签"),
            message: L10n.tr("为订阅、分享、文件或同步配置添加标签后，可在此统一管理与排序。"),
            tone: .blue,
            actionTitle: L10n.tr("新建标签"),
            actionSystemImage: "plus"
          ) {
            showsCreateSheet = true
          }
          .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      } else if visibleSummaries.isEmpty {
        Section {
          EmptyStateCard(
            systemImage: "magnifyingglass",
            title: L10n.tr("没有匹配的标签"),
            message: L10n.tr("尝试更换搜索关键词，或直接新建一个标签。"),
            tone: .neutral,
            actionTitle: L10n.tr("清空搜索"),
            actionSystemImage: "xmark.circle"
          ) {
            searchText = ""
          }
          .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      } else {
        Section {
          ForEach(visibleSummaries) { item in
            tagRow(item)
              .deleteDisabled(true)
              .moveDisabled(isSearching || isWorking)
          }
          .onMove(perform: handleMove)
        } header: {
          HStack {
            Text(
              isSearching
                ? L10n.tr("匹配标签（%lld）", Int64(visibleSummaries.count))
                : L10n.tr("全部标签（%lld）· 拖动可全局排序", Int64(summaries.count))
            )
            Spacer()
          }
        } footer: {
          Text(
            isSearching
              ? L10n.tr("搜索筛选状态下暂不支持拖拽排序。")
              : L10n.tr("拖动右侧手柄可调整全局标签显示顺序，调整后自动保存并同步至所有模块与归档页。")
          )
        }
      }
    }
    .scrollContentBackground(.hidden)
    .deskGround()
    .environment(\.editMode, $editMode)
    .onChange(of: isSearching) { _, searching in
      editMode = searching ? .inactive : .active
    }
    .scrollDismissesKeyboard(.interactively)
    .searchable(text: $searchText, prompt: L10n.tr("搜索标签"))
    .disabled(isWorking)
  }

  private func tagRow(_ item: GlobalTagSummaryItem) -> some View {
    let badges = moduleBadges(for: item)
    return HStack(spacing: 12) {
      rowPrimaryContent(item: item, badges: badges)

      Menu {
        if let scopedStore {
          Button(L10n.tr("按此标签筛选"), systemImage: "line.3.horizontal.decrease.circle") {
            scopedStore.selectTagFilter(item.name)
            dismiss()
          }
          Button(L10n.tr("管理关联%@", scopedStore.tagScope.title), systemImage: "checklist") {
            inspectedTag = TagNavigationItem(tag: item.name)
          }
          Divider()
        }
        Button(L10n.tr("重命名"), systemImage: "pencil") {
          renamingTag = item.name
        }
        if summaries.count >= 2 {
          Button(L10n.tr("合并标签"), systemImage: "arrow.triangle.merge") {
            mergeInitialSource = MergeSheetPresentation(initialSource: item.name)
          }
        }
        Divider()
        Button(L10n.tr("删除标签"), systemImage: "trash", role: .destructive) {
          deletingTag = item.name
        }
      } label: {
        Image(systemName: "ellipsis.circle")
          .font(SubStoreTypography.icon(18, .regular))
          .foregroundStyle(SubStorePalette.ink2)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(L10n.tr("更多操作 %@", item.name))
      .accessibilityIdentifier("标签操作-\(item.name)")
    }
    .padding(.vertical, 3)
  }

  @ViewBuilder
  private func rowPrimaryContent(
    item: GlobalTagSummaryItem,
    badges: [ModuleCountBadge]
  ) -> some View {
    let content = HStack(alignment: .top, spacing: 10) {
      Image(systemName: "tag.fill")
        .font(SubStoreTypography.icon(15, .medium))
        .foregroundStyle(SubStorePalette.control)
        .frame(width: 22)
        .padding(.top, 2)

      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Text(verbatim: item.name)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)

          Text(L10n.tr("%lld 项", Int64(item.totalCount)))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .monospacedDigit()
        }

        badgeStrip(item: item, badges: badges)
      }
      Spacer(minLength: 4)
    }
    .contentShape(Rectangle())

    if scopedStore != nil {
      Button {
        inspectedTag = TagNavigationItem(tag: item.name)
      } label: {
        content
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("标签行-\(item.name)")
    } else {
      content
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("标签行-\(item.name)")
    }
  }

  private func badgeStrip(
    item: GlobalTagSummaryItem,
    badges: [ModuleCountBadge]
  ) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 5) {
        ForEach(badges) { badge in
          let highlighted = scopedStore?.tagScope == badge.scope
          Text(verbatim: "\(badge.label) \(badge.count)")
            .font(.caption2.weight(highlighted ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(highlighted ? SubStorePalette.control : SubStorePalette.ink2)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
              (highlighted
                ? SubStorePalette.control.opacity(0.14) : SubStorePalette.ink.opacity(0.06)),
              in: Capsule()
            )
        }

        if item.counts.subscriptionTags > 0 {
          Text(L10n.tr("关联订阅 %lld", Int64(item.counts.subscriptionTags)))
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.attention)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(SubStorePalette.attention.opacity(0.14), in: Capsule())
        }

        if badges.isEmpty && item.counts.subscriptionTags == 0 {
          Text(L10n.tr("未使用"))
            .font(.caption2.weight(.medium))
            .foregroundStyle(SubStorePalette.ink3)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(SubStorePalette.ink.opacity(0.06), in: Capsule())
        }
      }
    }
  }

  private func moduleBadges(for item: GlobalTagSummaryItem) -> [ModuleCountBadge] {
    var result: [ModuleCountBadge] = []
    if item.counts.subCol > 0 {
      result.append(
        ModuleCountBadge(
          scope: .subscriptions,
          label: ResourceTagScope.subscriptions.compactBadgeTitle,
          count: item.counts.subCol
        )
      )
    }
    if (includeShares || item.counts.shares > 0) && item.counts.shares > 0 {
      result.append(
        ModuleCountBadge(
          scope: .shares,
          label: ResourceTagScope.shares.compactBadgeTitle,
          count: item.counts.shares
        )
      )
    }
    if item.counts.files > 0 {
      result.append(
        ModuleCountBadge(
          scope: .files,
          label: ResourceTagScope.files.compactBadgeTitle,
          count: item.counts.files
        )
      )
    }
    if item.counts.artifacts > 0 {
      result.append(
        ModuleCountBadge(
          scope: .artifacts,
          label: ResourceTagScope.artifacts.compactBadgeTitle,
          count: item.counts.artifacts
        )
      )
    }
    return result
  }

  private var workingOverlay: some View {
    ZStack {
      Color.black.opacity(0.14)
        .ignoresSafeArea()
      VStack(spacing: 10) {
        ProgressView()
          .controlSize(.regular)
        Text(workingLabel)
          .font(SubStoreTypography.banner)
          .foregroundStyle(SubStorePalette.ink)
      }
      .padding(.horizontal, 22)
      .padding(.vertical, 16)
      .subStoreGlass(.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  private func handleMove(from offsets: IndexSet, to destination: Int) {
    var reordered = summaries.map(\.name)
    reordered.move(fromOffsets: offsets, toOffset: destination)
    Task {
      let outcome = await activeManager.reorderGlobalTags(reordered)
      handleMutationOutcome(outcome, notifyParentMutation: false)
    }
  }

  private func performResetOrder() async {
    workingLabel = L10n.tr("正在重置标签顺序…")
    isWorking = true
    defer { isWorking = false }
    let outcome = await activeManager.resetGlobalOrder()
    handleMutationOutcome(outcome, notifyParentMutation: false)
  }

  private func performCreate(name: String, assignedIDs: Set<String>) async -> Bool {
    inlineBanner = nil
    workingLabel = assignedIDs.isEmpty ? L10n.tr("正在创建标签…") : L10n.tr("正在创建标签并关联条目…")
    isWorking = true
    defer { isWorking = false }

    if assignedIDs.isEmpty {
      let outcome = await activeManager.createTag(name)
      handleMutationOutcome(outcome, notifyParentMutation: false)
      if case .succeeded = outcome {
        showsCreateSheet = false
        return true
      }
      return false
    }

    guard let scopedStore else {
      showsCreateSheet = false
      return true
    }
    let result = await scopedStore.createTag(name, assigningTo: assignedIDs)
    if result.succeededCount > 0 {
      onDidMutate?()
      await activeManager.loadSummaries()
    }
    if result.isSuccess {
      showsCreateSheet = false
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
    return result.isSuccess
  }

  private func performAssignmentUpdate(for tag: String, assignedIDs: Set<String>) async -> Bool {
    guard let scopedStore else { return false }
    inlineBanner = nil
    workingLabel = L10n.tr("正在同步关联条目…")
    isWorking = true
    defer { isWorking = false }

    let result = await scopedStore.updateTagAssignments(for: tag, assignedResourceIDs: assignedIDs)
    if result.succeededCount > 0 {
      onDidMutate?()
      await activeManager.loadSummaries()
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
    return result.isSuccess
  }

  private func handleMutationOutcome(
    _ outcome: GlobalTagManager.MutationOutcome,
    notifyParentMutation: Bool = true
  ) {
    switch outcome {
    case .succeeded(let message, let updatedCount, let refreshWarning):
      if notifyParentMutation && updatedCount > 0 {
        onDidMutate?()
      }
      if let refreshWarning {
        showBanner(refreshWarning, isSuccess: false)
        onMessage?(refreshWarning, false)
      } else {
        showBanner(message, isSuccess: true)
        onMessage?(message, true)
      }
    case .impactChanged(let message):
      showBanner(message, isSuccess: false)
      onMessage?(message, false)
    case .failed(let message):
      showBanner(message, isSuccess: false)
      onMessage?(message, false)
    }
  }

  private func showBanner(_ message: String, isSuccess: Bool) {
    bannerDismissTask?.cancel()
    withAnimation(.snappy) {
      inlineBanner = (message, isSuccess)
    }
    guard isSuccess else { return }
    bannerDismissTask = Task {
      try? await Task.sleep(for: .seconds(2.8))
      guard !Task.isCancelled else { return }
      withAnimation(.snappy) {
        inlineBanner = nil
      }
    }
  }
}

private struct ModuleCountBadge: Identifiable {
  let scope: ResourceTagScope
  let label: String
  let count: Int
  var id: ResourceTagScope { scope }
}

private struct TagNavigationItem: Identifiable, Hashable {
  let tag: String
  var id: String { tag }
}

private struct MergeSheetPresentation: Identifiable {
  let id = UUID()
  let initialSource: String?
}

// MARK: - 影响预览卡片（对齐前端 TagImpactPreview.vue）

private struct TagImpactPreviewSection: View {
  let supportsTags: Bool
  let isDeleting: Bool
  let impact: TagMutationImpact?
  let isLoading: Bool
  let failed: Bool
  let impactChangedMessage: String?
  let legacyEstimate: (itemsCount: Int, subTagRefCount: Int)?
  let onRetry: () -> Void

  var body: some View {
    Section {
      if let impactChangedMessage {
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(SubStorePalette.attention)
          Text(impactChangedMessage)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.attention)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      if supportsTags {
        if isLoading {
          HStack(spacing: 10) {
            ProgressView()
              .controlSize(.small)
            Text(L10n.tr("正在获取影响范围…"))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink2)
          }
        } else if failed {
          HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
              .foregroundStyle(SubStorePalette.danger)
            Text(L10n.tr("无法获取影响范围，请重试。"))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.danger)
            Spacer()
            Button(L10n.tr("重试"), action: onRetry)
              .font(SubStoreTypography.facts.weight(.semibold))
          }
        } else if let impact {
          impactSummaryRow(impact)

          if !impact.collections.isEmpty {
            collectionMembershipWarning(impact.collections)
          }

          ForEach(impact.groupedItems, id: \.scope) { group in
            TagImpactScopeDisclosure(
              scope: group.scope,
              names: group.names,
              initiallyExpanded: impact.items.count <= 8
            )
          }
        } else {
          Text(L10n.tr("输入有效变更后将自动预览影响范围。"))
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
        }
      } else if let legacyEstimate {
        VStack(alignment: .leading, spacing: 4) {
          Text(
            legacySummaryText(
              itemsCount: legacyEstimate.itemsCount,
              subTagRefCount: legacyEstimate.subTagRefCount
            )
          )
          .font(SubStoreTypography.facts)
          .foregroundStyle(isDeleting ? SubStorePalette.danger : SubStorePalette.ink2)

          Text(L10n.tr("兼容模式将逐条更新已加载模块中的匹配资源。"))
            .font(.caption2)
            .foregroundStyle(SubStorePalette.ink3)
        }
      }
    } header: {
      Text(L10n.tr("影响预览"))
    }
  }

  private func impactSummaryRow(_ impact: TagMutationImpact) -> some View {
    let baseText =
      isDeleting
      ? L10n.tr("预计将从 %lld 个条目中移除该标签", Int64(impact.items.count))
      : L10n.tr("预计将更新 %lld 个条目", Int64(impact.items.count))
    let refCount = impact.subscriptionTagRefCount
    let fullText =
      refCount > 0
      ? baseText + L10n.tr("（含 %lld 个组合订阅的关联订阅标签）", Int64(refCount))
      : baseText
    return Text(fullText)
      .font(SubStoreTypography.facts.weight(.medium))
      .foregroundStyle(isDeleting ? SubStorePalette.danger : SubStorePalette.ink)
  }

  private func legacySummaryText(itemsCount: Int, subTagRefCount: Int) -> String {
    let baseText =
      isDeleting
      ? L10n.tr("预计将从 %lld 个条目中移除该标签", Int64(itemsCount))
      : L10n.tr("预计将更新 %lld 个条目", Int64(itemsCount))
    if subTagRefCount > 0 {
      return baseText + L10n.tr("（含 %lld 个组合订阅的关联订阅标签）", Int64(subTagRefCount))
    }
    return baseText
  }

  private func collectionMembershipWarning(_ collections: [TagCollectionImpact]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(L10n.tr("以下组合订阅的成员将变化"), systemImage: "exclamationmark.triangle.fill")
        .font(SubStoreTypography.facts.weight(.semibold))
        .foregroundStyle(SubStorePalette.danger)

      ForEach(collections) { col in
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: col.name)
            .font(SubStoreTypography.facts.weight(.semibold))
            .foregroundStyle(SubStorePalette.ink)

          if !col.added.isEmpty {
            Text(L10n.tr("新增订阅 %@", col.added.joined(separator: ", ")))
              .font(.caption)
              .foregroundStyle(SubStorePalette.success)
          }
          if !col.removed.isEmpty {
            Text(L10n.tr("移除订阅 %@", col.removed.joined(separator: ", ")))
              .font(.caption)
              .foregroundStyle(SubStorePalette.danger)
          }
          if !col.shares.isEmpty {
            Text(
              L10n.tr(
                "同时影响 %lld 个分享（%@）",
                Int64(col.shares.count),
                col.shares.joined(separator: ", ")
              )
            )
            .font(.caption)
            .foregroundStyle(SubStorePalette.attention)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SubStorePalette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
      }
    }
    .padding(.vertical, 2)
  }
}

private struct TagImpactScopeDisclosure: View {
  let scope: BackendTagScope
  let names: [String]
  @State private var isExpanded: Bool

  init(scope: BackendTagScope, names: [String], initiallyExpanded: Bool) {
    self.scope = scope
    self.names = names
    _isExpanded = State(initialValue: initiallyExpanded)
  }

  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      ForEach(Array(names.enumerated()), id: \.offset) { _, name in
        Text(verbatim: name)
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 1)
      }
    } label: {
      HStack {
        Text(verbatim: scope.displayTitle)
          .font(SubStoreTypography.facts.weight(.medium))
          .foregroundStyle(SubStorePalette.ink)
        Text(verbatim: "(\(names.count))")
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .monospacedDigit()
      }
    }
  }
}

// MARK: - 新建标签弹窗

private struct GlobalTagCreateSheet: View {
  @Environment(\.dismiss) private var dismiss

  let scopeTitle: String?
  let resources: [ResourceTagBindableResource]
  let onSubmit: @MainActor (String, Set<String>) async -> Bool

  @State private var initialExistingTags: [String]
  @State private var name = ""
  @State private var resourceSearch = ""
  @State private var selectedResourceIDs = Set<String>()
  @State private var isSubmitting = false
  @State private var didComplete = false

  init(
    scopeTitle: String?,
    existingTags: [String],
    resources: [ResourceTagBindableResource],
    onSubmit: @MainActor @escaping (String, Set<String>) async -> Bool
  ) {
    self.scopeTitle = scopeTitle
    self.resources = resources
    self.onSubmit = onSubmit
    _initialExistingTags = State(initialValue: existingTags)
  }

  private var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var normalizedName: String? {
    ResourceTags.normalizeSingle(name)
  }

  private var hasCommaError: Bool {
    trimmedName.contains(",")
  }

  private var isDuplicate: Bool {
    guard !isSubmitting, !didComplete, let normalizedName else { return false }
    return initialExistingTags.contains(normalizedName)
  }

  private var canSubmit: Bool {
    guard normalizedName != nil, !isSubmitting, !didComplete else { return false }
    if isDuplicate {
      return !selectedResourceIDs.isEmpty
    }
    return true
  }

  private var filteredResources: [ResourceTagBindableResource] {
    let keyword = resourceSearch.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return resources }
    return resources.filter {
      $0.title.localizedCaseInsensitiveContains(keyword)
        || ($0.subtitle?.localizedCaseInsensitiveContains(keyword) ?? false)
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          TextField(L10n.tr("输入标签名称"), text: $name)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .disabled(isSubmitting || didComplete)
            .onSubmit {
              if canSubmit { submit() }
            }
            .accessibilityIdentifier("新建标签名称输入框")
        } header: {
          Text(L10n.tr("标签名称"))
        } footer: {
          if isSubmitting || didComplete {
            Text(didComplete ? L10n.tr("创建成功，正在关闭…") : L10n.tr("正在创建标签…"))
              .foregroundStyle(SubStorePalette.ink2)
          } else if hasCommaError {
            Text(L10n.tr("标签名称不能包含英文逗号"))
              .foregroundStyle(SubStorePalette.danger)
          } else if isDuplicate {
            Text(
              resources.isEmpty
                ? L10n.tr("该标签已存在")
                : L10n.tr("该标签已存在；若下方勾选了条目，将直接为其追加该标签。")
            )
            .foregroundStyle(resources.isEmpty ? SubStorePalette.danger : SubStorePalette.attention)
          } else {
            Text(L10n.tr("最多 %lld 个字符，不能包含逗号；创建后将自动同步至全局标签列表。", Int64(ResourceTags.maxLength)))
          }
        }

        if let scopeTitle, !resources.isEmpty {
          Section {
            if resources.count > 6 {
              SubStoreSearchField(L10n.tr("搜索%@", scopeTitle), text: $resourceSearch, desk: true)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowBackground(Color.clear)
            }
            ForEach(filteredResources) { resource in
              Button {
                toggleSelection(resource.id)
              } label: {
                HStack(spacing: 10) {
                  Image(
                    systemName: selectedResourceIDs.contains(resource.id)
                      ? "checkmark.circle.fill" : "circle"
                  )
                  .foregroundStyle(
                    selectedResourceIDs.contains(resource.id)
                      ? SubStorePalette.control : SubStorePalette.faint
                  )
                  .font(SubStoreTypography.icon(19, .medium))

                  Image(systemName: resource.systemImage)
                    .font(SubStoreTypography.icon(14, .medium))
                    .foregroundStyle(SubStorePalette.ink2)
                    .frame(width: 20)

                  VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: resource.title)
                      .font(SubStoreTypography.body)
                      .foregroundStyle(SubStorePalette.ink)
                      .lineLimit(1)
                    if let subtitle = resource.subtitle, !subtitle.isEmpty {
                      Text(verbatim: subtitle)
                        .font(SubStoreTypography.facts)
                        .foregroundStyle(SubStorePalette.ink2)
                    }
                  }
                  Spacer()
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          } header: {
            HStack {
              Text(L10n.tr("同时关联%@（可选，已选 %lld）", scopeTitle, Int64(selectedResourceIDs.count)))
              Spacer()
              if !filteredResources.isEmpty {
                Button(allFilteredSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
                  toggleSelectAllFiltered()
                }
                .font(SubStoreTypography.facts)
              }
            }
          }
        }
      }
      .scrollContentBackground(.hidden)
      .deskGround()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(L10n.tr("新建标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
            .disabled(isSubmitting || didComplete)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(isDuplicate ? L10n.tr("应用") : L10n.tr("创建")) {
            submit()
          }
          .fontWeight(.semibold)
          .disabled(!canSubmit)
          .accessibilityIdentifier("确认新建标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents(resources.isEmpty ? [.medium] : [.medium, .large])
    .subStoreSheet(desk: true)
  }

  private var allFilteredSelected: Bool {
    let ids = Set(filteredResources.map(\.id))
    return !ids.isEmpty && ids.isSubset(of: selectedResourceIDs)
  }

  private func toggleSelection(_ id: String) {
    if selectedResourceIDs.contains(id) {
      selectedResourceIDs.remove(id)
    } else {
      selectedResourceIDs.insert(id)
    }
  }

  private func toggleSelectAllFiltered() {
    let ids = Set(filteredResources.map(\.id))
    if ids.isSubset(of: selectedResourceIDs) {
      selectedResourceIDs.subtract(ids)
    } else {
      selectedResourceIDs.formUnion(ids)
    }
  }

  private func submit() {
    guard let normalizedName, canSubmit else { return }
    isSubmitting = true
    Task {
      let ok = await onSubmit(normalizedName, selectedResourceIDs)
      if ok {
        didComplete = true
        dismiss()
      } else {
        isSubmitting = false
      }
    }
  }
}

// MARK: - 重命名标签弹窗（接入防抖影响预览与 TAG_IMPACT_CHANGED 自动刷新）

private struct GlobalTagRenameSheet: View {
  @Environment(\.dismiss) private var dismiss

  let oldTag: String
  let existingTags: [String]
  let manager: GlobalTagManager
  let onCompleted: @MainActor (String, GlobalTagManager.MutationOutcome) -> Void

  @State private var newName: String
  @State private var impact: TagMutationImpact?
  @State private var previewLoading = false
  @State private var previewFailed = false
  @State private var previewRetry = 0
  @State private var impactChangedMessage: String?
  @State private var isSubmitting = false

  init(
    oldTag: String,
    existingTags: [String],
    manager: GlobalTagManager,
    onCompleted: @MainActor @escaping (String, GlobalTagManager.MutationOutcome) -> Void
  ) {
    self.oldTag = oldTag
    self.existingTags = existingTags
    self.manager = manager
    self.onCompleted = onCompleted
    _newName = State(initialValue: oldTag)
  }

  private var trimmedNewName: String {
    newName.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var hasCommaError: Bool {
    trimmedNewName.contains(",")
  }

  private var normalizedNewName: String? {
    guard let value = ResourceTags.normalizeSingle(newName), value != oldTag else {
      return nil
    }
    return value
  }

  private var willMergeIntoExisting: Bool {
    guard !isSubmitting, let normalizedNewName else { return false }
    return existingTags.contains(normalizedNewName)
  }

  private var currentMutation: TagMutation? {
    guard let target = normalizedNewName else { return nil }
    return .rename(from: oldTag, to: target)
  }

  private var previewKey: String {
    "\(normalizedNewName ?? "")|\(previewRetry)"
  }

  private var canConfirm: Bool {
    guard currentMutation != nil, !isSubmitting else { return false }
    if manager.supportsTags {
      return impact != nil && !previewLoading
    }
    return true
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack {
            Text(L10n.tr("原标签"))
              .foregroundStyle(SubStorePalette.ink2)
            Spacer()
            Text(verbatim: oldTag)
              .font(SubStoreTypography.rowTitle)
              .foregroundStyle(SubStorePalette.ink)
          }

          TextField(L10n.tr("请输入新的标签名称"), text: $newName)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .disabled(isSubmitting)
            .onSubmit {
              if canConfirm { submit() }
            }
            .accessibilityIdentifier("重命名标签输入框")
        } header: {
          Text(L10n.tr("新标签名称"))
        } footer: {
          if hasCommaError {
            Text(L10n.tr("标签名称不能包含英文逗号"))
              .foregroundStyle(SubStorePalette.danger)
          } else if willMergeIntoExisting {
            Text(L10n.tr("目标标签已存在，保存后将自动合并并去重。"))
              .foregroundStyle(SubStorePalette.attention)
          }
        }

        TagImpactPreviewSection(
          supportsTags: manager.supportsTags,
          isDeleting: false,
          impact: impact,
          isLoading: previewLoading,
          failed: previewFailed,
          impactChangedMessage: impactChangedMessage,
          legacyEstimate: currentMutation.map { manager.legacyEstimatedImpact(for: $0) }
        ) {
          previewRetry += 1
        }
      }
      .deskForm()
      .navigationTitle(willMergeIntoExisting ? L10n.tr("合并标签") : L10n.tr("重命名标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
            .disabled(isSubmitting)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(willMergeIntoExisting ? L10n.tr("确认合并") : L10n.tr("确认")) {
            submit()
          }
          .fontWeight(.semibold)
          .disabled(!canConfirm)
          .accessibilityIdentifier("确认重命名标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.medium, .large])
    .subStoreSheet(desk: true)
    .task(id: previewKey) {
      await loadPreview()
    }
  }

  private func loadPreview() async {
    impact = nil
    previewFailed = false
    guard manager.supportsTags, let mutation = currentMutation else {
      previewLoading = false
      return
    }
    previewLoading = true
    do {
      try await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      impact = try await manager.preview(mutation)
      previewLoading = false
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      previewFailed = true
      previewLoading = false
    }
  }

  private func submit() {
    guard let target = normalizedNewName, let mutation = currentMutation, canConfirm else { return }
    isSubmitting = true
    impactChangedMessage = nil
    Task {
      let outcome = await manager.submitMutation(mutation, expectedImpact: impact)
      isSubmitting = false
      switch outcome {
      case .succeeded:
        onCompleted(target, outcome)
        dismiss()
      case .impactChanged(let message):
        impactChangedMessage = message
        previewRetry += 1
      case .failed:
        onCompleted(target, outcome)
      }
    }
  }
}

// MARK: - 独立「合并标签」多选弹窗（接入防抖影响预览与 TAG_IMPACT_CHANGED 自动刷新）

private struct GlobalTagMergeSheet: View {
  @Environment(\.dismiss) private var dismiss

  let summaries: [GlobalTagSummaryItem]
  let manager: GlobalTagManager
  let onCompleted: @MainActor (GlobalTagManager.MutationOutcome) -> Void

  @State private var selectedSources: [String]
  @State private var targetName: String
  @State private var impact: TagMutationImpact?
  @State private var previewLoading = false
  @State private var previewFailed = false
  @State private var previewRetry = 0
  @State private var impactChangedMessage: String?
  @State private var isSubmitting = false

  init(
    summaries: [GlobalTagSummaryItem],
    initialSource: String?,
    manager: GlobalTagManager,
    onCompleted: @MainActor @escaping (GlobalTagManager.MutationOutcome) -> Void
  ) {
    self.summaries = summaries
    self.manager = manager
    self.onCompleted = onCompleted
    if let initialSource {
      _selectedSources = State(initialValue: [initialSource])
      _targetName = State(initialValue: initialSource)
    } else {
      _selectedSources = State(initialValue: [])
      _targetName = State(initialValue: "")
    }
  }

  private var trimmedTarget: String {
    targetName.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var hasCommaError: Bool {
    trimmedTarget.contains(",")
  }

  private var normalizedTarget: String? {
    ResourceTags.normalizeSingle(targetName)
  }

  private var effectiveSources: [String] {
    guard let normalizedTarget else { return selectedSources }
    return selectedSources.filter { $0 != normalizedTarget }
  }

  private var needsDistinctSourceHint: Bool {
    !selectedSources.isEmpty && !trimmedTarget.isEmpty && !hasCommaError && effectiveSources.isEmpty
  }

  private var currentMutation: TagMutation? {
    guard let target = normalizedTarget, !effectiveSources.isEmpty else { return nil }
    return .merge(sources: effectiveSources, target: target)
  }

  private var previewKey: String {
    "\(effectiveSources.joined(separator: "\u{1F}"))|\(normalizedTarget ?? "")|\(previewRetry)"
  }

  private var canConfirm: Bool {
    guard currentMutation != nil, !isSubmitting else { return false }
    if manager.supportsTags {
      return impact != nil && !previewLoading
    }
    return true
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(summaries) { item in
            let isSelected = selectedSources.contains(item.name)
            Button {
              toggleSource(item.name)
            } label: {
              HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                  .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
                  .font(SubStoreTypography.icon(19, .medium))
                Text(verbatim: item.name)
                  .font(SubStoreTypography.body)
                  .foregroundStyle(SubStorePalette.ink)
                  .lineLimit(1)
                Spacer()
                Text(L10n.tr("%lld 项", Int64(item.totalCount)))
                  .font(SubStoreTypography.facts)
                  .foregroundStyle(SubStorePalette.ink3)
                  .monospacedDigit()
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
            .accessibilityIdentifier("合并源标签-\(item.name)")
          }
        } header: {
          Text(L10n.tr("选择要合并的标签（已选 %lld）", Int64(selectedSources.count)))
        }

        Section {
          TextField(L10n.tr("输入或从上方点选目标标签名称"), text: $targetName)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .disabled(isSubmitting)
            .accessibilityIdentifier("合并目标标签输入框")

          if !selectedSources.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
              Text(L10n.tr("快捷选择目标："))
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink3)
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                  ForEach(selectedSources, id: \.self) { name in
                    let isTarget = trimmedTarget == name
                    Button {
                      targetName = name
                    } label: {
                      Text(verbatim: name)
                        .font(SubStoreTypography.facts.weight(isTarget ? .semibold : .regular))
                        .foregroundStyle(isTarget ? Color.white : SubStorePalette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                          isTarget ? SubStorePalette.control : SubStorePalette.ink.opacity(0.08),
                          in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                  }
                }
              }
            }
          }
        } header: {
          Text(L10n.tr("合并后的目标标签"))
        } footer: {
          if hasCommaError {
            Text(L10n.tr("标签名称不能包含英文逗号"))
              .foregroundStyle(SubStorePalette.danger)
          } else if needsDistinctSourceHint {
            Text(L10n.tr("请至少选择一个与目标标签不同的待合并标签"))
              .foregroundStyle(SubStorePalette.attention)
          }
        }

        TagImpactPreviewSection(
          supportsTags: manager.supportsTags,
          isDeleting: false,
          impact: impact,
          isLoading: previewLoading,
          failed: previewFailed,
          impactChangedMessage: impactChangedMessage,
          legacyEstimate: currentMutation.map { manager.legacyEstimatedImpact(for: $0) }
        ) {
          previewRetry += 1
        }
      }
      .deskForm()
      .navigationTitle(L10n.tr("合并标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
            .disabled(isSubmitting)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("确认合并")) {
            submit()
          }
          .fontWeight(.semibold)
          .disabled(!canConfirm)
          .accessibilityIdentifier("确认合并标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.large])
    .subStoreSheet(desk: true)
    .task(id: previewKey) {
      await loadPreview()
    }
  }

  private func toggleSource(_ name: String) {
    if let index = selectedSources.firstIndex(of: name) {
      selectedSources.remove(at: index)
    } else {
      selectedSources.append(name)
      if trimmedTarget.isEmpty {
        targetName = name
      }
    }
  }

  private func loadPreview() async {
    impact = nil
    previewFailed = false
    guard manager.supportsTags, let mutation = currentMutation else {
      previewLoading = false
      return
    }
    previewLoading = true
    do {
      try await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      impact = try await manager.preview(mutation)
      previewLoading = false
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      previewFailed = true
      previewLoading = false
    }
  }

  private func submit() {
    guard let mutation = currentMutation, canConfirm else { return }
    isSubmitting = true
    impactChangedMessage = nil
    Task {
      let outcome = await manager.submitMutation(mutation, expectedImpact: impact)
      isSubmitting = false
      switch outcome {
      case .succeeded:
        onCompleted(outcome)
        dismiss()
      case .impactChanged(let message):
        impactChangedMessage = message
        previewRetry += 1
      case .failed:
        onCompleted(outcome)
      }
    }
  }
}

// MARK: - 删除标签弹窗（接入防抖影响预览与 TAG_IMPACT_CHANGED 自动刷新）

private struct GlobalTagDeleteSheet: View {
  @Environment(\.dismiss) private var dismiss

  let tag: String
  let manager: GlobalTagManager
  let onCompleted: @MainActor (GlobalTagManager.MutationOutcome) -> Void

  @State private var impact: TagMutationImpact?
  @State private var previewLoading = false
  @State private var previewFailed = false
  @State private var previewRetry = 0
  @State private var impactChangedMessage: String?
  @State private var isSubmitting = false

  private var mutation: TagMutation {
    .delete(tags: [tag])
  }

  private var canConfirm: Bool {
    guard !isSubmitting else { return false }
    if manager.supportsTags {
      return impact != nil && !previewLoading
    }
    return true
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 10) {
            Image(systemName: "tag.slash.fill")
              .foregroundStyle(SubStorePalette.danger)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: tag)
                .font(SubStoreTypography.rowTitle)
                .foregroundStyle(SubStorePalette.ink)
              Text(L10n.tr("资源条目本身不会被删除，仅移除此标签。"))
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink2)
            }
          }
        } header: {
          Text(L10n.tr("待删除标签"))
        }

        TagImpactPreviewSection(
          supportsTags: manager.supportsTags,
          isDeleting: true,
          impact: impact,
          isLoading: previewLoading,
          failed: previewFailed,
          impactChangedMessage: impactChangedMessage,
          legacyEstimate: manager.legacyEstimatedImpact(for: mutation)
        ) {
          previewRetry += 1
        }
      }
      .deskForm()
      .navigationTitle(L10n.tr("删除标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
            .disabled(isSubmitting)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("确认删除"), role: .destructive) {
            submit()
          }
          .fontWeight(.semibold)
          .foregroundStyle(canConfirm ? SubStorePalette.danger : SubStorePalette.ink3)
          .disabled(!canConfirm)
          .accessibilityIdentifier("确认删除标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.medium, .large])
    .subStoreSheet(desk: true)
    .task(id: previewRetry) {
      await loadPreview()
    }
  }

  private func loadPreview() async {
    impact = nil
    previewFailed = false
    guard manager.supportsTags else {
      previewLoading = false
      return
    }
    previewLoading = true
    do {
      try await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      impact = try await manager.preview(mutation)
      previewLoading = false
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      previewFailed = true
      previewLoading = false
    }
  }

  private func submit() {
    guard canConfirm else { return }
    isSubmitting = true
    impactChangedMessage = nil
    Task {
      let outcome = await manager.submitMutation(mutation, expectedImpact: impact)
      isSubmitting = false
      switch outcome {
      case .succeeded:
        onCompleted(outcome)
        dismiss()
      case .impactChanged(let message):
        impactChangedMessage = message
        previewRetry += 1
      case .failed:
        onCompleted(outcome)
      }
    }
  }
}

// MARK: - 模块标签详情与关联资源批量绑定页

private struct ResourceTagDetailView: View {
  let tag: String
  let store: any ResourceTagManageable
  let onRenameRequested: (String) -> Void
  let onDeleteRequested: (String) -> Void
  let onFilterAndClose: (String) -> Void
  let onSaveAssignments: @MainActor (String, Set<String>) async -> Bool

  @State private var searchText = ""
  @State private var selectedIDs: Set<String>
  @State private var initialIDs: Set<String>
  @State private var isSaving = false

  init(
    tag: String,
    store: any ResourceTagManageable,
    onRenameRequested: @escaping (String) -> Void,
    onDeleteRequested: @escaping (String) -> Void,
    onFilterAndClose: @escaping (String) -> Void,
    onSaveAssignments: @MainActor @escaping (String, Set<String>) async -> Bool
  ) {
    self.tag = tag
    self.store = store
    self.onRenameRequested = onRenameRequested
    self.onDeleteRequested = onDeleteRequested
    self.onFilterAndClose = onFilterAndClose
    self.onSaveAssignments = onSaveAssignments
    let ids = Set(store.tagBindableResources.filter { $0.tags.contains(tag) }.map(\.id))
    _selectedIDs = State(initialValue: ids)
    _initialIDs = State(initialValue: ids)
  }

  private var resources: [ResourceTagBindableResource] {
    store.tagBindableResources
  }

  private var filteredResources: [ResourceTagBindableResource] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return resources }
    return resources.filter {
      $0.title.localizedCaseInsensitiveContains(keyword)
        || ($0.subtitle?.localizedCaseInsensitiveContains(keyword) ?? false)
    }
  }

  private var hasChanges: Bool {
    selectedIDs != initialIDs
  }

  private var allFilteredSelected: Bool {
    let ids = Set(filteredResources.map(\.id))
    return !ids.isEmpty && ids.isSubset(of: selectedIDs)
  }

  var body: some View {
    List {
      Section {
        Button {
          onFilterAndClose(tag)
        } label: {
          Label(
            L10n.tr("按此标签筛选%@列表", store.tagScope.title),
            systemImage: "line.3.horizontal.decrease.circle")
        }
        Button {
          onRenameRequested(tag)
        } label: {
          Label(L10n.tr("重命名或合并标签"), systemImage: "pencil")
        }
        Button(role: .destructive) {
          onDeleteRequested(tag)
        } label: {
          Label(L10n.tr("删除此标签"), systemImage: "trash")
        }
      } header: {
        Text(L10n.tr("快捷操作"))
      }

      if resources.isEmpty {
        Section {
          Text(L10n.tr("当前没有可关联的%@", store.tagScope.title))
            .foregroundStyle(.secondary)
        }
      } else {
        Section {
          ForEach(filteredResources) { resource in
            Button {
              toggleSelection(resource.id)
            } label: {
              HStack(spacing: 10) {
                Image(
                  systemName: selectedIDs.contains(resource.id)
                    ? "checkmark.circle.fill" : "circle"
                )
                .foregroundStyle(
                  selectedIDs.contains(resource.id)
                    ? SubStorePalette.control : SubStorePalette.faint
                )
                .font(SubStoreTypography.icon(19, .medium))

                Image(systemName: resource.systemImage)
                  .font(SubStoreTypography.icon(14, .medium))
                  .foregroundStyle(SubStorePalette.ink2)
                  .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: resource.title)
                    .font(SubStoreTypography.body)
                    .foregroundStyle(SubStorePalette.ink)
                    .lineLimit(1)
                  if let subtitle = resource.subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                      .font(SubStoreTypography.facts)
                      .foregroundStyle(SubStorePalette.ink2)
                  }
                }
                Spacer()
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
          }
        } header: {
          HStack {
            Text(
              L10n.tr(
                "关联%@（已选 %lld / %lld）", store.tagScope.title, Int64(selectedIDs.count),
                Int64(resources.count)))
            Spacer()
            if !filteredResources.isEmpty {
              Button(allFilteredSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
                toggleSelectAllFiltered()
              }
              .font(SubStoreTypography.facts)
              .disabled(isSaving)
            }
          }
        }
      }
    }
    .scrollContentBackground(.hidden)
    .deskGround()
    .scrollDismissesKeyboard(.interactively)
    .searchable(text: $searchText, prompt: L10n.tr("搜索%@", store.tagScope.title))
    .navigationTitle(tag)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(L10n.tr("保存关联")) {
          save()
        }
        .fontWeight(.semibold)
        .disabled(!hasChanges || isSaving)
        .accessibilityIdentifier("保存标签关联")
      }
    }
    .onChange(of: store.tagBindableResources) { _, latest in
      let synced = Set(latest.filter { $0.tags.contains(tag) }.map(\.id))
      if !hasChanges {
        selectedIDs = synced
      }
      initialIDs = synced
    }
  }

  private func toggleSelection(_ id: String) {
    if selectedIDs.contains(id) {
      selectedIDs.remove(id)
    } else {
      selectedIDs.insert(id)
    }
  }

  private func toggleSelectAllFiltered() {
    let ids = Set(filteredResources.map(\.id))
    if ids.isSubset(of: selectedIDs) {
      selectedIDs.subtract(ids)
    } else {
      selectedIDs.formUnion(ids)
    }
  }

  private func save() {
    guard hasChanges, !isSaving else { return }
    isSaving = true
    Task {
      let ok = await onSaveAssignments(tag, selectedIDs)
      isSaving = false
      if ok {
        initialIDs = selectedIDs
      }
    }
  }
}
