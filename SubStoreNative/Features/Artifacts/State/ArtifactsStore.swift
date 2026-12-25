import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class ArtifactsStore {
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

  enum SyncState: Equatable {
    case idle
    case running(name: String?, completed: Int, total: Int)
    case finished(ArtifactSyncSummary)
  }

  enum ListFilter: Equatable, Hashable, Sendable {
    case all
    case untagged
    case tag(String)
  }

  struct ArchivedUndoToken: Equatable, Sendable {
    let name: String
    let archiveID: String?
  }

  private(set) var loadState: LoadState = .idle
  private(set) var writeState: WriteState = .ready
  private(set) var batchProgress: BatchOperationProgress?
  private(set) var vaporizingNames = Set<String>()
  private(set) var syncState: SyncState = .idle
  private(set) var artifacts: [Artifact] = []
  private(set) var subscriptions: [Subscription] = []
  private(set) var collections: [Collection] = []
  private(set) var files: [FileDefinition] = []
  private(set) var loadedContextID: String?
  private(set) var needsReload = false
  var searchText = ""
  var listFilter: ListFilter = .all
  var isSelectionMode = false
  var selectedNames = Set<String>()

  var selectedTag: String? {
    get {
      if case .tag(let tag) = listFilter { return tag }
      return nil
    }
    set {
      listFilter = newValue.map(ListFilter.tag) ?? .all
    }
  }

  @ObservationIgnored private var artifactService: ArtifactService?
  @ObservationIgnored private var subscriptionService: SubscriptionService?
  @ObservationIgnored private var collectionService: CollectionService?
  @ObservationIgnored private var fileService: FileService?
  @ObservationIgnored private var archiveService: ArchiveService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var currentContextID: String?
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
  }

  var filteredArtifacts: [Artifact] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return artifacts.filter { artifact in
      let matchesSearch =
        keyword.isEmpty
        || artifact.name.localizedCaseInsensitiveContains(keyword)
        || artifact.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (artifact.remark?.localizedCaseInsensitiveContains(keyword) == true)
        || (artifact.source?.localizedCaseInsensitiveContains(keyword) == true)
      let matchesTag: Bool
      switch listFilter {
      case .all:
        matchesTag = true
      case .untagged:
        matchesTag = (artifact.tag ?? []).isEmpty
      case .tag(let tag):
        matchesTag = (artifact.tag ?? []).contains(tag)
      }
      return matchesSearch && matchesTag
    }
  }

  private var discoveredTags: [String] {
    orderedUniqueTags(artifacts.map { $0.tag ?? [] })
  }

  private var tagContextID: String? {
    currentContextID ?? baseURL?.absoluteString
  }

  var tags: [String] {
    tagPreferences.orderedTags(
      for: .artifacts,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasCustomTagOrder: Bool {
    tagPreferences.hasCustomOrder(
      for: .artifacts,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasUntaggedArtifacts: Bool {
    artifacts.contains { ($0.tag ?? []).isEmpty }
  }

  var isFiltering: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || listFilter != .all
  }

  var selectedCount: Int {
    selectedNames.count
  }

  var isRunningBatchOperation: Bool {
    batchProgress != nil
  }

  var visibleSelectionNames: Set<String> {
    Set(filteredArtifacts.map(\.name))
  }

  var isAllFilteredSelected: Bool {
    let visible = visibleSelectionNames
    return !visible.isEmpty && visible.isSubset(of: selectedNames)
  }

  func clearFilters() {
    searchText = ""
    listFilter = .all
  }

  func toggleSelection(_ artifact: Artifact) {
    if selectedNames.contains(artifact.name) {
      selectedNames.remove(artifact.name)
    } else {
      selectedNames.insert(artifact.name)
    }
  }

  func toggleSelectAll() {
    let visible = visibleSelectionNames
    guard !visible.isEmpty else { return }
    if visible.isSubset(of: selectedNames) {
      selectedNames.subtract(visible)
    } else {
      selectedNames.formUnion(visible)
    }
  }

  func exitSelectionMode() {
    selectedNames.removeAll()
    isSelectionMode = false
  }

  var cloudRepositoryURL: URL? {
    if let raw = artifacts.compactMap(\.url).first(where: { !$0.isEmpty }),
      let url = URL(string: raw),
      let host = url.host
    {
      if host.contains("githubusercontent.com") {
        let components = url.pathComponents.filter { $0 != "/" }
        if let owner = components.first {
          return URL(string: "https://gist.github.com/\(owner)")
        }
      }
      return url
    }
    return URL(string: "https://gist.github.com")
  }

  var isSyncing: Bool {
    if case .running = syncState { return true }
    return false
  }

  func configure(client: any APIClient, baseURL: URL?) {
    artifacts = []
    subscriptions = []
    collections = []
    files = []
    isSelectionMode = false
    selectedNames.removeAll()
    vaporizingNames.removeAll()
    batchProgress = nil
    loadState = .idle
    writeState = .ready
    syncState = .idle
    loadedContextID = nil
    currentContextID = nil
    needsReload = false
    self.baseURL = baseURL
    artifactService = ArtifactService(client: client)
    subscriptionService = SubscriptionService(client: client)
    collectionService = CollectionService(client: client)
    fileService = FileService(client: client)
    archiveService = ArchiveService(client: client)
  }

  func bindContext(
    _ contextID: String,
    client: any APIClient,
    baseURL: URL?
  ) {
    if currentContextID == contextID {
      self.baseURL = baseURL
      artifactService = ArtifactService(client: client)
      subscriptionService = SubscriptionService(client: client)
      collectionService = CollectionService(client: client)
      fileService = FileService(client: client)
      archiveService = ArchiveService(client: client)
      return
    }
    configure(client: client, baseURL: baseURL)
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
      let artifactService,
      let subscriptionService,
      let collectionService,
      let fileService
    else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    if !silent && !hadLoadedBefore && artifacts.isEmpty {
      loadState = .loading
    } else if hadLoadedBefore {
      loadState = .refreshing
    }
    do {
      async let artifacts = artifactService.list(baseURL: baseURL)
      async let subscriptions = subscriptionService.list(baseURL: baseURL)
      async let collections = collectionService.list(baseURL: baseURL)
      async let files = fileService.summaries(baseURL: baseURL)
      self.artifacts = try await artifacts
      self.subscriptions = (try? await subscriptions) ?? []
      self.collections = (try? await collections) ?? []
      self.files = (try? await files) ?? []
      loadedContextID = currentContextID
      needsReload = false
      pruneSelection()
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

  func draft(for route: ArtifactsRoute) async throws -> ArtifactDraft {
    switch route {
    case .create:
      return ArtifactDraft()
    case .edit(let name):
      guard let baseURL, let artifactService else {
        throw SubscriptionStoreError.missingConnection
      }
      return ArtifactDraft(
        artifact: try await artifactService.detail(name: name, baseURL: baseURL)
      )
    }
  }

  func save(_ draft: ArtifactDraft) async -> Bool {
    guard draft.isValid, isUnique(draft) else {
      writeState = .failed(L10n.tr("名称只能包含字母、数字、点、下划线和连字符，且来源不能留空"))
      return false
    }
    writeState = .submitting
    guard let baseURL, let artifactService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      let result =
        draft.originalName == nil
        ? try await artifactService.create(draft, baseURL: baseURL)
        : try await artifactService.update(draft, baseURL: baseURL)
      replace(originalName: draft.originalName, with: result)
      writeState = .succeeded(L10n.tr("Artifact 已保存"))
      updateEmptyState()
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  func toggleSync(for artifact: Artifact, enabled: Bool) async {
    let previous = artifact.sync
    if let index = artifacts.firstIndex(where: { $0.name == artifact.name }) {
      artifacts[index].sync = enabled
    }
    var draft = ArtifactDraft(artifact: artifact)
    draft.sync = enabled
    let saved = await save(draft)
    if !saved, let index = artifacts.firstIndex(where: { $0.name == artifact.name }) {
      artifacts[index].sync = previous
    }
  }

  @discardableResult
  func delete(name: String, mode: DeleteMode) async -> ArchivedUndoToken? {
    writeState = .submitting
    guard let baseURL, let artifactService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      let result = try await artifactService.delete(
        name: name,
        mode: mode,
        baseURL: baseURL
      )
      vaporizingNames.insert(name)
      try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        artifacts.removeAll { $0.name == name }
      }
      vaporizingNames.remove(name)
      updateEmptyState()
      writeState = remoteDeleteState(result.remote, mode: mode)
      guard mode == .archive else { return nil }
      var latestArchiveID: String?
      if let archiveService, let entries = try? await archiveService.list(baseURL: baseURL) {
        latestArchiveID =
          entries
          .filter { $0.itemType == .artifact && $0.name == name }
          .sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
          .first?.id
      }
      return ArchivedUndoToken(name: name, archiveID: latestArchiveID)
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  /// 批量归档或永久删除当前选中的同步产物，逐条回报进度并在结束后自动退出多选模式。
  @discardableResult
  func deleteSelected(mode: DeleteMode) async -> Int {
    guard !isRunningBatchOperation else { return 0 }
    let selected = artifacts.filter { selectedNames.contains($0.name) }
    guard !selected.isEmpty else { return 0 }

    writeState = .submitting
    guard let baseURL, let artifactService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return 0
    }

    let progressTitle = mode == .archive ? L10n.tr("正在归档同步产物…") : L10n.tr("正在永久删除同步产物…")
    let progressStyle: BatchOperationProgress.Style = mode == .archive ? .primary : .danger
    let clock = ContinuousClock()
    var pendingCollapse: [(name: String, readyAt: ContinuousClock.Instant)] = []
    let total = selected.count
    var completed = 0
    var succeeded = 0
    var remoteFailedCount = 0

    func flushReadyRemovals(forceAll: Bool) {
      let now = clock.now
      let readyNames = pendingCollapse.filter { forceAll || $0.readyAt <= now }.map(\.name)
      guard !readyNames.isEmpty else { return }
      let readySet = Set(readyNames)
      pendingCollapse.removeAll { readySet.contains($0.name) }
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        artifacts.removeAll { readySet.contains($0.name) }
      }
      vaporizingNames.subtract(readySet)
    }

    defer {
      batchProgress = nil
      vaporizingNames.removeAll()
    }

    for artifact in selected {
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: artifact.displayTitle,
        style: progressStyle
      )
      do {
        let result = try await artifactService.delete(
          name: artifact.name,
          mode: mode,
          baseURL: baseURL
        )
        succeeded += 1
        if result.remote.status == .failed {
          remoteFailedCount += 1
        }
        vaporizingNames.insert(artifact.name)
        selectedNames.remove(artifact.name)
        pendingCollapse.append((
          name: artifact.name,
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
        currentItemName: artifact.displayTitle,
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

    selectedNames.removeAll()
    isSelectionMode = false
    updateEmptyState()

    let actionLabel = mode == .archive ? L10n.tr("已归档") : L10n.tr("已永久删除")
    if succeeded == selected.count {
      if remoteFailedCount > 0 {
        writeState = .succeeded(L10n.tr("%@ %lld 项同步产物（其中 %lld 项远端文件清理失败）", actionLabel, Int64(succeeded), Int64(remoteFailedCount)))
      } else {
        writeState = .succeeded(L10n.tr("%@ %lld 项同步产物", actionLabel, Int64(succeeded)))
      }
    } else {
      writeState = .failed(L10n.tr("批量处理完成：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(selected.count - succeeded)))
    }
    return succeeded
  }

  private func pruneSelection() {
    guard !selectedNames.isEmpty else { return }
    let validNames = Set(artifacts.map(\.name))
    selectedNames.formIntersection(validNames)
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
      writeState = .succeeded(L10n.tr("已恢复「%@」", token.name))
      return true
    } catch {
      writeState = .failed(L10n.tr("恢复归档失败：%@", error.localizedDescription))
      return false
    }
  }

  func move(from offsets: IndexSet, to destination: Int) async {
    guard !isFiltering else { return }
    artifacts.move(fromOffsets: offsets, toOffset: destination)
    guard let baseURL, let artifactService else { return }
    do {
      artifacts = try await artifactService.sort(
        names: artifacts.map(\.name),
        baseURL: baseURL
      )
    } catch {
      writeState = .failed(L10n.tr("Artifact 排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  func syncOne(name: String) async {
    syncState = .running(name: name, completed: 0, total: 1)
    guard let baseURL, let artifactService else {
      syncState = .finished(
        .from(error: SubscriptionStoreError.missingConnection, total: 1)
      )
      return
    }
    do {
      let result = try await artifactService.syncOne(name: name, baseURL: baseURL)
      replace(originalName: name, with: result)
      syncState = .finished(.completed(total: 1))
    } catch {
      syncState = .finished(.from(error: error, total: 1))
    }
  }

  func syncAll() async {
    let total = artifacts.filter {
      $0.sync == true && !($0.source ?? "").isEmpty
    }.count
    syncState = .running(name: nil, completed: 0, total: total)
    guard let baseURL, let artifactService else {
      syncState = .finished(
        .from(error: SubscriptionStoreError.missingConnection, total: total)
      )
      return
    }
    do {
      try await artifactService.syncAll(baseURL: baseURL)
      syncState = .running(name: nil, completed: total, total: total)
      await load(force: true)
      syncState = .finished(.completed(total: total))
    } catch {
      let summary = ArtifactSyncSummary.from(error: error, total: total)
      await load(force: true)
      syncState = .finished(summary)
    }
  }

  func restore() async {
    writeState = .submitting
    guard let baseURL, let artifactService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    do {
      try await artifactService.restore(baseURL: baseURL)
      await load(force: true)
      writeState = .succeeded(L10n.tr("已从 Gist 恢复 Artifact"))
    } catch {
      writeState = .failed(error.localizedDescription)
    }
  }

  func clearWriteState() {
    writeState = .ready
  }

  func reportSuccess(_ message: String) {
    writeState = .succeeded(message)
  }

  func clearSyncState() {
    syncState = .idle
  }

  private var isFailed: Bool {
    if case .failed = loadState { return true }
    return false
  }

  private func isUnique(_ draft: ArtifactDraft) -> Bool {
    draft.originalName == draft.normalizedName
      || !artifacts.contains { $0.name == draft.normalizedName }
  }

  private func replace(originalName: String?, with value: Artifact) {
    if let index = artifacts.firstIndex(where: { $0.name == originalName }) {
      artifacts[index] = value
    } else {
      artifacts.append(value)
    }
  }

  private func updateEmptyState() {
    loadState = artifacts.isEmpty ? .empty : .loaded
  }

  private func remoteDeleteState(
    _ remote: ArtifactRemoteDeletion,
    mode: DeleteMode
  ) -> WriteState {
    let localMessage = mode == .archive ? L10n.tr("已移到归档") : L10n.tr("已永久删除")
    switch remote.status {
    case .failed:
      return .failed(
        L10n.tr(
          "%@，但远程文件清理失败：%@",
          localMessage,
          remote.message ?? L10n.tr("请检查后端日志")
        )
      )
    case .placeholderRetained:
      return .succeeded(L10n.tr("%@，Gist 已保留占位文件", localMessage))
    case .deleted:
      return .succeeded(L10n.tr("%@，远程文件已清理", localMessage))
    case .notAttempted:
      return .succeeded(L10n.tr("%@，无需清理远程文件", localMessage))
    case .unknown(let status):
      return .succeeded(L10n.tr("%@，远程状态：%@", localMessage, status))
    }
  }
}

// MARK: - 标签排序与全局标签管理

extension ArtifactsStore: ResourceTagManageable {
  var tagScope: ResourceTagScope { .artifacts }

  var tagBindableResources: [ResourceTagBindableResource] {
    artifacts.map { artifact in
      ResourceTagBindableResource(
        id: artifact.name,
        title: artifact.displayTitle,
        subtitle: artifact.type?.title,
        systemImage: artifact.type?.systemImage ?? "arrow.triangle.2.circlepath",
        tags: artifact.tag ?? []
      )
    }
  }

  func selectTagFilter(_ tag: String) {
    listFilter = .tag(tag)
  }

  func reorderTags(from offsets: IndexSet, to destination: Int) {
    var reordered = tags
    reordered.move(fromOffsets: offsets, toOffset: destination)
    tagPreferences.saveOrder(reordered, for: .artifacts, contextID: tagContextID)
  }

  func resetTagOrder() {
    tagPreferences.resetOrder(for: .artifacts, contextID: tagContextID)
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
      tagPreferences.addCustomTag(tag, for: .artifacts, contextID: tagContextID)
      let message = L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    guard let baseURL, let artifactService else {
      tagPreferences.addCustomTag(tag, for: .artifacts, contextID: tagContextID)
      let message = L10n.tr("尚未连接后端，已仅在本地创建标签「%@」", tag)
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: resourceIDs.count, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in artifacts.indices {
      let artifact = artifacts[index]
      guard resourceIDs.contains(artifact.name) else { continue }
      let nextTags = ResourceTags.adding(tag, to: artifact.tag ?? [])
      guard nextTags != (artifact.tag ?? []) else { continue }
      do {
        artifacts[index] = try await artifactService.updateTags(
          name: artifact.name,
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
      message = succeeded > 0 ? L10n.tr("已创建标签「%@」并关联 %lld 项产物", tag, Int64(succeeded)) : L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("标签「%@」已创建：成功关联 %lld 项，失败 %lld 项", tag, Int64(succeeded), Int64(failed))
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

    let affectedIndices = artifacts.indices.filter { (artifacts[$0].tag ?? []).contains(oldTag) }
    if affectedIndices.isEmpty {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .artifacts, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      let message = L10n.tr("已将标签重命名为「%@」", newTag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let artifactService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedIndices.count,
        message: message
      )
    }

    var succeeded = 0
    var failed = 0
    for index in affectedIndices {
      let artifact = artifacts[index]
      let nextTags = ResourceTags.replacing(oldTag, with: newTag, in: artifact.tag ?? [])
      do {
        artifacts[index] = try await artifactService.updateTags(
          name: artifact.name,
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
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .artifacts, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      message = L10n.tr("已将「%@」更新为「%@」（影响 %lld 项产物）", oldTag, newTag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("重命名部分失败：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func deleteTag(_ tag: String) async -> ResourceTagMutationResult {
    let affectedIndices = artifacts.indices.filter { (artifacts[$0].tag ?? []).contains(tag) }
    if affectedIndices.isEmpty {
      tagPreferences.removeTag(tag, for: .artifacts, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      let message = L10n.tr("已删除标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let artifactService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedIndices.count,
        message: message
      )
    }

    var succeeded = 0
    var failed = 0
    for index in affectedIndices {
      let artifact = artifacts[index]
      let nextTags = ResourceTags.removing(tag, from: artifact.tag ?? [])
      do {
        artifacts[index] = try await artifactService.updateTags(
          name: artifact.name,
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
      tagPreferences.removeTag(tag, for: .artifacts, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      message = L10n.tr("已删除标签「%@」（已从 %lld 项产物移除）", tag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("删除标签部分失败：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func updateTagAssignments(
    for tag: String,
    assignedResourceIDs: Set<String>
  ) async -> ResourceTagMutationResult {
    guard let baseURL, let artifactService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 1, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in artifacts.indices {
      let artifact = artifacts[index]
      let currentlyHas = (artifact.tag ?? []).contains(tag)
      let shouldHave = assignedResourceIDs.contains(artifact.name)
      guard currentlyHas != shouldHave else { continue }
      let nextTags = shouldHave
        ? ResourceTags.adding(tag, to: artifact.tag ?? [])
        : ResourceTags.removing(tag, from: artifact.tag ?? [])
      do {
        artifacts[index] = try await artifactService.updateTags(
          name: artifact.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    if assignedResourceIDs.isEmpty {
      tagPreferences.addCustomTag(tag, for: .artifacts, contextID: tagContextID)
    }

    let message: String
    if failed == 0 {
      message = succeeded > 0 ? L10n.tr("已更新「%@」的关联产物（变更 %lld 项）", tag, Int64(succeeded)) : L10n.tr("关联产物未变化")
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("更新关联部分失败：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  /// 旧后端兜底：将多个源标签逐条合并到目标标签。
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
    let affectedIndices = artifacts.indices.filter { index in
      (artifacts[index].tag ?? []).contains { sourceSet.contains($0) }
    }
    if affectedIndices.isEmpty {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      let message = L10n.tr("已合并标签至「%@」", normalizedTarget)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    guard let baseURL, let artifactService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(
        succeededCount: 0,
        failedCount: affectedIndices.count,
        message: message
      )
    }
    var succeeded = 0
    var failed = 0
    for index in affectedIndices {
      let artifact = artifacts[index]
      let nextTags = ResourceTags.replacing(
        sources: normalizedSources,
        with: normalizedTarget,
        in: artifact.tag ?? []
      )
      do {
        artifacts[index] = try await artifactService.updateTags(
          name: artifact.name,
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
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      message = L10n.tr("合并成功，已更新 %lld 项产物", Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("合并标签部分失败：成功 %lld 项，失败 %lld 项", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  /// 全局标签变更成功后立即转换内存条目与当前 `listFilter`。
  func applyTagMutationLocally(_ mutation: TagMutation) {
    for index in artifacts.indices {
      if let current = artifacts[index].tag {
        let next = ResourceTags.transform(current, mutation: mutation)
        if next != current {
          artifacts[index].tag = next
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
