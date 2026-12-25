import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class SharesStore {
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

  enum ListFilter: Equatable, Hashable, Sendable {
    case all
    case untagged
    case tag(String)
  }

  struct ArchivedUndoToken: Equatable, Sendable {
    let displayTitle: String
    let name: String
    let archiveID: String?
  }

  private(set) var loadState: LoadState = .idle
  private(set) var writeState: WriteState = .ready
  private(set) var batchProgress: BatchOperationProgress?
  private(set) var vaporizingIDs = Set<String>()
  private(set) var shares: [ShareRecord] = []
  private(set) var subscriptions: [Subscription] = []
  private(set) var collections: [Collection] = []
  private(set) var files: [FileDefinition] = []
  private(set) var loadedContextID: String?
  private(set) var needsReload = false
  var searchText = ""
  var listFilter: ListFilter = .all
  var selectedIDs = Set<String>()
  var isSelectionMode = false

  var selectedTag: String? {
    get {
      if case .tag(let tag) = listFilter { return tag }
      return nil
    }
    set {
      listFilter = newValue.map(ListFilter.tag) ?? .all
    }
  }

  @ObservationIgnored private var shareService: ShareService?
  @ObservationIgnored private var subscriptionService: SubscriptionService?
  @ObservationIgnored private var collectionService: CollectionService?
  @ObservationIgnored private var fileService: FileService?
  @ObservationIgnored private var archiveService: ArchiveService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var shareBaseURL: URL?
  @ObservationIgnored private var secretPath: String?
  @ObservationIgnored private var currentContextID: String?
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
  }

  var filteredShares: [ShareRecord] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return shares.filter { share in
      let matchesSearch =
        keyword.isEmpty
        || share.name.localizedCaseInsensitiveContains(keyword)
        || share.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (share.remark?.localizedCaseInsensitiveContains(keyword) == true)
        || (share.token?.localizedCaseInsensitiveContains(keyword) == true)
      let matchesTag: Bool
      switch listFilter {
      case .all:
        matchesTag = true
      case .untagged:
        matchesTag = (share.tag ?? []).isEmpty
      case .tag(let tag):
        matchesTag = (share.tag ?? []).contains(tag)
      }
      return matchesSearch && matchesTag
    }
  }

  private var discoveredTags: [String] {
    orderedUniqueTags(shares.map { $0.tag ?? [] })
  }

  private var tagContextID: String? {
    currentContextID ?? baseURL?.absoluteString
  }

  var tags: [String] {
    tagPreferences.orderedTags(
      for: .shares,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasCustomTagOrder: Bool {
    tagPreferences.hasCustomOrder(
      for: .shares,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasUntaggedShares: Bool {
    shares.contains { ($0.tag ?? []).isEmpty }
  }

  var expiredCount: Int {
    filteredShares.filter(\.isExpired).count
  }

  var isFiltering: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || listFilter != .all
  }

  func clearFilters() {
    searchText = ""
    listFilter = .all
  }

  var selectedCount: Int { selectedIDs.count }

  var isRunningBatchOperation: Bool {
    batchProgress != nil
  }

  var visibleSelectionIDs: Set<String> {
    Set(filteredShares.map(\.id))
  }

  var isAllFilteredSelected: Bool {
    let visible = visibleSelectionIDs
    return !visible.isEmpty && visible.isSubset(of: selectedIDs)
  }

  func configure(
    client: any APIClient,
    baseURL: URL?,
    shareBaseURL: URL? = nil,
    secretPath: String? = nil
  ) {
    shares = []
    subscriptions = []
    collections = []
    files = []
    selectedIDs = []
    isSelectionMode = false
    vaporizingIDs.removeAll()
    batchProgress = nil
    loadState = .idle
    writeState = .ready
    loadedContextID = nil
    currentContextID = nil
    needsReload = false
    self.baseURL = baseURL
    self.shareBaseURL = shareBaseURL
    self.secretPath = secretPath
    shareService = ShareService(client: client)
    subscriptionService = SubscriptionService(client: client)
    collectionService = CollectionService(client: client)
    fileService = FileService(client: client)
    archiveService = ArchiveService(client: client)
  }

  func bindContext(
    _ contextID: String,
    client: any APIClient,
    baseURL: URL?,
    shareBaseURL: URL? = nil,
    secretPath: String? = nil
  ) {
    if currentContextID == contextID {
      self.baseURL = baseURL
      self.shareBaseURL = shareBaseURL
      self.secretPath = secretPath
      shareService = ShareService(client: client)
      subscriptionService = SubscriptionService(client: client)
      collectionService = CollectionService(client: client)
      fileService = FileService(client: client)
      archiveService = ArchiveService(client: client)
      return
    }
    configure(
      client: client,
      baseURL: baseURL,
      shareBaseURL: shareBaseURL,
      secretPath: secretPath
    )
    currentContextID = contextID
  }

  func markNeedsReload() {
    needsReload = true
  }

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
    guard force || loadState == .idle || isFailed else { return }
    let hadLoadedBefore = loadState == .loaded || loadState == .empty || loadState == .refreshing
    guard
      let baseURL,
      let shareService,
      let subscriptionService,
      let collectionService,
      let fileService
    else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    if !silent && !hadLoadedBefore && shares.isEmpty {
      loadState = .loading
    } else if hadLoadedBefore {
      loadState = .refreshing
    }
    do {
      async let shares = shareService.list(baseURL: baseURL)
      async let subscriptions = subscriptionService.list(baseURL: baseURL)
      async let collections = collectionService.list(baseURL: baseURL)
      async let files = fileService.summaries(baseURL: baseURL)
      self.shares = try await shares
      self.subscriptions = (try? await subscriptions) ?? []
      self.collections = (try? await collections) ?? []
      self.files = (try? await files) ?? []
      loadedContextID = currentContextID
      needsReload = false
      updateEmptyState()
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

  func draft(for route: SharesRoute) throws -> ShareDraft {
    switch route {
    case .create:
      var draft = ShareDraft()
      draft.sourceName = sourceNames(for: draft.type).first ?? ""
      return draft
    case .createSource(let type, let name):
      var draft = ShareDraft()
      draft.type = type
      draft.sourceName = name
      return draft
    case .edit(let type, let name, let token):
      guard
        let share = shares.first(where: {
          $0.type == type && $0.name == name && $0.token == token
        })
      else {
        throw SharesStoreError.missingResource
      }
      return ShareDraft(share: share)
    }
  }

  func save(_ draft: ShareDraft) async -> URL? {
    guard draft.isValid, isTokenUnique(draft) else {
      writeState = .failed(L10n.tr("来源、失效方式或 Token 无效，或 Token 已被使用"))
      return nil
    }
    writeState = .submitting
    guard let baseURL, let shareService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }

    var deletedOriginal = false
    do {
      if let originalToken = draft.originalToken,
        let originalType = draft.originalType,
        let originalName = draft.originalName
      {
        try await shareService.delete(
          token: originalToken,
          type: originalType,
          name: originalName,
          mode: nil,
          baseURL: baseURL
        )
        deletedOriginal = true
      }
      let result = try await shareService.create(draft, baseURL: baseURL)
      await load(force: true)
      let url = makePublicURL(
        type: draft.type,
        name: draft.normalizedSourceName,
        token: result.token
      )
      if url != nil {
        writeState = .succeeded(L10n.tr("分享已保存并复制链接"))
      } else if let issue = sharePublicURLIssue {
        writeState = .succeeded(L10n.tr("分享已保存，但%@", issue))
      } else {
        writeState = .succeeded(L10n.tr("分享已保存"))
      }
      return url
    } catch {
      writeState = .failed(
        deletedOriginal
          ? L10n.tr("旧分享已删除，但新分享创建失败，请保留当前页面并重试：%@", error.localizedDescription)
          : error.localizedDescription
      )
      return nil
    }
  }

  @discardableResult
  func delete(_ share: ShareRecord, mode: DeleteMode) async -> ArchivedUndoToken? {
    guard let token = share.token else {
      writeState = .failed(L10n.tr("分享缺少 Token，无法删除"))
      return nil
    }
    writeState = .submitting
    guard let baseURL, let shareService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      try await shareService.delete(
        token: token,
        type: share.type,
        name: share.name,
        mode: mode,
        baseURL: baseURL
      )
      vaporizingIDs.insert(share.id)
      try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        shares.removeAll { $0.id == share.id }
      }
      vaporizingIDs.remove(share.id)
      selectedIDs.remove(share.id)
      updateEmptyState()
      writeState = .succeeded(mode == .archive ? L10n.tr("已移到归档") : L10n.tr("已永久删除"))
      guard mode == .archive else { return nil }
      var latestArchiveID: String?
      if let archiveService, let entries = try? await archiveService.list(baseURL: baseURL) {
        latestArchiveID =
          entries
          .filter { $0.itemType == .share && $0.name == share.name }
          .sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
          .first?.id
      }
      return ArchivedUndoToken(
        displayTitle: share.displayTitle,
        name: share.name,
        archiveID: latestArchiveID
      )
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  @discardableResult
  func restoreArchived(_ token: ArchivedUndoToken) async -> Bool {
    guard let baseURL, let archiveService, let archiveID = token.archiveID else {
      writeState = .failed(L10n.tr("未找到对应归档条目，请前往归档回收站手动恢复"))
      return false
    }
    writeState = .submitting
    do {
      _ = try await archiveService.restore(id: archiveID, baseURL: baseURL)
      await load(force: true)
      writeState = .succeeded(L10n.tr("已恢复「%@」", token.displayTitle))
      return true
    } catch {
      writeState = .failed(L10n.tr("恢复归档失败：%@", error.localizedDescription))
      return false
    }
  }

  @discardableResult
  func deleteSelected(mode: DeleteMode) async -> Int {
    guard !isRunningBatchOperation else { return 0 }
    let selected = shares.filter { selectedIDs.contains($0.id) }
    guard !selected.isEmpty else { return 0 }

    writeState = .submitting
    guard let baseURL, let shareService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return 0
    }

    let progressTitle = mode == .archive ? L10n.tr("正在归档分享…") : L10n.tr("正在永久删除分享…")
    let progressStyle: BatchOperationProgress.Style = mode == .archive ? .primary : .danger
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
        shares.removeAll { readySet.contains($0.id) }
      }
      vaporizingIDs.subtract(readySet)
    }

    defer {
      batchProgress = nil
      vaporizingIDs.removeAll()
    }

    for share in selected {
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: share.displayTitle,
        style: progressStyle
      )
      if let token = share.token {
        do {
          try await shareService.delete(
            token: token,
            type: share.type,
            name: share.name,
            mode: mode,
            baseURL: baseURL
          )
          succeeded += 1
          vaporizingIDs.insert(share.id)
          selectedIDs.remove(share.id)
          pendingCollapse.append((
            id: share.id,
            readyAt: clock.now.advanced(by: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
          ))
        } catch {
          // 单条失败不中断剩余批量操作
        }
      }
      flushReadyRemovals(forceAll: false)
      completed += 1
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: share.displayTitle,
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

    selectedIDs.removeAll()
    isSelectionMode = false
    updateEmptyState()

    let actionLabel = mode == .archive ? L10n.tr("已归档") : L10n.tr("已永久删除")
    writeState =
      succeeded == selected.count
      ? .succeeded(L10n.tr("%@ %lld 条分享", actionLabel, Int64(succeeded)))
      : .failed(L10n.tr("批量处理完成：成功 %lld 条，失败 %lld 条", Int64(succeeded), Int64(selected.count - succeeded)))
    return succeeded
  }

  func move(
    type: ShareResourceType,
    from offsets: IndexSet,
    to destination: Int
  ) async {
    guard !isFiltering else { return }
    var group = shares.filter { $0.type == type }
    group.move(fromOffsets: offsets, toOffset: destination)
    var iterator = group.makeIterator()
    for index in shares.indices where shares[index].type == type {
      if let next = iterator.next() { shares[index] = next }
    }
    guard let baseURL, let shareService else { return }
    do {
      shares = try await shareService.sort(ids: shares.map(\.id), baseURL: baseURL)
    } catch {
      writeState = .failed(L10n.tr("分享排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  func toggleSelection(_ share: ShareRecord) {
    if selectedIDs.contains(share.id) {
      selectedIDs.remove(share.id)
    } else {
      selectedIDs.insert(share.id)
    }
  }

  func toggleSelectAll() {
    let visibleIDs = Set(filteredShares.map(\.id))
    if visibleIDs.isSubset(of: selectedIDs) {
      selectedIDs.subtract(visibleIDs)
    } else {
      selectedIDs.formUnion(visibleIDs)
    }
  }

  func selectExpired() {
    selectedIDs.formUnion(filteredShares.filter(\.isExpired).map(\.id))
  }

  func exitSelectionMode() {
    selectedIDs.removeAll()
    isSelectionMode = false
  }

  func sourceNames(for type: ShareResourceType) -> [String] {
    switch type {
    case .subscription: subscriptions.map(\.name)
    case .collection: collections.map(\.name)
    case .file: files.map(\.name)
    case .unknown: []
    }
  }

  func sourceDisplayName(for type: ShareResourceType, name: String) -> String {
    switch type {
    case .subscription:
      subscriptions.first { $0.name == name }?.displayName ?? name
    case .collection:
      collections.first { $0.name == name }?.displayName ?? name
    case .file:
      files.first { $0.name == name }?.displayName ?? name
    case .unknown:
      name
    }
  }

  func publicURL(for share: ShareRecord) -> URL? {
    exportURL(for: share, target: .universal, options: .init())
  }

  /// 生成优先基于 `shareBaseURL` 的 14 客户端分享导出链接。
  func exportURL(
    for share: ShareRecord,
    target: ExportTarget = .universal,
    options: SubscriptionDownloadOptions = .init()
  ) -> URL? {
    guard let baseURL = publicBaseURL else { return nil }
    return share.publicURL(baseURL: baseURL, target: target, options: options)
  }

  /// 拉取指定分享链接的原始导出文本，用于 `ShareExportSheet` 的应用内原文预览。
  func fetchExportPreview(
    for share: ShareRecord,
    target: ExportTarget = .universal,
    options: SubscriptionDownloadOptions = .init()
  ) async throws -> String {
    guard let shareService else {
      throw SubscriptionStoreError.missingConnection
    }
    guard let resolvedBaseURL = publicBaseURL else {
      if let issue = sharePublicURLIssue {
        throw SharesStoreError.publicURLUnavailable(issue)
      }
      throw SubscriptionStoreError.missingConnection
    }
    let file = try await shareService.download(
      share: share,
      target: target,
      options: options,
      publicBaseURL: resolvedBaseURL
    )
    if let text = String(data: file.data, encoding: .utf8) {
      return text
    }
    return file.data.base64EncodedString()
  }

  /// 编辑器实时预览分享链接（若未填写自定义 Token 且非编辑态则返回 nil）。
  func previewPublicURL(for draft: ShareDraft) -> URL? {
    guard !draft.normalizedSourceName.isEmpty, let baseURL = publicBaseURL else { return nil }
    let resolvedToken =
      draft.normalizedToken.isEmpty ? (draft.originalToken ?? "") : draft.normalizedToken
    guard !resolvedToken.isEmpty else { return nil }
    return ShareRecord(
      type: draft.type,
      name: draft.normalizedSourceName,
      token: resolvedToken
    ).publicURL(baseURL: baseURL)
  }

  func isTokenDuplicate(_ draft: ShareDraft) -> Bool {
    !isTokenUnique(draft)
  }

  func clearWriteState() {
    writeState = .ready
  }

  func reportSuccess(_ message: String) {
    writeState = .succeeded(message)
  }

  private var isFailed: Bool {
    if case .failed = loadState { return true }
    return false
  }

  /// 若当前无法安全生成公开分享链接（例如未设独立分享地址且后端 `SUB_STORE_FRONTEND_BACKEND_PATH` 异常），返回明确提示文案。
  var sharePublicURLIssue: String? {
    switch SharePublicURLResolver.resolvePublicBaseURL(
      baseURL: baseURL,
      shareBaseURL: shareBaseURL,
      secretPath: secretPath
    ) {
    case .success:
      nil
    case .failure(.invalidSecretPath):
      SharePublicURLError.invalidSecretPath.localizedDescription
    case .failure(.missingBaseURL):
      nil
    }
  }

  private var publicBaseURL: URL? {
    try? SharePublicURLResolver.resolvePublicBaseURL(
      baseURL: baseURL,
      shareBaseURL: shareBaseURL,
      secretPath: secretPath
    ).get()
  }

  private func makePublicURL(
    type: ShareResourceType,
    name: String,
    token: String
  ) -> URL? {
    guard let baseURL = publicBaseURL else { return nil }
    return ShareRecord(type: type, name: name, token: token).publicURL(baseURL: baseURL)
  }

  private func isTokenUnique(_ draft: ShareDraft) -> Bool {
    guard !draft.normalizedToken.isEmpty else { return true }
    return !shares.contains {
      $0.token == draft.normalizedToken && $0.token != draft.originalToken
    }
  }

  private func updateEmptyState() {
    loadState = shares.isEmpty ? .empty : .loaded
  }

  /// 通过删除旧 Token 并以相同配置重建来更新分享标签（后端 `/api/token` 暂无 PATCH 接口），并尽力维持原排序。
  private func updateShareTags(_ updates: [(share: ShareRecord, nextTags: [String])]) async -> (
    succeeded: Int, failed: Int
  ) {
    guard let baseURL, let shareService else {
      return (0, updates.count)
    }
    let originalIDs = shares.map(\.id)
    var succeeded = 0
    var failed = 0

    for item in updates {
      let share = item.share
      guard let originalToken = share.token, !originalToken.isEmpty else {
        failed += 1
        continue
      }
      var draft = ShareDraft(share: share)
      draft.tags = ResourceTags.format(item.nextTags)
      guard draft.isValid else {
        failed += 1
        continue
      }
      do {
        try await shareService.delete(
          token: originalToken,
          type: share.type,
          name: share.name,
          mode: nil,
          baseURL: baseURL
        )
        _ = try await shareService.create(draft, baseURL: baseURL)
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    if succeeded > 0 {
      if let refreshed = try? await shareService.list(baseURL: baseURL) {
        let currentIDs = Set(refreshed.map(\.id))
        let desiredOrder = originalIDs.filter { currentIDs.contains($0) }
          + refreshed.map(\.id).filter { !originalIDs.contains($0) }
        if desiredOrder != refreshed.map(\.id),
          let sorted = try? await shareService.sort(ids: desiredOrder, baseURL: baseURL)
        {
          shares = sorted
        } else {
          shares = refreshed
        }
      }
    }
    return (succeeded, failed)
  }
}

// MARK: - 标签排序与全局标签管理

extension SharesStore: ResourceTagManageable {
  var tagScope: ResourceTagScope { .shares }

  var tagBindableResources: [ResourceTagBindableResource] {
    shares.map { share in
      ResourceTagBindableResource(
        id: share.id,
        title: share.displayTitle,
        subtitle: share.type.title,
        systemImage: share.type.systemImage,
        tags: share.tag ?? []
      )
    }
  }

  func selectTagFilter(_ tag: String) {
    listFilter = .tag(tag)
  }

  func reorderTags(from offsets: IndexSet, to destination: Int) {
    var reordered = tags
    reordered.move(fromOffsets: offsets, toOffset: destination)
    tagPreferences.saveOrder(reordered, for: .shares, contextID: tagContextID)
  }

  func resetTagOrder() {
    tagPreferences.resetOrder(for: .shares, contextID: tagContextID)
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
      tagPreferences.addCustomTag(tag, for: .shares, contextID: tagContextID)
      let message = L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    let updates: [(ShareRecord, [String])] = shares.compactMap { share in
      guard resourceIDs.contains(share.id) else { return nil }
      let nextTags = ResourceTags.adding(tag, to: share.tag ?? [])
      guard nextTags != (share.tag ?? []) else { return nil }
      return (share, nextTags)
    }
    guard !updates.isEmpty else {
      let message = L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    let outcome = await updateShareTags(updates)
    let message: String
    if outcome.failed == 0 {
      message = L10n.tr("已创建标签「%@」并关联 %lld 条分享", tag, Int64(outcome.succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("标签「%@」已创建：成功关联 %lld 条，失败 %lld 条", tag, Int64(outcome.succeeded), Int64(outcome.failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(
      succeededCount: outcome.succeeded,
      failedCount: outcome.failed,
      message: message
    )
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

    let updates: [(ShareRecord, [String])] = shares.compactMap { share in
      guard (share.tag ?? []).contains(oldTag) else { return nil }
      let nextTags = ResourceTags.replacing(oldTag, with: newTag, in: share.tag ?? [])
      return (share, nextTags)
    }

    if updates.isEmpty {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .shares, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      let message = L10n.tr("已将标签重命名为「%@」", newTag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    let outcome = await updateShareTags(updates)
    let message: String
    if outcome.failed == 0 {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .shares, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      message = L10n.tr("已将「%@」更新为「%@」（影响 %lld 条分享）", oldTag, newTag, Int64(outcome.succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("重命名部分失败：成功 %lld 条，失败 %lld 条", Int64(outcome.succeeded), Int64(outcome.failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(
      succeededCount: outcome.succeeded,
      failedCount: outcome.failed,
      message: message
    )
  }

  func deleteTag(_ tag: String) async -> ResourceTagMutationResult {
    let updates: [(ShareRecord, [String])] = shares.compactMap { share in
      guard (share.tag ?? []).contains(tag) else { return nil }
      let nextTags = ResourceTags.removing(tag, from: share.tag ?? [])
      return (share, nextTags)
    }

    if updates.isEmpty {
      tagPreferences.removeTag(tag, for: .shares, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      let message = L10n.tr("已删除标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    let outcome = await updateShareTags(updates)
    let message: String
    if outcome.failed == 0 {
      tagPreferences.removeTag(tag, for: .shares, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      message = L10n.tr("已删除标签「%@」（已从 %lld 条分享移除）", tag, Int64(outcome.succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("删除标签部分失败：成功 %lld 条，失败 %lld 条", Int64(outcome.succeeded), Int64(outcome.failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(
      succeededCount: outcome.succeeded,
      failedCount: outcome.failed,
      message: message
    )
  }

  func updateTagAssignments(
    for tag: String,
    assignedResourceIDs: Set<String>
  ) async -> ResourceTagMutationResult {
    let updates: [(ShareRecord, [String])] = shares.compactMap { share in
      let currentlyHas = (share.tag ?? []).contains(tag)
      let shouldHave = assignedResourceIDs.contains(share.id)
      guard currentlyHas != shouldHave else { return nil }
      let nextTags = shouldHave
        ? ResourceTags.adding(tag, to: share.tag ?? [])
        : ResourceTags.removing(tag, from: share.tag ?? [])
      return (share, nextTags)
    }

    if updates.isEmpty {
      if assignedResourceIDs.isEmpty {
        tagPreferences.addCustomTag(tag, for: .shares, contextID: tagContextID)
      }
      let message = L10n.tr("关联分享未变化")
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    let outcome = await updateShareTags(updates)
    if assignedResourceIDs.isEmpty {
      tagPreferences.addCustomTag(tag, for: .shares, contextID: tagContextID)
    }

    let message: String
    if outcome.failed == 0 {
      message = L10n.tr("已更新「%@」的关联分享（变更 %lld 条）", tag, Int64(outcome.succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("更新关联部分失败：成功 %lld 条，失败 %lld 条", Int64(outcome.succeeded), Int64(outcome.failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(
      succeededCount: outcome.succeeded,
      failedCount: outcome.failed,
      message: message
    )
  }

  /// 旧后端兜底：将多个源标签逐条合并到目标标签（通过 delete + create 重建并保序）。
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
    let updates: [(ShareRecord, [String])] = shares.compactMap { share in
      guard (share.tag ?? []).contains(where: { sourceSet.contains($0) }) else { return nil }
      let nextTags = ResourceTags.replacing(
        sources: normalizedSources,
        with: normalizedTarget,
        in: share.tag ?? []
      )
      return (share, nextTags)
    }
    if updates.isEmpty {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      let message = L10n.tr("已合并标签至「%@」", normalizedTarget)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    let outcome = await updateShareTags(updates)
    let message: String
    if outcome.failed == 0 {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      message = L10n.tr("合并成功，已更新 %lld 条分享", Int64(outcome.succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("合并标签部分失败：成功 %lld 条，失败 %lld 条", Int64(outcome.succeeded), Int64(outcome.failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(
      succeededCount: outcome.succeeded,
      failedCount: outcome.failed,
      message: message
    )
  }

  /// 全局标签变更成功后立即转换内存条目与当前 `listFilter`。
  func applyTagMutationLocally(_ mutation: TagMutation) {
    for index in shares.indices {
      if let current = shares[index].tag {
        let next = ResourceTags.transform(current, mutation: mutation)
        if next != current {
          shares[index].tag = next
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

enum SharesStoreError: LocalizedError {
  case missingResource
  case publicURLUnavailable(String)

  var errorDescription: String? {
    switch self {
    case .missingResource:
      L10n.tr("分享不存在或已被删除")
    case .publicURLUnavailable(let message):
      message
    }
  }
}
