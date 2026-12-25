import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class ArchivesStore {
  enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case empty
    case refreshing
    case failed(String)
  }

  enum WriteState: Equatable {
    case ready
    case submitting
    case succeeded(String)
    case failed(String)
  }

  /// 归档页顶部分类 Tab（对齐分发页顶部 `SubStoreSegmented` 切换体验）。
  enum CategoryTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case subscriptions
    case files
    case artifacts
    case shares

    var id: Self { self }

    var title: String {
      switch self {
      case .all: L10n.tr("全部")
      case .subscriptions: L10n.tr("订阅")
      case .files: L10n.tr("文件")
      case .artifacts: L10n.tr("同步")
      case .shares: L10n.tr("分享")
      }
    }

    var searchPlaceholder: String {
      switch self {
      case .all: L10n.tr("搜索归档名称、备注或标签")
      case .subscriptions: L10n.tr("搜索已归档订阅名称、备注或标签")
      case .files: L10n.tr("搜索已归档文件名称、备注或标签")
      case .artifacts: L10n.tr("搜索已归档同步产物名称或备注")
      case .shares: L10n.tr("搜索已归档分享名称、备注或标签")
      }
    }

    var emptyTitle: String {
      switch self {
      case .all: L10n.tr("归档回收站为空")
      case .subscriptions: L10n.tr("暂无已归档订阅")
      case .files: L10n.tr("暂无已归档文件")
      case .artifacts: L10n.tr("暂无已归档同步产物")
      case .shares: L10n.tr("暂无已归档分享")
      }
    }

    func matches(_ entry: ArchiveEntry) -> Bool {
      switch self {
      case .all:
        true
      case .subscriptions:
        entry.itemType == .subscription || entry.itemType == .collection
      case .files:
        entry.itemType == .file
      case .artifacts:
        entry.itemType == .artifact
      case .shares:
        entry.itemType == .share
      }
    }
  }

  /// 当前分类下的细分筛选（支持类型子筛选、未分组与标签）。
  enum ListFilter: Equatable, Hashable, Sendable {
    case all
    case singleSubscription
    case collectionSubscription
    case regularFile
    case mihomoFile
    case shareResource(ShareResourceType)
    case untagged
    case tag(String)
  }

  private(set) var loadState: LoadState = .idle
  private(set) var writeState: WriteState = .ready
  private(set) var batchProgress: BatchOperationProgress?
  private(set) var vaporizingIDs = Set<String>()
  private(set) var entries: [ArchiveEntry] = []
  var searchText = ""
  var selectedCategory: CategoryTab = .all {
    didSet {
      if oldValue != selectedCategory {
        listFilter = .all
      }
    }
  }
  var listFilter: ListFilter = .all
  var selectedIDs = Set<String>()
  var isSelectionMode = false

  /// 兼容旧标签筛选便捷读写属性。
  var selectedTag: String? {
    get {
      if case .tag(let tag) = listFilter { return tag }
      return nil
    }
    set {
      listFilter = newValue.map(ListFilter.tag) ?? .all
    }
  }

  @ObservationIgnored private var service: ArchiveService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore
  @ObservationIgnored private var currentContextID: String?

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
  }

  var isRunningBatchOperation: Bool {
    batchProgress != nil
  }

  /// 当前顶部 Tab 分类下的全部归档条目。
  var categoryEntries: [ArchiveEntry] {
    entries.filter { selectedCategory.matches($0) }
  }

  var filteredEntries: [ArchiveEntry] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return categoryEntries.filter { entry in
      let matchesSearch =
        keyword.isEmpty
        || entry.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (entry.name?.localizedCaseInsensitiveContains(keyword) == true)
        || (entry.remark?.localizedCaseInsensitiveContains(keyword) == true)
        || (entry.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
      guard matchesSearch else { return false }
      return matchesListFilter(entry)
    }
  }

  /// 当前分类下的去重标签（随顶部分类 Tab 实时切换，并严格遵循全局 `tagOrder` 排序）。
  var tags: [String] {
    let discovered = orderedUniqueTags(categoryEntries.map { $0.tag ?? [] })
    return tagPreferences.orderedTags(
      contextID: currentContextID ?? baseURL?.absoluteString,
      discovered: discovered,
      includeCustomTags: false
    )
  }

  var hasSingleSubscriptionsInCategory: Bool {
    categoryEntries.contains { $0.itemType == .subscription }
  }

  var hasCollectionSubscriptionsInCategory: Bool {
    categoryEntries.contains { $0.itemType == .collection }
  }

  var hasRegularFilesInCategory: Bool {
    categoryEntries.contains { $0.itemType == .file && !isMihomoSnapshot($0) }
  }

  var hasMihomoFilesInCategory: Bool {
    categoryEntries.contains { $0.itemType == .file && isMihomoSnapshot($0) }
  }

  var shareResourceTypesInCategory: [ShareResourceType] {
    let preferredOrder: [ShareResourceType] = [.subscription, .collection, .file]
    return preferredOrder.filter { type in
      categoryEntries.contains { $0.itemType == .share && $0.shareType == type }
    }
  }

  var hasUntaggedEntriesInCategory: Bool {
    categoryEntries.contains { ($0.tag ?? []).isEmpty }
  }

  var hasCategoryFilterChips: Bool {
    if !tags.isEmpty { return true }
    switch selectedCategory {
    case .all, .artifacts:
      return false
    case .subscriptions:
      return hasSingleSubscriptionsInCategory && hasCollectionSubscriptionsInCategory
    case .files:
      return hasRegularFilesInCategory && hasMihomoFilesInCategory
    case .shares:
      return shareResourceTypesInCategory.count > 1
    }
  }

  var isFiltering: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || listFilter != .all
      || selectedCategory != .all
  }

  var hasActiveSubFilters: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || listFilter != .all
  }

  var visibleSelectionIDs: Set<String> {
    Set(filteredEntries.map(\.id))
  }

  var isAllFilteredSelected: Bool {
    let visible = visibleSelectionIDs
    return !visible.isEmpty && visible.isSubset(of: selectedIDs)
  }

  func isAllSelected(for type: ArchiveItemType) -> Bool {
    let ids = Set(filteredEntries.filter { $0.itemType == type }.map(\.id))
    return !ids.isEmpty && ids.isSubset(of: selectedIDs)
  }

  func toggleSelectAll(for type: ArchiveItemType) {
    let ids = Set(filteredEntries.filter { $0.itemType == type }.map(\.id))
    guard !ids.isEmpty else { return }
    if ids.isSubset(of: selectedIDs) {
      selectedIDs.subtract(ids)
    } else {
      selectedIDs.formUnion(ids)
    }
  }

  func clearFilters() {
    searchText = ""
    listFilter = .all
  }

  func resetAllFilters() {
    searchText = ""
    selectedCategory = .all
    listFilter = .all
  }

  /// 获取归档条目的完整详情（含完整 `snapshot` JSON）。
  func detail(for entry: ArchiveEntry) async throws -> ArchiveEntry {
    guard let baseURL, let service else {
      throw SubscriptionStoreError.missingConnection
    }
    return try await service.detail(id: entry.id, baseURL: baseURL)
  }

  /// 将归档条目的 `snapshot` 格式化为高亮友好的漂亮 JSON 字符串。
  nonisolated static func formattedSnapshotJSON(for entry: ArchiveEntry) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if let snapshot = entry.snapshot,
      let data = try? encoder.encode(snapshot),
      let text = String(data: data, encoding: .utf8)
    {
      return text
    }
    if let data = try? encoder.encode(entry),
      let text = String(data: data, encoding: .utf8)
    {
      return text
    }
    return "{}"
  }

  /// 归档恢复成功后通知 `ResourceSyncBus` 联动刷新对应资源列表。
  static func notifySyncBus(_ syncBus: ResourceSyncBus, for itemType: ArchiveItemType) {
    switch itemType {
    case .subscription, .collection:
      syncBus.notifySubscriptionsChanged()
    case .file:
      syncBus.notifyFilesChanged()
    case .artifact:
      syncBus.notifyArtifactsChanged()
    case .share:
      syncBus.notifySharesChanged()
    case .unknown:
      syncBus.notifyAllChanged()
    }
  }

  func configure(client: any APIClient, baseURL: URL?, contextID: String? = nil) {
    entries = []
    selectedIDs = []
    isSelectionMode = false
    vaporizingIDs.removeAll()
    batchProgress = nil
    loadState = .idle
    writeState = .ready
    self.baseURL = baseURL
    self.currentContextID = contextID
    service = ArchiveService(client: client)
  }

  func load(force: Bool = false) async {
    guard force || loadState == .idle || isFailed else { return }
    guard let baseURL, let service else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    loadState = entries.isEmpty ? .loading : .refreshing
    do {
      entries = try await service.list(baseURL: baseURL)
      updateEmptyState()
    } catch is CancellationError {
      return
    } catch {
      loadState = .failed(error.localizedDescription)
    }
  }

  func restore(_ entry: ArchiveEntry) async -> Bool {
    writeState = .submitting
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      _ = try await service.restore(id: entry.id, baseURL: baseURL)
      vaporizingIDs.insert(entry.id)
      try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        entries.removeAll { $0.id == entry.id }
      }
      vaporizingIDs.remove(entry.id)
      selectedIDs.remove(entry.id)
      updateEmptyState()
      writeState = .succeeded(L10n.tr("已恢复“%@”", entry.displayTitle))
      return true
    } catch {
      writeState = .failed(L10n.tr("恢复失败，归档条目已保留：%@", error.localizedDescription))
      return false
    }
  }

  func delete(_ entry: ArchiveEntry) async -> Bool {
    writeState = .submitting
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      _ = try await service.delete(id: entry.id, baseURL: baseURL)
      vaporizingIDs.insert(entry.id)
      try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        entries.removeAll { $0.id == entry.id }
      }
      vaporizingIDs.remove(entry.id)
      selectedIDs.remove(entry.id)
      updateEmptyState()
      writeState = .succeeded(L10n.tr("已永久删除“%@”", entry.displayTitle))
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  @discardableResult
  func restoreSelected() async -> [ArchiveItemType] {
    guard !isRunningBatchOperation else { return [] }
    let selected = entries.filter { selectedIDs.contains($0.id) }
    guard !selected.isEmpty else { return [] }

    writeState = .submitting
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return []
    }

    let clock = ContinuousClock()
    var pendingCollapse: [(id: String, readyAt: ContinuousClock.Instant)] = []
    let total = selected.count
    var completed = 0
    var restoredTypes: [ArchiveItemType] = []

    func flushReadyRemovals(forceAll: Bool) {
      let now = clock.now
      let readyIDs = pendingCollapse.filter { forceAll || $0.readyAt <= now }.map(\.id)
      guard !readyIDs.isEmpty else { return }
      let readySet = Set(readyIDs)
      pendingCollapse.removeAll { readySet.contains($0.id) }
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        entries.removeAll { readySet.contains($0.id) }
      }
      vaporizingIDs.subtract(readySet)
    }

    defer {
      batchProgress = nil
      vaporizingIDs.removeAll()
    }

    for entry in selected {
      batchProgress = BatchOperationProgress(
        actionTitle: L10n.tr("正在恢复归档…"),
        completed: completed,
        total: total,
        currentItemName: entry.displayTitle,
        style: .primary
      )
      do {
        _ = try await service.restore(id: entry.id, baseURL: baseURL)
        restoredTypes.append(entry.itemType)
        vaporizingIDs.insert(entry.id)
        selectedIDs.remove(entry.id)
        pendingCollapse.append((
          id: entry.id,
          readyAt: clock.now.advanced(by: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        ))
      } catch {
        // 单条恢复失败（如同名冲突）保留该条目并继续剩余项
      }
      flushReadyRemovals(forceAll: false)
      completed += 1
      batchProgress = BatchOperationProgress(
        actionTitle: L10n.tr("正在恢复归档…"),
        completed: completed,
        total: total,
        currentItemName: entry.displayTitle,
        style: .primary
      )
    }

    if let latestReady = pendingCollapse.map(\.readyAt).max() {
      let remaining = clock.now.duration(to: latestReady)
      if remaining > .zero {
        try? await Task.sleep(for: remaining)
      }
      flushReadyRemovals(forceAll: true)
    }

    updateEmptyState()
    finishBatch(action: L10n.tr("恢复"), total: selected.count, succeeded: restoredTypes.count)
    return restoredTypes
  }

  func deleteSelected() async {
    guard !isRunningBatchOperation else { return }
    let selected = entries.filter { selectedIDs.contains($0.id) }
    guard !selected.isEmpty else { return }

    writeState = .submitting
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return
    }

    let clock = ContinuousClock()
    var pendingCollapse: [(id: String, readyAt: ContinuousClock.Instant)] = []
    let total = selected.count
    var completed = 0
    var succeeded = 0

    func flushReadyRemovals(forceAll: Bool) {
      let now = clock.now
      let readyIDs = pendingCollapse.filter { forceAll || $0.readyAt <= now }.map(\.id)
      guard !readyIDs.isEmpty else { return }
      let readySet = Set(readyIDs)
      pendingCollapse.removeAll { readySet.contains($0.id) }
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        entries.removeAll { readySet.contains($0.id) }
      }
      vaporizingIDs.subtract(readySet)
    }

    defer {
      batchProgress = nil
      vaporizingIDs.removeAll()
    }

    for entry in selected {
      batchProgress = BatchOperationProgress(
        actionTitle: L10n.tr("正在永久删除归档…"),
        completed: completed,
        total: total,
        currentItemName: entry.displayTitle,
        style: .danger
      )
      do {
        _ = try await service.delete(id: entry.id, baseURL: baseURL)
        succeeded += 1
        vaporizingIDs.insert(entry.id)
        selectedIDs.remove(entry.id)
        pendingCollapse.append((
          id: entry.id,
          readyAt: clock.now.advanced(by: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        ))
      } catch {
        // 单条失败不中断剩余清理
      }
      flushReadyRemovals(forceAll: false)
      completed += 1
      batchProgress = BatchOperationProgress(
        actionTitle: L10n.tr("正在永久删除归档…"),
        completed: completed,
        total: total,
        currentItemName: entry.displayTitle,
        style: .danger
      )
    }

    if let latestReady = pendingCollapse.map(\.readyAt).max() {
      let remaining = clock.now.duration(to: latestReady)
      if remaining > .zero {
        try? await Task.sleep(for: remaining)
      }
      flushReadyRemovals(forceAll: true)
    }

    updateEmptyState()
    finishBatch(action: L10n.tr("永久删除"), total: selected.count, succeeded: succeeded)
  }

  func move(
    type: ArchiveItemType,
    from offsets: IndexSet,
    to destination: Int
  ) async {
    guard !isFiltering else { return }
    var group = entries.filter { $0.itemType == type }
    group.move(fromOffsets: offsets, toOffset: destination)
    var iterator = group.makeIterator()
    for index in entries.indices where entries[index].itemType == type {
      if let next = iterator.next() {
        entries[index] = next
      }
    }
    guard let baseURL, let service else { return }
    do {
      entries = try await service.sort(ids: entries.map(\.id), baseURL: baseURL)
    } catch {
      writeState = .failed(L10n.tr("归档排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  func toggleSelection(_ entry: ArchiveEntry) {
    if selectedIDs.contains(entry.id) {
      selectedIDs.remove(entry.id)
    } else {
      selectedIDs.insert(entry.id)
    }
  }

  func toggleSelectAll() {
    let visibleIDs = visibleSelectionIDs
    guard !visibleIDs.isEmpty else { return }
    if visibleIDs.isSubset(of: selectedIDs) {
      selectedIDs.subtract(visibleIDs)
    } else {
      selectedIDs.formUnion(visibleIDs)
    }
  }

  func exitSelectionMode() {
    selectedIDs.removeAll()
    isSelectionMode = false
  }

  func clearWriteState() {
    writeState = .ready
  }

  private var isFailed: Bool {
    if case .failed = loadState { return true }
    return false
  }

  private func finishBatch(action: String, total: Int, succeeded: Int) {
    selectedIDs.removeAll()
    isSelectionMode = false
    writeState =
      succeeded == total
      ? .succeeded(L10n.tr("已%@ %lld 项归档", action, Int64(succeeded)))
      : .failed(L10n.tr("批量%@完成：成功 %lld 项，失败 %lld 项", action, Int64(succeeded), Int64(total - succeeded)))
  }

  private func updateEmptyState() {
    loadState = entries.isEmpty ? .empty : .loaded
  }

  private func matchesListFilter(_ entry: ArchiveEntry) -> Bool {
    switch listFilter {
    case .all:
      true
    case .singleSubscription:
      entry.itemType == .subscription
    case .collectionSubscription:
      entry.itemType == .collection
    case .regularFile:
      entry.itemType == .file && !isMihomoSnapshot(entry)
    case .mihomoFile:
      entry.itemType == .file && isMihomoSnapshot(entry)
    case .shareResource(let shareType):
      entry.itemType == .share && entry.shareType == shareType
    case .untagged:
      (entry.tag ?? []).isEmpty
    case .tag(let tag):
      (entry.tag ?? []).contains(tag)
    }
  }

  private func isMihomoSnapshot(_ entry: ArchiveEntry) -> Bool {
    guard case .object(let dict) = entry.snapshot,
      case .string(let type) = dict["type"]
    else { return false }
    return type == "mihomoProfile"
  }
}
