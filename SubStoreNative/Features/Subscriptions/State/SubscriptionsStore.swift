import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class SubscriptionsStore {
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

  /// 列表筛选维度：全部 / 远程 / 本地 / 未分组 / 指定标签。
  enum ListFilter: Hashable, Sendable {
    case all
    case remote
    case local
    case untagged
    case tag(String)
  }

  /// 软删除进归档回收站后的撤销凭据（用于 4 秒内一键恢复）。
  struct ArchivedUndoToken: Equatable, Sendable {
    let kind: SubscriptionResourceKind
    let name: String
  }

  /// 多选模式下的唯一资源键（区分同名但不同类型的单条订阅与组合订阅）。
  enum SelectionKey: Hashable, Sendable {
    case subscription(String)
    case collection(String)
  }

  private(set) var loadState: LoadState = .idle
  private(set) var writeState: WriteState = .ready
  private(set) var batchProgress: BatchOperationProgress?
  private(set) var vaporizingKeys = Set<SelectionKey>()
  private(set) var subscriptions: [Subscription] = []
  private(set) var collections: [Collection] = []
  /// 当前正在拉取即时预览的条目键（如 `"sub:机场A"` / `"col:日常"`），用于行尾菊花与防重复点击。
  private(set) var previewingKey: String?
  /// 当前内存缓存归属的连接上下文标识。
  private(set) var loadedContextID: String?
  /// 收到跨 Tab 变更信号时标脏，下次回到订阅页自动静默刷新。
  private(set) var needsReload = false

  /// 单条订阅流量缓存：按 Key 细粒度隔离观察，单条流量更新仅重绘对应单行，彻底杜绝列表抖动。
  @ObservationIgnored let flowStates = ObservedByKey<String, FlowState>()

  var searchText = ""
  var listFilter: ListFilter = .all
  var isSelectionMode = false
  var selectedKeys = Set<SelectionKey>()

  /// 向后兼容旧标签筛选接口。
  var selectedTag: String? {
    get {
      if case .tag(let value) = listFilter { return value }
      return nil
    }
    set {
      listFilter = newValue.map(ListFilter.tag) ?? .all
    }
  }

  @ObservationIgnored private var subscriptionService: SubscriptionService?
  @ObservationIgnored private var collectionService: CollectionService?
  @ObservationIgnored private var archiveService: ArchiveService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var flowTask: Task<Void, Never>?
  @ObservationIgnored private var currentContextID: String?
  @ObservationIgnored private var flowFetchedAt: [String: Date] = [:]
  @ObservationIgnored private var inFlightFlowKeys = Set<String>()
  @ObservationIgnored private var pendingFlowQueue: [String] = []
  @ObservationIgnored private var nowProvider: () -> Date
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore

  /// 内存流量缓存有效期（10 分钟）。
  static let flowCacheTTL: TimeInterval = 10 * 60
  private static let maxConcurrentFlowRequests = 5
  private static let initialFlowPrefetchLimit = 12

  init(
    nowProvider: @escaping () -> Date = Date.init,
    tagPreferences: ResourceTagPreferencesStore = .shared
  ) {
    self.nowProvider = nowProvider
    self.tagPreferences = tagPreferences
  }

  private var discoveredTags: [String] {
    orderedUniqueTags(
      subscriptions.map { $0.tag ?? [] } + collections.map { $0.tag ?? [] }
    )
  }

  private var tagContextID: String? {
    currentContextID ?? baseURL?.absoluteString
  }

  var tags: [String] {
    tagPreferences.orderedTags(
      for: .subscriptions,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasCustomTagOrder: Bool {
    tagPreferences.hasCustomOrder(
      for: .subscriptions,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  /// 仅限订阅模块的关联订阅标签候选（供组合订阅 `subscriptionTags` 选择器使用，关闭跨模块建议与孤立预设标签）。
  var linkableSubscriptionTags: [String] {
    let discovered = orderedUniqueTags(
      subscriptions.map { $0.tag ?? [] }
        + collections.map { $0.tag ?? [] }
        + collections.map { $0.subscriptionTags ?? [] }
    )
    return tagPreferences.orderedTags(
      contextID: tagContextID,
      discovered: discovered,
      includeCustomTags: false
    )
  }

  var hasRemoteSubscriptions: Bool {
    subscriptions.contains { $0.source == .remote }
  }

  var hasLocalSubscriptions: Bool {
    subscriptions.contains { $0.source == .local }
  }

  var hasUntaggedItems: Bool {
    subscriptions.contains { ($0.tag ?? []).isEmpty }
      || collections.contains { ($0.tag ?? []).isEmpty }
  }

  var filteredSubscriptions: [Subscription] {
    subscriptions.filter { subscription in
      let matchesFilter: Bool =
        switch listFilter {
        case .all:
          true
        case .remote:
          subscription.source == .remote
        case .local:
          subscription.source == .local
        case .untagged:
          (subscription.tag ?? []).isEmpty
        case .tag(let tag):
          (subscription.tag ?? []).contains(tag)
        }
      guard matchesFilter else { return false }
      return matchesSearch(
        name: subscription.displayName ?? subscription.name,
        rawName: subscription.name,
        remark: subscription.remark,
        tags: subscription.tag ?? []
      )
    }
  }

  var filteredCollections: [Collection] {
    collections.filter { collection in
      let matchesFilter: Bool =
        switch listFilter {
        case .all:
          true
        case .remote, .local:
          false
        case .untagged:
          (collection.tag ?? []).isEmpty
        case .tag(let tag):
          (collection.tag ?? []).contains(tag)
        }
      guard matchesFilter else { return false }
      return matchesSearch(
        name: collection.displayName ?? collection.name,
        rawName: collection.name,
        remark: collection.remark,
        tags: collection.tag ?? []
      )
    }
  }

  var isFiltering: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || listFilter != .all
  }

  var selectedCount: Int {
    selectedKeys.count
  }

  var isRunningBatchOperation: Bool {
    batchProgress != nil
  }

  var visibleSelectionKeys: Set<SelectionKey> {
    var keys = Set<SelectionKey>()
    for subscription in filteredSubscriptions {
      keys.insert(.subscription(subscription.name))
    }
    for collection in filteredCollections {
      keys.insert(.collection(collection.name))
    }
    return keys
  }

  var isAllFilteredSelected: Bool {
    let visible = visibleSelectionKeys
    return !visible.isEmpty && visible.isSubset(of: selectedKeys)
  }

  func clearFilters() {
    searchText = ""
    listFilter = .all
  }

  func toggleSelection(_ key: SelectionKey) {
    if selectedKeys.contains(key) {
      selectedKeys.remove(key)
    } else {
      selectedKeys.insert(key)
    }
  }

  func toggleSelectAll() {
    let visible = visibleSelectionKeys
    guard !visible.isEmpty else { return }
    if visible.isSubset(of: selectedKeys) {
      selectedKeys.subtract(visible)
    } else {
      selectedKeys.formUnion(visible)
    }
  }

  func exitSelectionMode() {
    selectedKeys.removeAll()
    isSelectionMode = false
  }

  static func previewKey(kind: SubscriptionResourceKind, name: String) -> String {
    switch kind {
    case .subscription: "sub:\(name)"
    case .collection: "col:\(name)"
    }
  }

  /// 生成不与现有资源冲突的克隆副本名称（`名称 副本` -> `名称 副本 2` -> `名称 副本 3`）。
  nonisolated static func uniqueCloneName(
    for baseName: String,
    existingNames: Set<String>
  ) -> String {
    let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
    let stem = trimmed.isEmpty ? L10n.tr("订阅") : trimmed
    let firstCandidate = L10n.tr("%@ 副本", stem)
    if !existingNames.contains(firstCandidate) {
      return firstCandidate
    }
    var index = 2
    while existingNames.contains(L10n.tr("%@ 副本 %lld", stem, Int64(index))) {
      index += 1
    }
    return L10n.tr("%@ 副本 %lld", stem, Int64(index))
  }

  func configure(client: any APIClient, baseURL: URL?) {
    flowTask?.cancel()
    flowTask = nil
    subscriptions = []
    collections = []
    flowStates.removeAll(keepingSlots: true)
    flowFetchedAt.removeAll()
    inFlightFlowKeys.removeAll()
    pendingFlowQueue.removeAll()
    previewingKey = nil
    isSelectionMode = false
    selectedKeys.removeAll()
    vaporizingKeys.removeAll()
    batchProgress = nil
    loadState = .idle
    writeState = .ready
    loadedContextID = nil
    currentContextID = nil
    needsReload = false
    self.baseURL = baseURL
    subscriptionService = SubscriptionService(client: client)
    collectionService = CollectionService(client: client)
    archiveService = ArchiveService(client: client)
  }

  /// 绑定当前连接上下文：
  /// - 同上下文保留现有内存列表与流量缓存，仅更新服务引用；
  /// - 切换后端上下文时先清空旧后端缓存与流量，等待拉取新后端。
  func bindContext(
    _ contextID: String,
    client: any APIClient,
    baseURL: URL?
  ) {
    if currentContextID == contextID {
      self.baseURL = baseURL
      subscriptionService = SubscriptionService(client: client)
      collectionService = CollectionService(client: client)
      archiveService = ArchiveService(client: client)
      return
    }
    configure(client: client, baseURL: baseURL)
    currentContextID = contextID
  }

  /// 标记列表数据已过期，下次回到该 Tab 时静默刷新而不闪白屏。
  func markNeedsReload() {
    needsReload = true
  }

  /// Cache-First 加载入口：同后端且未标脏时 0 请求秒开；标脏时静默刷新且保留未过期流量缓存。
  func loadIfNeeded() async {
    let hasCachedResult = loadState == .loaded || loadState == .empty
    if let currentContextID,
      loadedContextID == currentContextID,
      hasCachedResult
    {
      guard needsReload else { return }
      await load(force: true, silent: true)
      return
    }
    await load(force: true, silent: false)
  }

  func load(force: Bool = false, silent: Bool = false) async {
    guard force || loadState == .idle || isFailure else { return }
    let hadLoadedBefore = loadState == .loaded || loadState == .empty || loadState == .refreshing
    guard let baseURL, let subscriptionService, let collectionService else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }

    if !silent && !hadLoadedBefore && subscriptions.isEmpty && collections.isEmpty {
      loadState = .loading
    } else if hadLoadedBefore {
      loadState = .refreshing
    }
    do {
      async let loadedSubscriptions = subscriptionService.list(baseURL: baseURL)
      async let loadedCollections = collectionService.list(baseURL: baseURL)
      let (subscriptions, collections) = try await (
        loadedSubscriptions,
        loadedCollections
      )
      self.subscriptions = subscriptions
      self.collections = collections
      loadedContextID = currentContextID
      needsReload = false
      pruneSelection()
      loadState = subscriptions.isEmpty && collections.isEmpty ? .empty : .loaded
      pruneStaleFlowEntries()
      prefetchVisibleFlows(forceRefreshExpiredOnly: silent || hadLoadedBefore)
    } catch is CancellationError {
      if hadLoadedBefore {
        updateEmptyState()
      }
      return
    } catch {
      if silent && hadLoadedBefore {
        updateEmptyState()
      } else {
        loadState = .failed(error.localizedDescription)
      }
    }
  }

  func detailDraft(for route: SubscriptionsRoute) async throws -> SubscriptionDraft {
    switch route {
    case .create(let kind):
      return SubscriptionDraft(kind: kind)
    case .editSubscription(let name):
      guard let baseURL, let subscriptionService else {
        throw SubscriptionStoreError.missingConnection
      }
      return SubscriptionDraft(
        subscription: try await subscriptionService.detail(name: name, baseURL: baseURL)
      )
    case .editCollection(let name):
      guard let baseURL, let collectionService else {
        throw SubscriptionStoreError.missingConnection
      }
      return SubscriptionDraft(
        collection: try await collectionService.detail(name: name, baseURL: baseURL)
      )
    }
  }

  func save(_ draft: SubscriptionDraft) async -> Bool {
    guard let issue = validationIssue(for: draft) else {
      return await persist(draft)
    }
    writeState = .failed(issue.message)
    return false
  }

  func validationIssue(for draft: SubscriptionDraft) -> SubscriptionDraftValidationIssue? {
    if let issue = draft.validationIssue {
      return issue
    }
    let names = Set(subscriptions.map(\.name) + collections.map(\.name))
    if draft.originalName != draft.normalizedName, names.contains(draft.normalizedName) {
      return .duplicateName
    }
    return nil
  }

  /// 按类型与名称一键克隆单条订阅或组合订阅并自动防重名编号。
  @discardableResult
  func clone(kind: SubscriptionResourceKind, name: String) async -> Bool {
    switch kind {
    case .subscription:
      guard let subscription = subscriptions.first(where: { $0.name == name }) else {
        return false
      }
      return await cloneSubscription(subscription) != nil
    case .collection:
      guard let collection = collections.first(where: { $0.name == name }) else {
        return false
      }
      return await cloneCollection(collection) != nil
    }
  }

  /// 一键克隆单条订阅并自动防重名编号。
  @discardableResult
  func cloneSubscription(_ subscription: Subscription) async -> Subscription? {
    var draft = SubscriptionDraft(subscription: subscription)
    let existingNames = Set(subscriptions.map(\.name) + collections.map(\.name))
    let cloneName = Self.uniqueCloneName(for: subscription.name, existingNames: existingNames)
    draft.originalName = nil
    draft.name = cloneName
    if let display = subscription.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !display.isEmpty
    {
      draft.displayName = L10n.tr("%@ 副本", display)
    }
    guard await persist(draft, successMessage: L10n.tr("已克隆订阅「%@」", cloneName)) else {
      return nil
    }
    return subscriptions.first { $0.name == cloneName }
  }

  /// 一键克隆组合订阅并自动防重名编号。
  @discardableResult
  func cloneCollection(_ collection: Collection) async -> Collection? {
    var draft = SubscriptionDraft(collection: collection)
    let existingNames = Set(subscriptions.map(\.name) + collections.map(\.name))
    let cloneName = Self.uniqueCloneName(for: collection.name, existingNames: existingNames)
    draft.originalName = nil
    draft.name = cloneName
    if let display = collection.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !display.isEmpty
    {
      draft.displayName = L10n.tr("%@ 副本", display)
    }
    guard await persist(draft, successMessage: L10n.tr("已克隆组合「%@」", cloneName)) else {
      return nil
    }
    return collections.first { $0.name == cloneName }
  }

  @discardableResult
  func delete(
    kind: SubscriptionResourceKind,
    name: String,
    mode: DeleteMode
  ) async -> ArchivedUndoToken? {
    writeState = .submitting

    guard let baseURL, let subscriptionService, let collectionService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      let removalKey: SelectionKey =
        kind == .subscription ? .subscription(name) : .collection(name)
      switch kind {
      case .subscription:
        try await subscriptionService.delete(name: name, mode: mode, baseURL: baseURL)
        vaporizingKeys.insert(removalKey)
        try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        withAnimation(SubStoreRemovalMotion.collapseAnimation) {
          subscriptions.removeAll { $0.name == name }
        }
        vaporizingKeys.remove(removalKey)
        flowStates.removeValue(forKey: name)
        flowFetchedAt.removeValue(forKey: name)
        pendingFlowQueue.removeAll { $0 == name }
      case .collection:
        try await collectionService.delete(name: name, mode: mode, baseURL: baseURL)
        vaporizingKeys.insert(removalKey)
        try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        withAnimation(SubStoreRemovalMotion.collapseAnimation) {
          collections.removeAll { $0.name == name }
        }
        vaporizingKeys.remove(removalKey)
      }
      updateEmptyState()
      writeState = .succeeded(mode == .archive ? L10n.tr("已移到归档") : L10n.tr("已永久删除"))
      guard mode == .archive else { return nil }
      return ArchivedUndoToken(kind: kind, name: name)
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  /// 批量删除当前选中的单条与组合订阅，逐条回报进度并在结束后自动退出多选模式。
  @discardableResult
  func deleteSelected(mode: DeleteMode) async -> Int {
    guard !isRunningBatchOperation else { return 0 }
    let selectedSubs = subscriptions.filter { selectedKeys.contains(.subscription($0.name)) }
    let selectedCols = collections.filter { selectedKeys.contains(.collection($0.name)) }
    let total = selectedSubs.count + selectedCols.count
    guard total > 0 else { return 0 }

    writeState = .submitting
    guard let baseURL, let subscriptionService, let collectionService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return 0
    }

    let progressTitle = mode == .archive ? L10n.tr("正在归档订阅…") : L10n.tr("正在永久删除订阅…")
    let progressStyle: BatchOperationProgress.Style = mode == .archive ? .primary : .danger
    let clock = ContinuousClock()
    var pendingCollapse: [(key: SelectionKey, readyAt: ContinuousClock.Instant)] = []
    var completed = 0
    var succeeded = 0

    func flushReadyRemovals(forceAll: Bool) {
      let now = clock.now
      let readyKeys = pendingCollapse.filter { forceAll || $0.readyAt <= now }.map(\.key)
      guard !readyKeys.isEmpty else { return }
      let readySet = Set(readyKeys)
      pendingCollapse.removeAll { readySet.contains($0.key) }
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        subscriptions.removeAll { readySet.contains(.subscription($0.name)) }
        collections.removeAll { readySet.contains(.collection($0.name)) }
      }
      for key in readyKeys {
        vaporizingKeys.remove(key)
        if case .subscription(let name) = key {
          flowStates.removeValue(forKey: name)
          flowFetchedAt.removeValue(forKey: name)
          pendingFlowQueue.removeAll { $0 == name }
        }
      }
    }

    defer {
      batchProgress = nil
      vaporizingKeys.removeAll()
    }

    for subscription in selectedSubs {
      let itemTitle = subscription.displayName?.isEmpty == false ? subscription.displayName! : subscription.name
      let key = SelectionKey.subscription(subscription.name)
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: itemTitle,
        style: progressStyle
      )
      do {
        try await subscriptionService.delete(name: subscription.name, mode: mode, baseURL: baseURL)
        succeeded += 1
        vaporizingKeys.insert(key)
        selectedKeys.remove(key)
        pendingCollapse.append((
          key: key,
          readyAt: clock.now.advanced(by: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        ))
      } catch {
        // 单条失败不中断剩余批量操作
      }
      flushReadyRemovals(forceAll: false)
      completed += 1
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: itemTitle,
        style: progressStyle
      )
    }

    for collection in selectedCols {
      let itemTitle = collection.displayName?.isEmpty == false ? collection.displayName! : collection.name
      let key = SelectionKey.collection(collection.name)
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: itemTitle,
        style: progressStyle
      )
      do {
        try await collectionService.delete(name: collection.name, mode: mode, baseURL: baseURL)
        succeeded += 1
        vaporizingKeys.insert(key)
        selectedKeys.remove(key)
        pendingCollapse.append((
          key: key,
          readyAt: clock.now.advanced(by: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
        ))
      } catch {
        // 单条失败不中断剩余批量操作
      }
      flushReadyRemovals(forceAll: false)
      completed += 1
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: itemTitle,
        style: progressStyle
      )
    }

    if let latestReady = pendingCollapse.map(\.readyAt).max() {
      let remaining = clock.now.duration(to: latestReady)
      if remaining > .zero {
        try? await Task.sleep(for: remaining)
      }
      flushReadyRemovals(forceAll: true)
    }

    selectedKeys.removeAll()
    isSelectionMode = false
    updateEmptyState()

    let actionLabel = mode == .archive ? L10n.tr("已归档") : L10n.tr("已永久删除")
    if succeeded == total {
      writeState = .succeeded(L10n.tr("%@ %lld 项订阅", actionLabel, Int64(succeeded)))
    } else {
      writeState = .failed(L10n.tr("批量处理完成：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(total - succeeded)))
    }
    return succeeded
  }

  private func pruneSelection() {
    guard !selectedKeys.isEmpty else { return }
    let validKeys =
      Set(subscriptions.map { SelectionKey.subscription($0.name) })
      .union(collections.map { SelectionKey.collection($0.name) })
    selectedKeys.formIntersection(validKeys)
  }

  /// 撤销刚刚的归档操作：从归档回收站恢复对应单条/组合订阅。
  @discardableResult
  func restoreArchived(_ token: ArchivedUndoToken) async -> Bool {
    guard let baseURL, let archiveService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      let entries = try await archiveService.list(baseURL: baseURL)
      let expectedType: ArchiveItemType = token.kind == .subscription ? .subscription : .collection
      guard
        let matched = entries
          .filter({ $0.itemType == expectedType && $0.name == token.name })
          .sorted(by: { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) })
          .first
      else {
        writeState = .failed(L10n.tr("未在归档中找到可恢复的条目"))
        return false
      }
      _ = try await archiveService.restore(id: matched.id, baseURL: baseURL)
      await load(force: true)
      writeState = .succeeded(L10n.tr("已恢复「%@」", token.name))
      return true
    } catch {
      writeState = .failed(L10n.tr("恢复失败：%@", error.localizedDescription))
      return false
    }
  }

  func moveSubscriptions(from offsets: IndexSet, to destination: Int) async {
    guard !isFiltering else { return }
    subscriptions.move(fromOffsets: offsets, toOffset: destination)
    guard let baseURL, let subscriptionService else { return }
    do {
      subscriptions = try await subscriptionService.sort(
        names: subscriptions.map(\.name),
        baseURL: baseURL
      )
    } catch {
      writeState = .failed(L10n.tr("订阅排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  func moveCollections(from offsets: IndexSet, to destination: Int) async {
    guard !isFiltering else { return }
    collections.move(fromOffsets: offsets, toOffset: destination)
    guard let baseURL, let collectionService else { return }
    do {
      collections = try await collectionService.sort(
        names: collections.map(\.name),
        baseURL: baseURL
      )
    } catch {
      writeState = .failed(L10n.tr("组合订阅排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  func export(
    kind: SubscriptionResourceKind,
    name: String,
    processed: Bool,
    target: ExportTarget = .universal,
    options: SubscriptionDownloadOptions = .init()
  ) async -> URL? {
    guard let baseURL, let subscriptionService, let collectionService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      let file: DownloadedFile
      switch (kind, processed) {
      case (.subscription, true):
        file = try await subscriptionService.download(
          name: name,
          target: target,
          options: options,
          baseURL: baseURL
        )
      case (.subscription, false):
        file = try await subscriptionService.exportDefinition(name: name, baseURL: baseURL)
      case (.collection, true):
        file = try await collectionService.download(
          name: name,
          target: target,
          options: options,
          baseURL: baseURL
        )
      case (.collection, false):
        file = try await collectionService.exportDefinition(name: name, baseURL: baseURL)
      }
      let rawFallback =
        kind == .subscription
        ? "sub-store_sub_\(name).json"
        : "sub-store_collection_\(name).json"
      let fallback = processed ? "\(name).txt" : rawFallback
      let filename = ExportFilenameSanitizer.sanitized(
        file.suggestedFilename ?? fallback,
        fallback: processed ? "sub-store.txt" : "sub-store_export.json"
      )
      let directory = FileManager.default.temporaryDirectory
        .appending(path: "SubStoreExports", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appending(path: filename, directoryHint: .notDirectory)
      try file.data.write(to: url, options: .atomic)
      return url
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  /// 拉取指定目标客户端的原始导出文本，用于 `SubscriptionExportSheet` 的原文预览。
  func fetchDownloadPreview(
    kind: SubscriptionResourceKind,
    name: String,
    target: ExportTarget,
    options: SubscriptionDownloadOptions
  ) async throws -> String {
    guard let baseURL, let subscriptionService, let collectionService else {
      throw SubscriptionStoreError.missingConnection
    }
    let file: DownloadedFile
    switch kind {
    case .subscription:
      file = try await subscriptionService.download(
        name: name,
        target: target,
        options: options,
        baseURL: baseURL
      )
    case .collection:
      file = try await collectionService.download(
        name: name,
        target: target,
        options: options,
        baseURL: baseURL
      )
    }
    if let text = String(data: file.data, encoding: .utf8) {
      return text
    }
    return file.data.base64EncodedString()
  }

  func importDefinitions(data: Data) async -> Int {
    let decoder = JSONDecoder()
    var drafts: [SubscriptionDraft] = []
    if let values = try? decoder.decode([Subscription].self, from: data) {
      drafts.append(contentsOf: values.map(SubscriptionDraft.init(subscription:)))
    } else if let value = try? decoder.decode(Subscription.self, from: data) {
      drafts.append(SubscriptionDraft(subscription: value))
    } else if let values = try? decoder.decode([Collection].self, from: data) {
      drafts.append(contentsOf: values.map(SubscriptionDraft.init(collection:)))
    } else if let value = try? decoder.decode(Collection.self, from: data) {
      drafts.append(SubscriptionDraft(collection: value))
    } else {
      writeState = .failed(L10n.tr("无法识别导入文件，请选择 Sub-Store JSON 定义"))
      return 0
    }

    var count = 0
    for var draft in drafts {
      draft.originalName = nil
      if await save(draft) {
        count += 1
      }
    }
    writeState =
      count == drafts.count
      ? .succeeded(L10n.tr("已导入 %lld 项", Int64(count)))
      : .failed(L10n.tr("已导入 %lld/%lld 项", Int64(count), Int64(drafts.count)))
    return count
  }

  func clearWriteState() {
    writeState = .ready
  }

  func reportSuccess(_ message: String) {
    writeState = .succeeded(message)
  }

  /// 构造指定目标客户端与附加参数的订阅下载链接。
  func downloadURL(
    kind: SubscriptionResourceKind,
    name: String,
    target: ExportTarget = .universal,
    options: SubscriptionDownloadOptions = .init(),
    silentError: Bool = false
  ) -> URL? {
    guard let baseURL else {
      if !silentError {
        writeState = .failed(L10n.tr("尚未连接后端"))
      }
      return nil
    }
    return SubscriptionDownloadURLBuilder.downloadURL(
      baseURL: baseURL,
      kind: kind,
      name: name,
      target: target,
      options: options
    )
  }

  func refreshFlow(name: String) async {
    if let subscription = subscriptions.first(where: { $0.name == name }),
      !subscription.supportsRemoteFlowQuery
    {
      flowStates.removeValue(forKey: name)
      flowFetchedAt.removeValue(forKey: name)
      pendingFlowQueue.removeAll { $0 == name }
      return
    }
    if flowStates[name] == nil {
      flowStates[name] = .loading
    }
    let state = await fetchFlowState(name: name)
    flowStates[name] = state
    if case .available = state {
      flowFetchedAt[name] = nowProvider()
    }
    writeState = .succeeded(L10n.tr("流量信息已刷新"))
  }

  func refreshAllFlows() {
    enqueueFlows(
      subscriptions.filter(\.supportsRemoteFlowQuery).map(\.name),
      force: true
    )
    writeState = .succeeded(L10n.tr("正在刷新全部流量信息"))
  }

  /// 检查某条订阅的流量缓存是否在 TTL 内依然有效。
  func isFlowCacheValid(for name: String) -> Bool {
    guard case .available = flowStates[name],
      let fetchedAt = flowFetchedAt[name]
    else {
      return false
    }
    return nowProvider().timeIntervalSince(fetchedAt) < Self.flowCacheTTL
  }

  /// 可视区域按需懒加载单条订阅流量（受 10 分钟 TTL 与最多 5 路并发保护）。
  func requestFlowIfNeeded(for name: String, force: Bool = false) {
    guard subscriptions.contains(where: { $0.name == name && $0.supportsRemoteFlowQuery }) else {
      return
    }
    guard force || !isFlowCacheValid(for: name) else { return }
    enqueueFlows([name], force: force)
  }

  /// 带加载态保护的列表快捷预览，防止重复点击并在对应行尾展示加载指示器。
  func beginPreview(kind: SubscriptionResourceKind, name: String) async throws
    -> SubscriptionPreviewResult
  {
    let key = Self.previewKey(kind: kind, name: name)
    guard previewingKey == nil else {
      throw CancellationError()
    }
    previewingKey = key
    defer {
      if previewingKey == key {
        previewingKey = nil
      }
    }
    return try await preview(kind: kind, name: name)
  }

  func preview(kind: SubscriptionResourceKind, name: String) async throws
    -> SubscriptionPreviewResult
  {
    let route: SubscriptionsRoute =
      kind == .subscription ? .editSubscription(name) : .editCollection(name)
    return try await preview(detailDraft(for: route))
  }

  func preview(_ draft: SubscriptionDraft) async throws -> SubscriptionPreviewResult {
    guard let baseURL, let subscriptionService, let collectionService else {
      throw SubscriptionStoreError.missingConnection
    }
    switch draft.kind {
    case .subscription:
      return try await subscriptionService.preview(draft, baseURL: baseURL)
    case .collection:
      return try await collectionService.preview(draft, baseURL: baseURL)
    }
  }

  func nodeInfo(_ node: JSONValue) async throws -> NodeInfoResult {
    guard let baseURL, let subscriptionService else {
      throw SubscriptionStoreError.missingConnection
    }
    return try await subscriptionService.nodeInfo(node, baseURL: baseURL)
  }

  func reportWriteError(_ error: Error) {
    writeState = .failed(error.localizedDescription)
  }

  private var isFailure: Bool {
    if case .failed = loadState { return true }
    return false
  }

  private func persist(
    _ draft: SubscriptionDraft,
    successMessage: String = L10n.tr("保存成功")
  ) async -> Bool {
    guard validationIssue(for: draft) == nil else {
      writeState = .failed(L10n.tr("订阅数据校验失败"))
      return false
    }
    writeState = .submitting

    guard let baseURL, let subscriptionService, let collectionService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }

    do {
      switch draft.kind {
      case .subscription:
        let result =
          draft.originalName == nil
          ? try await subscriptionService.create(draft, baseURL: baseURL)
          : try await subscriptionService.update(draft, baseURL: baseURL)
        replaceSubscription(originalName: draft.originalName, with: result)
        if let originalName = draft.originalName, originalName != result.name {
          flowStates.removeValue(forKey: originalName)
          flowFetchedAt.removeValue(forKey: originalName)
          pendingFlowQueue.removeAll { $0 == originalName }
        }
        if result.supportsRemoteFlowQuery {
          loadFlow(for: result.name)
        } else {
          flowStates.removeValue(forKey: result.name)
          flowFetchedAt.removeValue(forKey: result.name)
          pendingFlowQueue.removeAll { $0 == result.name }
        }
      case .collection:
        let result =
          draft.originalName == nil
          ? try await collectionService.create(draft, baseURL: baseURL)
          : try await collectionService.update(draft, baseURL: baseURL)
        replaceCollection(originalName: draft.originalName, with: result)
      }
      loadState = .loaded
      writeState = .succeeded(successMessage)
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  private func matchesSearch(
    name: String,
    rawName: String,
    remark: String?,
    tags: [String]
  ) -> Bool {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return true }
    return name.localizedCaseInsensitiveContains(keyword)
      || rawName.localizedCaseInsensitiveContains(keyword)
      || (remark?.localizedCaseInsensitiveContains(keyword) == true)
      || tags.contains { $0.localizedCaseInsensitiveContains(keyword) }
  }

  private func replaceSubscription(originalName: String?, with value: Subscription) {
    if let originalName, let index = subscriptions.firstIndex(where: { $0.name == originalName }) {
      subscriptions[index] = value
    } else {
      subscriptions.append(value)
    }
  }

  private func replaceCollection(originalName: String?, with value: Collection) {
    if let originalName, let index = collections.firstIndex(where: { $0.name == originalName }) {
      collections[index] = value
    } else {
      collections.append(value)
    }
  }

  private func updateEmptyState() {
    loadState = subscriptions.isEmpty && collections.isEmpty ? .empty : .loaded
  }

  /// 清理已删除或关闭流量查询的订阅对应的旧流量缓存，完整保留仍有效且未过期的流量。
  private func pruneStaleFlowEntries() {
    let validNames = Set(subscriptions.filter(\.supportsRemoteFlowQuery).map(\.name))
    let staleKeys = flowFetchedAt.keys.filter { !validNames.contains($0) }
    for key in staleKeys {
      flowFetchedAt.removeValue(forKey: key)
      flowStates.removeValue(forKey: key)
    }
    pendingFlowQueue.removeAll { !validNames.contains($0) }
  }

  /// 首屏预取前若干条参与流量查询的订阅，避免百条订阅列表一次轰炸后端；其余条目随滚动 `onAppear` 按需懒加载。
  private func prefetchVisibleFlows(forceRefreshExpiredOnly: Bool) {
    let remoteNames = subscriptions.filter(\.supportsRemoteFlowQuery).map(\.name)
    let candidates = Array(remoteNames.prefix(Self.initialFlowPrefetchLimit))
    if forceRefreshExpiredOnly {
      let staleOrMissing = candidates.filter { !isFlowCacheValid(for: $0) }
      enqueueFlows(staleOrMissing, force: false)
    } else {
      enqueueFlows(candidates, force: false)
    }
  }

  /// 将待拉取的订阅名入队并按最多 5 路并发节流执行，严禁把未过期缓存重置为 `.loading`。
  private func enqueueFlows(_ names: [String], force: Bool) {
    var added = false
    for name in names {
      if !force && isFlowCacheValid(for: name) {
        continue
      }
      if inFlightFlowKeys.contains(name) || pendingFlowQueue.contains(name) {
        continue
      }
      if flowStates[name] == nil {
        flowStates[name] = .loading
      }
      pendingFlowQueue.append(name)
      added = true
    }
    guard added || !pendingFlowQueue.isEmpty else { return }
    startFlowPumpIfNeeded()
  }

  private func startFlowPumpIfNeeded() {
    guard flowTask == nil else { return }
    let contextAtStart = currentContextID
    flowTask = Task { [weak self] in
      guard let self else { return }
      let maxConcurrent = Self.maxConcurrentFlowRequests
      await withTaskGroup(of: (String, FlowState).self) { group in
        @MainActor
        func scheduleNext() {
          while self.inFlightFlowKeys.count < maxConcurrent,
            !self.pendingFlowQueue.isEmpty,
            !Task.isCancelled
          {
            let nextName = self.pendingFlowQueue.removeFirst()
            self.inFlightFlowKeys.insert(nextName)
            group.addTask { [weak self] in
              guard let self else { return (nextName, .failed) }
              return (nextName, await self.fetchFlowState(name: nextName))
            }
          }
        }

        scheduleNext()
        for await (name, state) in group {
          self.inFlightFlowKeys.remove(name)
          guard !Task.isCancelled, self.currentContextID == contextAtStart else { break }
          if self.subscriptions.contains(where: { $0.name == name && $0.supportsRemoteFlowQuery }) {
            self.flowStates[name] = state
            if case .available = state {
              self.flowFetchedAt[name] = self.nowProvider()
            }
          }
          scheduleNext()
        }
      }
      self.flowTask = nil
      if !Task.isCancelled,
        self.currentContextID == contextAtStart,
        !self.pendingFlowQueue.isEmpty
      {
        self.startFlowPumpIfNeeded()
      }
    }
  }

  private func loadFlow(for name: String) {
    enqueueFlows([name], force: true)
  }

  private func fetchFlowState(name: String) async -> FlowState {
    guard let baseURL, let subscriptionService else { return .unavailable }
    do {
      if let flow = try await subscriptionService.flow(name: name, baseURL: baseURL) {
        return .available(flow)
      }
      return .unavailable
    } catch NetworkError.canceled {
      return flowStates[name] ?? .unavailable
    } catch {
      return .failed
    }
  }
}

// MARK: - 标签排序与全局标签管理

extension SubscriptionsStore: ResourceTagManageable {
  var tagScope: ResourceTagScope { .subscriptions }

  var tagBindableResources: [ResourceTagBindableResource] {
    let subResources = subscriptions.map { sub in
      let trimmedDisplay = sub.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let title = (trimmedDisplay?.isEmpty == false ? trimmedDisplay! : sub.name)
      return ResourceTagBindableResource(
        id: Self.subscriptionTagResourceID(sub.name),
        title: title,
        subtitle: sub.source.title,
        systemImage: sub.source == .remote ? "link" : "doc.plaintext",
        tags: sub.tag ?? []
      )
    }
    let colResources = collections.map { col in
      let trimmedDisplay = col.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let title = (trimmedDisplay?.isEmpty == false ? trimmedDisplay! : col.name)
      return ResourceTagBindableResource(
        id: Self.collectionTagResourceID(col.name),
        title: title,
        subtitle: L10n.tr("组合订阅"),
        systemImage: "atom",
        tags: col.tag ?? [],
        linkedSubscriptionTags: col.subscriptionTags ?? []
      )
    }
    return subResources + colResources
  }

  static func subscriptionTagResourceID(_ name: String) -> String { "sub:\(name)" }
  static func collectionTagResourceID(_ name: String) -> String { "col:\(name)" }

  func selectTagFilter(_ tag: String) {
    listFilter = .tag(tag)
  }

  func reorderTags(from offsets: IndexSet, to destination: Int) {
    var reordered = tags
    reordered.move(fromOffsets: offsets, toOffset: destination)
    tagPreferences.saveOrder(reordered, for: .subscriptions, contextID: tagContextID)
  }

  func resetTagOrder() {
    tagPreferences.resetOrder(for: .subscriptions, contextID: tagContextID)
  }

  func createTag(
    _ rawTag: String,
    assigningTo resourceIDs: Set<String>
  ) async -> ResourceTagMutationResult {
    guard let tag = ResourceTags.normalizeSingle(rawTag) else {
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: 1,
        message: L10n.tr("标签名称不能为空、不能包含逗号且最多 %lld 个字符", Int64(ResourceTags.maxLength))
      )
    }
    guard !resourceIDs.isEmpty else {
      tagPreferences.addCustomTag(tag, for: .subscriptions, contextID: tagContextID)
      let message = L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    guard let baseURL, let subscriptionService, let collectionService else {
      tagPreferences.addCustomTag(tag, for: .subscriptions, contextID: tagContextID)
      let message = L10n.tr("尚未连接后端，已仅在本地创建标签「%@」", tag)
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: resourceIDs.count, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in subscriptions.indices {
      let sub = subscriptions[index]
      guard resourceIDs.contains(Self.subscriptionTagResourceID(sub.name)) else { continue }
      let nextTags = ResourceTags.adding(tag, to: sub.tag ?? [])
      guard nextTags != (sub.tag ?? []) else { continue }
      do {
        subscriptions[index] = try await subscriptionService.updateTags(
          name: sub.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    for index in collections.indices {
      let col = collections[index]
      guard resourceIDs.contains(Self.collectionTagResourceID(col.name)) else { continue }
      let nextTags = ResourceTags.adding(tag, to: col.tag ?? [])
      guard nextTags != (col.tag ?? []) else { continue }
      do {
        collections[index] = try await collectionService.updateTags(
          name: col.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    let message: String
    if failed == 0 {
      message = succeeded > 0 ? L10n.tr("已创建标签「%@」并关联 %lld 条订阅", tag, Int64(succeeded)) : L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("标签「%@」已创建：成功关联 %lld 条，失败 %lld 条", tag, Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func renameTag(from oldTag: String, to rawNewTag: String) async -> ResourceTagMutationResult {
    guard let newTag = ResourceTags.normalizeSingle(rawNewTag) else {
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: 1,
        message: L10n.tr("标签名称不能为空、不能包含逗号且最多 %lld 个字符", Int64(ResourceTags.maxLength))
      )
    }
    guard oldTag != newTag else {
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: L10n.tr("标签名称未变化"))
    }

    let affectedSubIndices = subscriptions.indices.filter {
      (subscriptions[$0].tag ?? []).contains(oldTag)
    }
    let affectedColIndices = collections.indices.filter {
      (collections[$0].tag ?? []).contains(oldTag)
        || (collections[$0].subscriptionTags ?? []).contains(oldTag)
    }

    if affectedSubIndices.isEmpty && affectedColIndices.isEmpty {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .subscriptions, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      let message = L10n.tr("已将标签重命名为「%@」", newTag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let subscriptionService, let collectionService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedSubIndices.count + affectedColIndices.count,
        message: message
      )
    }

    var succeeded = 0
    var failed = 0
    for index in affectedSubIndices {
      let sub = subscriptions[index]
      let nextTags = ResourceTags.replacing(oldTag, with: newTag, in: sub.tag ?? [])
      do {
        subscriptions[index] = try await subscriptionService.updateTags(
          name: sub.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    for index in affectedColIndices {
      let col = collections[index]
      let nextTags = ResourceTags.replacing(oldTag, with: newTag, in: col.tag ?? [])
      let hasLinked = (col.subscriptionTags ?? []).contains(oldTag)
      let nextLinked = hasLinked
        ? ResourceTags.replacing(oldTag, with: newTag, in: col.subscriptionTags ?? [])
        : nil
      do {
        collections[index] = try await collectionService.updateTags(
          name: col.name,
          tags: nextTags,
          subscriptionTags: nextLinked,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    let message: String
    if failed == 0 {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .subscriptions, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      message = L10n.tr("已将「%@」更新为「%@」（影响 %lld 条）", oldTag, newTag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("重命名部分失败：成功 %lld 条，失败 %lld 条", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func deleteTag(_ tag: String) async -> ResourceTagMutationResult {
    let affectedSubIndices = subscriptions.indices.filter {
      (subscriptions[$0].tag ?? []).contains(tag)
    }
    let affectedColIndices = collections.indices.filter {
      (collections[$0].tag ?? []).contains(tag)
        || (collections[$0].subscriptionTags ?? []).contains(tag)
    }

    if affectedSubIndices.isEmpty && affectedColIndices.isEmpty {
      tagPreferences.removeTag(tag, for: .subscriptions, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      let message = L10n.tr("已删除标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let subscriptionService, let collectionService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedSubIndices.count + affectedColIndices.count,
        message: message
      )
    }

    var succeeded = 0
    var failed = 0
    for index in affectedSubIndices {
      let sub = subscriptions[index]
      let nextTags = ResourceTags.removing(tag, from: sub.tag ?? [])
      do {
        subscriptions[index] = try await subscriptionService.updateTags(
          name: sub.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    for index in affectedColIndices {
      let col = collections[index]
      let nextTags = ResourceTags.removing(tag, from: col.tag ?? [])
      let hasLinked = (col.subscriptionTags ?? []).contains(tag)
      let nextLinked = hasLinked
        ? ResourceTags.removing(tag, from: col.subscriptionTags ?? [])
        : nil
      do {
        collections[index] = try await collectionService.updateTags(
          name: col.name,
          tags: nextTags,
          subscriptionTags: nextLinked,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    let message: String
    if failed == 0 {
      tagPreferences.removeTag(tag, for: .subscriptions, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      message = L10n.tr("已删除标签「%@」（已从 %lld 条订阅移除）", tag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("删除标签部分失败：成功 %lld 条，失败 %lld 条", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func updateTagAssignments(
    for tag: String,
    assignedResourceIDs: Set<String>
  ) async -> ResourceTagMutationResult {
    guard let baseURL, let subscriptionService, let collectionService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 1, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in subscriptions.indices {
      let sub = subscriptions[index]
      let resourceID = Self.subscriptionTagResourceID(sub.name)
      let currentlyHas = (sub.tag ?? []).contains(tag)
      let shouldHave = assignedResourceIDs.contains(resourceID)
      guard currentlyHas != shouldHave else { continue }
      let nextTags = shouldHave
        ? ResourceTags.adding(tag, to: sub.tag ?? [])
        : ResourceTags.removing(tag, from: sub.tag ?? [])
      do {
        subscriptions[index] = try await subscriptionService.updateTags(
          name: sub.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    for index in collections.indices {
      let col = collections[index]
      let resourceID = Self.collectionTagResourceID(col.name)
      let currentlyHas = (col.tag ?? []).contains(tag)
      let shouldHave = assignedResourceIDs.contains(resourceID)
      guard currentlyHas != shouldHave else { continue }
      let nextTags = shouldHave
        ? ResourceTags.adding(tag, to: col.tag ?? [])
        : ResourceTags.removing(tag, from: col.tag ?? [])
      do {
        collections[index] = try await collectionService.updateTags(
          name: col.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    if assignedResourceIDs.isEmpty {
      tagPreferences.addCustomTag(tag, for: .subscriptions, contextID: tagContextID)
    }

    let message: String
    if failed == 0 {
      message = succeeded > 0 ? L10n.tr("已更新「%@」的关联条目（变更 %lld 条）", tag, Int64(succeeded)) : L10n.tr("关联条目未变化")
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("更新关联部分失败：成功 %lld 条，失败 %lld 条", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  /// 旧后端兜底：将多个源标签逐条合并到目标标签（同时覆盖单条订阅、组合订阅及其 `subscriptionTags`）。
  func mergeTags(sources: [String], into target: String) async -> ResourceTagMutationResult {
    guard let normalizedTarget = ResourceTags.normalizeSingle(target) else {
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: 1,
        message: L10n.tr("标签名称不能为空、不能包含逗号且最多 %lld 个字符", Int64(ResourceTags.maxLength))
      )
    }
    let normalizedSources = orderedUniqueTags([sources]).filter { $0 != normalizedTarget }
    guard !normalizedSources.isEmpty else {
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: 1,
        message: L10n.tr("请至少选择一个与目标标签不同的待合并标签")
      )
    }
    let sourceSet = Set(normalizedSources)
    let affectedSubIndices = subscriptions.indices.filter { index in
      (subscriptions[index].tag ?? []).contains { sourceSet.contains($0) }
    }
    let affectedColIndices = collections.indices.filter { index in
      (collections[index].tag ?? []).contains { sourceSet.contains($0) }
        || (collections[index].subscriptionTags ?? []).contains { sourceSet.contains($0) }
    }

    if affectedSubIndices.isEmpty && affectedColIndices.isEmpty {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      let message = L10n.tr("已合并标签至「%@」", normalizedTarget)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let subscriptionService, let collectionService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedSubIndices.count + affectedColIndices.count,
        message: message
      )
    }

    var succeeded = 0
    var failed = 0
    for index in affectedSubIndices {
      let sub = subscriptions[index]
      let nextTags = ResourceTags.replacing(
        sources: normalizedSources,
        with: normalizedTarget,
        in: sub.tag ?? []
      )
      do {
        subscriptions[index] = try await subscriptionService.updateTags(
          name: sub.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }
    for index in affectedColIndices {
      let col = collections[index]
      let nextTags = ResourceTags.replacing(
        sources: normalizedSources,
        with: normalizedTarget,
        in: col.tag ?? []
      )
      let hasLinked = (col.subscriptionTags ?? []).contains { sourceSet.contains($0) }
      let nextLinked = hasLinked
        ? ResourceTags.replacing(
          sources: normalizedSources,
          with: normalizedTarget,
          in: col.subscriptionTags ?? []
        )
        : nil
      do {
        collections[index] = try await collectionService.updateTags(
          name: col.name,
          tags: nextTags,
          subscriptionTags: nextLinked,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    let message: String
    if failed == 0 {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      message = L10n.tr("合并成功，已更新 %lld 条订阅", Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("合并标签部分失败：成功 %lld 条，失败 %lld 条", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  /// 全局标签变更成功后立即转换内存条目与当前 `listFilter`，确保远端刷新失败时绝不回滚已保存结果。
  func applyTagMutationLocally(_ mutation: TagMutation) {
    for index in subscriptions.indices {
      if let current = subscriptions[index].tag {
        let next = ResourceTags.transform(current, mutation: mutation)
        if next != current {
          subscriptions[index].tag = next
        }
      }
    }
    for index in collections.indices {
      if let current = collections[index].tag {
        let next = ResourceTags.transform(current, mutation: mutation)
        if next != current {
          collections[index].tag = next
        }
      }
      if let currentLinked = collections[index].subscriptionTags {
        let nextLinked = ResourceTags.transform(currentLinked, mutation: mutation)
        if nextLinked != currentLinked {
          collections[index].subscriptionTags = nextLinked
        }
      }
    }
    syncFilterAfterTagMutation(mutation)
  }

  private func syncFilterAfterTagMutation(_ mutation: TagMutation) {
    guard case .tag(let currentTag) = listFilter else { return }
    let transformed = ResourceTags.transform([currentTag], mutation: mutation)
    listFilter = transformed.first.map(ListFilter.tag) ?? .all
  }
}

enum SubscriptionStoreError: LocalizedError {
  case missingConnection

  var errorDescription: String? {
    L10n.tr("尚未连接后端")
  }
}
