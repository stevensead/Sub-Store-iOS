import SwiftUI
import UIKit

/// 统一资源标签管理弹窗（覆盖订阅、文件、同步产物、分享四模块）：
/// - 列表内直接拖拽调整标签栏顺序，并持久化到本地；支持一键恢复默认顺序
/// - 支持全局新建标签（可本地保留，也可一步批量关联资源）
/// - 支持点击任意标签查看并批量勾选关联条目、快速筛选列表
/// - 支持全局重命名（含合并到已有标签）与全局删除（自动批量同步后端所有关联资源）
struct ResourceTagManagementSheet<Store: ResourceTagManageable>: View {
  @Environment(\.dismiss) private var dismiss

  let store: Store
  let onDidMutate: (() -> Void)?
  let onMessage: ((String, Bool) -> Void)?

  @State private var searchText = ""
  @State private var isWorking = false
  @State private var workingLabel = L10n.tr("正在同步标签…")
  @State private var inlineBanner: (message: String, isSuccess: Bool)?
  @State private var bannerDismissTask: Task<Void, Never>?
  @State private var showsCreateSheet = false
  @State private var renamingTag: String?
  @State private var deletingTag: String?
  @State private var inspectedTag: TagNavigationItem?
  @State private var editMode = EditMode.active

  init(
    store: Store,
    onDidMutate: (() -> Void)? = nil,
    onMessage: ((String, Bool) -> Void)? = nil
  ) {
    self.store = store
    self.onDidMutate = onDidMutate
    self.onMessage = onMessage
  }

  private var isSearching: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var visibleTags: [String] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return store.tags }
    return store.tags.filter { $0.localizedCaseInsensitiveContains(keyword) }
  }

  private var resources: [ResourceTagBindableResource] {
    store.tagBindableResources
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
        .navigationTitle(L10n.tr("管理%@标签", store.tagScope.title))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $inspectedTag) { item in
          ResourceTagDetailView(
            tag: item.tag,
            store: store,
            onRenameRequested: { target in
              renamingTag = target
            },
            onDeleteRequested: { target in
              deletingTag = target
            },
            onFilterAndClose: { target in
              store.selectTagFilter(target)
              dismiss()
            },
            onSaveAssignments: { target, selectedIDs in
              await performAssignmentUpdate(for: target, assignedIDs: selectedIDs)
            }
          )
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(L10n.tr("完成")) { dismiss() }
              .disabled(isWorking)
              .accessibilityIdentifier("完成标签管理")
          }
          ToolbarItemGroup(placement: .topBarTrailing) {
            if store.hasCustomTagOrder {
              Button {
                withAnimation(.snappy) {
                  store.resetTagOrder()
                }
                showBanner(L10n.tr("已恢复默认标签顺序"), isSuccess: true)
                onMessage?(L10n.tr("已恢复默认标签顺序"), true)
              } label: {
                Image(systemName: "arrow.counterclockwise")
              }
              .disabled(isWorking)
              .accessibilityLabel(L10n.tr("恢复默认顺序"))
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
          ResourceTagCreateSheet(
            scopeTitle: store.tagScope.title,
            existingTags: store.tags,
            resources: resources
          ) { name, assignedIDs in
            await performCreate(name: name, assignedIDs: assignedIDs)
          }
        }
        .sheet(
          isPresented: Binding(
            get: { renamingTag != nil },
            set: { if !$0 { renamingTag = nil } }
          )
        ) {
          if let oldTag = renamingTag {
            ResourceTagRenameSheet(
              oldTag: oldTag,
              existingTags: store.tags,
              affectedCount: directCount(for: oldTag),
              linkedCollectionCount: linkedCollectionCount(for: oldTag)
            ) { newTag in
              await performRename(from: oldTag, to: newTag)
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
            let direct = directCount(for: tag)
            let linked = linkedCollectionCount(for: tag)
            SubStoreConfirmSheet.destructive(
              title: L10n.tr("删除标签"),
              subject: SubStoreConfirmSheet.Subject(
                icon: "tag.slash.fill",
                name: tag,
                meta: deleteSubjectMeta(direct: direct, linked: linked)
              ),
              reason: deleteReason(tag: tag, direct: direct, linked: linked),
              confirmTitle: L10n.tr("确认删除"),
              onConfirm: {
                Task { await performDelete(tag) }
              }
            )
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
      if store.tags.isEmpty {
        Section {
          EmptyStateCard(
            systemImage: "tag",
            title: L10n.tr("还没有%@标签", store.tagScope.title),
            message: L10n.tr("点击右上角「新建」创建标签，可保留在本地随时选用，也可直接批量关联现有%@。", store.tagScope.title),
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
      } else if visibleTags.isEmpty {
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
          ForEach(visibleTags, id: \.self) { tag in
            tagRow(tag)
              .deleteDisabled(true)
              .moveDisabled(isSearching || isWorking)
          }
          .onMove(perform: handleMove)
        } header: {
          HStack {
            Text(
              isSearching
                ? L10n.tr("匹配标签（%lld）", Int64(visibleTags.count)) : L10n.tr("全部标签（%lld）· 拖动可排序", Int64(store.tags.count))
            )
            Spacer()
          }
        } footer: {
          Text(L10n.tr("拖动右侧手柄可自定义顶部标签筛选栏顺序；点击标签可查看并批量管理关联%@。", store.tagScope.title))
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

  private func tagRow(_ tag: String) -> some View {
    let direct = directCount(for: tag)
    let linked = linkedCollectionCount(for: tag)
    return HStack(spacing: 12) {
      Button {
        inspectedTag = TagNavigationItem(tag: tag)
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "tag.fill")
            .font(SubStoreTypography.icon(15, .medium))
            .foregroundStyle(SubStorePalette.control)
            .frame(width: 24)

          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: tag)
              .font(SubStoreTypography.rowTitle)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)

            Text(verbatim: rowSummary(direct: direct, linked: linked))
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink2)
              .monospacedDigit()
          }
          Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("标签行-\(tag)")

      Menu {
        Button(L10n.tr("按此标签筛选"), systemImage: "line.3.horizontal.decrease.circle") {
          store.selectTagFilter(tag)
          dismiss()
        }
        Button(L10n.tr("管理关联%@", store.tagScope.title), systemImage: "checklist") {
          inspectedTag = TagNavigationItem(tag: tag)
        }
        Button(L10n.tr("重命名"), systemImage: "pencil") {
          renamingTag = tag
        }
        Divider()
        Button(L10n.tr("删除标签"), systemImage: "trash", role: .destructive) {
          deletingTag = tag
        }
      } label: {
        Image(systemName: "ellipsis.circle")
          .font(SubStoreTypography.icon(18, .regular))
          .foregroundStyle(SubStorePalette.ink2)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(L10n.tr("更多操作 %@", tag))
      .accessibilityIdentifier("标签操作-\(tag)")
    }
    .padding(.vertical, 2)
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

  private func directCount(for tag: String) -> Int {
    resources.filter { $0.tags.contains(tag) }.count
  }

  private func linkedCollectionCount(for tag: String) -> Int {
    resources.filter { $0.linkedSubscriptionTags.contains(tag) }.count
  }

  private func rowSummary(direct: Int, linked: Int) -> String {
    var parts: [String] = []
    if direct == 0 {
      parts.append(L10n.tr("尚未关联%@", store.tagScope.title))
    } else {
      parts.append(L10n.tr("已关联 %lld 条%@", Int64(direct), store.tagScope.title))
    }
    if linked > 0 {
      parts.append(L10n.tr("%lld 个组合引用", Int64(linked)))
    }
    return parts.joined(separator: " · ")
  }

  private func deleteSubjectMeta(direct: Int, linked: Int) -> String {
    rowSummary(direct: direct, linked: linked)
  }

  private func deleteReason(tag: String, direct: Int, linked: Int) -> String {
    if direct == 0 && linked == 0 {
      return L10n.tr("该标签尚未关联任何条目，删除后仅从本地标签列表移除。")
    }
    if linked > 0 {
      return L10n.tr(
        "将从 %lld 条%@中移除标签「%@」，并从 %lld 个组合订阅的关联订阅标签中移除；资源条目本身不会被删除。",
        Int64(direct),
        store.tagScope.title,
        tag,
        Int64(linked)
      )
    }
    return L10n.tr(
      "将从 %lld 条%@中移除标签「%@」；资源条目本身不会被删除。",
      Int64(direct),
      store.tagScope.title,
      tag
    )
  }

  private func handleMove(from offsets: IndexSet, to destination: Int) {
    store.reorderTags(from: offsets, to: destination)
  }

  private func performCreate(name: String, assignedIDs: Set<String>) async -> Bool {
    inlineBanner = nil
    workingLabel = assignedIDs.isEmpty ? L10n.tr("正在创建标签…") : L10n.tr("正在创建标签并关联条目…")
    isWorking = true
    defer { isWorking = false }

    let result = await store.createTag(name, assigningTo: assignedIDs)
    if result.succeededCount > 0 {
      onDidMutate?()
    }
    if result.isSuccess {
      showsCreateSheet = false
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
    return result.isSuccess
  }

  private func performRename(from oldTag: String, to newTag: String) async -> Bool {
    inlineBanner = nil
    workingLabel = L10n.tr("正在批量重命名标签…")
    isWorking = true
    defer { isWorking = false }

    let result = await store.renameTag(from: oldTag, to: newTag)
    if result.succeededCount > 0 {
      onDidMutate?()
    }
    if result.isSuccess {
      renamingTag = nil
      if inspectedTag?.tag == oldTag {
        inspectedTag = TagNavigationItem(tag: newTag)
      }
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
    return result.isSuccess
  }

  private func performDelete(_ tag: String) async {
    inlineBanner = nil
    workingLabel = L10n.tr("正在删除标签…")
    isWorking = true
    defer { isWorking = false }

    let result = await store.deleteTag(tag)
    if result.succeededCount > 0 {
      onDidMutate?()
    }
    if result.isSuccess && inspectedTag?.tag == tag {
      inspectedTag = nil
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
  }

  private func performAssignmentUpdate(for tag: String, assignedIDs: Set<String>) async -> Bool {
    inlineBanner = nil
    workingLabel = L10n.tr("正在同步关联条目…")
    isWorking = true
    defer { isWorking = false }

    let result = await store.updateTagAssignments(for: tag, assignedResourceIDs: assignedIDs)
    if result.succeededCount > 0 {
      onDidMutate?()
    }
    showBanner(result.message, isSuccess: result.isSuccess)
    onMessage?(result.message, result.isSuccess)
    return result.isSuccess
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

private struct TagNavigationItem: Identifiable, Hashable {
  let tag: String
  var id: String { tag }
}

// MARK: - 新建标签弹窗（支持一步可选绑定资源）

private struct ResourceTagCreateSheet: View {
  @Environment(\.dismiss) private var dismiss

  let scopeTitle: String
  let resources: [ResourceTagBindableResource]
  let onSubmit: @MainActor (String, Set<String>) async -> Bool

  @State private var initialExistingTags: [String]
  @State private var name = ""
  @State private var resourceSearch = ""
  @State private var selectedResourceIDs = Set<String>()
  @State private var isSubmitting = false
  @State private var didComplete = false

  init(
    scopeTitle: String,
    existingTags: [String],
    resources: [ResourceTagBindableResource],
    onSubmit: @MainActor @escaping (String, Set<String>) async -> Bool
  ) {
    self.scopeTitle = scopeTitle
    self.resources = resources
    self.onSubmit = onSubmit
    _initialExistingTags = State(initialValue: existingTags)
  }

  private var normalizedName: String? {
    ResourceTags.normalizeSingle(name)
  }

  private var isDuplicate: Bool {
    guard !isSubmitting, !didComplete, let normalizedName else { return false }
    return initialExistingTags.contains(normalizedName)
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
            .accessibilityIdentifier("新建标签名称输入框")
        } header: {
          Text(L10n.tr("标签名称"))
        } footer: {
          if isSubmitting || didComplete {
            Text(didComplete ? L10n.tr("创建成功，正在关闭…") : L10n.tr("正在创建标签…"))
              .foregroundStyle(SubStorePalette.ink2)
          } else if isDuplicate {
            Text(L10n.tr("该标签已存在；若下方勾选了条目，将直接为其追加该标签。"))
              .foregroundStyle(SubStorePalette.attention)
          } else {
            Text(L10n.tr("最多 %lld 个字符，不能包含逗号；不勾选条目时将作为本地预设标签保存。", Int64(ResourceTags.maxLength)))
          }
        }

        if !resources.isEmpty {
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
          .disabled(normalizedName == nil || isSubmitting || didComplete)
          .accessibilityIdentifier("确认新建标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.medium, .large])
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
    guard let normalizedName, !isSubmitting, !didComplete else { return }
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

// MARK: - 重命名 / 合并标签弹窗

private struct ResourceTagRenameSheet: View {
  @Environment(\.dismiss) private var dismiss

  let oldTag: String
  let onSubmit: @MainActor (String) async -> Bool

  @State private var initialExistingTags: [String]
  @State private var initialAffectedCount: Int
  @State private var initialLinkedCollectionCount: Int
  @State private var newName: String
  @State private var isSubmitting = false
  @State private var didComplete = false

  init(
    oldTag: String,
    existingTags: [String],
    affectedCount: Int,
    linkedCollectionCount: Int,
    onSubmit: @MainActor @escaping (String) async -> Bool
  ) {
    self.oldTag = oldTag
    self.onSubmit = onSubmit
    _initialExistingTags = State(initialValue: existingTags)
    _initialAffectedCount = State(initialValue: affectedCount)
    _initialLinkedCollectionCount = State(initialValue: linkedCollectionCount)
    _newName = State(initialValue: oldTag)
  }

  private var normalizedNewName: String? {
    guard let value = ResourceTags.normalizeSingle(newName), value != oldTag else {
      return nil
    }
    return value
  }

  private var willMergeIntoExisting: Bool {
    guard !isSubmitting, !didComplete, let normalizedNewName else { return false }
    return initialExistingTags.contains(normalizedNewName)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField(L10n.tr("新的标签名称"), text: $newName)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .disabled(isSubmitting || didComplete)
            .onSubmit(submit)
            .accessibilityIdentifier("重命名标签输入框")
        } header: {
          Text("将「\(oldTag)」修改为")
        } footer: {
          if isSubmitting || didComplete {
            Text(didComplete ? L10n.tr("修改成功，正在关闭…") : L10n.tr("正在同步更新标签…"))
              .foregroundStyle(SubStorePalette.ink2)
          } else if willMergeIntoExisting, let target = normalizedNewName {
            Text(L10n.tr("标签「%@」已存在，继续将把「%@」合并到「%@」并自动去重。", target, oldTag, target))
              .foregroundStyle(SubStorePalette.attention)
          } else {
            Text(impactFooter)
          }
        }
      }
      .deskForm()
      .navigationTitle(willMergeIntoExisting ? L10n.tr("合并标签") : L10n.tr("重命名标签"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("取消")) { dismiss() }
            .disabled(isSubmitting || didComplete)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(willMergeIntoExisting ? L10n.tr("合并") : L10n.tr("保存")) {
            submit()
          }
          .fontWeight(.semibold)
          .disabled(normalizedNewName == nil || isSubmitting || didComplete)
          .accessibilityIdentifier("确认重命名标签")
        }
      }
    }
    .tint(SubStorePalette.control)
    .presentationDetents([.medium])
    .subStoreSheet(desk: true)
  }

  private var impactFooter: String {
    if initialAffectedCount == 0 && initialLinkedCollectionCount == 0 {
      return L10n.tr("该标签尚未关联条目，重命名后将保留原排序位置。")
    }
    if initialLinkedCollectionCount > 0 {
      return L10n.tr(
        "将自动同步更新 %lld 条关联资源以及 %lld 个组合订阅的关联订阅标签，并保留原有标签排序位置。",
        Int64(initialAffectedCount),
        Int64(initialLinkedCollectionCount)
      )
    }
    return L10n.tr(
      "将自动同步更新 %lld 条关联资源，并保留原有标签排序位置。",
      Int64(initialAffectedCount)
    )
  }

  private func submit() {
    guard let target = normalizedNewName, !isSubmitting, !didComplete else { return }
    isSubmitting = true
    Task {
      let ok = await onSubmit(target)
      if ok {
        didComplete = true
        dismiss()
      } else {
        isSubmitting = false
      }
    }
  }
}

// MARK: - 标签详情与关联资源批量绑定页

private struct ResourceTagDetailView<Store: ResourceTagManageable>: View {
  let tag: String
  let store: Store
  let onRenameRequested: (String) -> Void
  let onDeleteRequested: (String) -> Void
  let onFilterAndClose: (String) -> Void
  let onSaveAssignments: @MainActor (String, Set<String>) async -> Bool

  @State private var selectedIDs: Set<String>
  @State private var searchText = ""
  @State private var isSaving = false

  init(
    tag: String,
    store: Store,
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
    let initial = Set(store.tagBindableResources.filter { $0.tags.contains(tag) }.map(\.id))
    _selectedIDs = State(initialValue: initial)
  }

  private var resources: [ResourceTagBindableResource] {
    store.tagBindableResources
  }

  private var baselineIDs: Set<String> {
    Set(resources.filter { $0.tags.contains(tag) }.map(\.id))
  }

  private var hasChanges: Bool {
    selectedIDs != baselineIDs
  }

  private var linkedCollections: [ResourceTagBindableResource] {
    resources.filter { $0.linkedSubscriptionTags.contains(tag) }
  }

  private var filteredResources: [ResourceTagBindableResource] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return resources }
    return resources.filter {
      $0.title.localizedCaseInsensitiveContains(keyword)
        || ($0.subtitle?.localizedCaseInsensitiveContains(keyword) ?? false)
    }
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
          Label(L10n.tr("在%@列表中筛选此标签", store.tagScope.title), systemImage: "line.3.horizontal.decrease.circle")
        }
        Button {
          onRenameRequested(tag)
        } label: {
          Label(L10n.tr("重命名 / 合并标签"), systemImage: "pencil")
        }
        Button(role: .destructive) {
          onDeleteRequested(tag)
        } label: {
          Label(L10n.tr("删除此标签"), systemImage: "trash")
        }
      } header: {
        Text(L10n.tr("快捷操作"))
      }

      if !linkedCollections.isEmpty {
        Section {
          SubStoreBanner(tone: .blue, systemImage: "atom") {
            Text(
              L10n.tr("有 %lld 个组合订阅通过「关联订阅标签」引用了此标签；重命名或删除时将自动同步更新。", Int64(linkedCollections.count))
            )
          }
          .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      }

      Section {
        if resources.isEmpty {
          Text(L10n.tr("当前没有可关联的%@", store.tagScope.title))
            .foregroundStyle(.secondary)
        } else if filteredResources.isEmpty {
          Text(L10n.tr("没有匹配的%@", store.tagScope.title))
            .foregroundStyle(.secondary)
        } else {
          ForEach(filteredResources) { resource in
            Button {
              toggle(resource.id)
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
            .accessibilityIdentifier("标签关联条目-\(resource.id)")
          }
        }
      } header: {
        HStack {
          Text("关联\(store.tagScope.title)（已选 \(selectedIDs.count)/\(resources.count)）")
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
    .scrollContentBackground(.hidden)
    .deskGround()
    .scrollDismissesKeyboard(.interactively)
    .searchable(text: $searchText, prompt: L10n.tr("搜索%@", store.tagScope.title))
    .navigationTitle(tag)
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !resources.isEmpty {
        FormBottomActionBar {
          Button {
            saveAssignments()
          } label: {
            Label(
              hasChanges ? L10n.tr("保存关联变更（已选 %lld）", Int64(selectedIDs.count)) : L10n.tr("关联未变更（已选 %lld）", Int64(selectedIDs.count)),
              systemImage: "checkmark"
            )
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(!hasChanges || isSaving)
          .accessibilityIdentifier("保存标签关联")
        }
      }
    }
    .onChange(of: tag) { _, newTag in
      selectedIDs = Set(store.tagBindableResources.filter { $0.tags.contains(newTag) }.map(\.id))
    }
  }

  private func toggle(_ id: String) {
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

  private func saveAssignments() {
    guard hasChanges, !isSaving else { return }
    isSaving = true
    Task {
      _ = await onSaveAssignments(tag, selectedIDs)
      isSaving = false
    }
  }
}
