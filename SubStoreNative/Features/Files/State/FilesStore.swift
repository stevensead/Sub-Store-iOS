import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class FilesStore {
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
    case remote
    case local
    case regular
    case mihomo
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
  private(set) var files: [FileDefinition] = []
  private(set) var subscriptions: [Subscription] = []
  private(set) var collections: [Collection] = []
  private(set) var previewingFileName: String?
  private(set) var loadedContextID: String?
  private(set) var needsReload = false

  var searchText = ""
  var listFilter: ListFilter = .all
  var isSelectionMode = false
  var selectedNames = Set<String>()

  /// 兼容按标签筛选的便捷读写属性。
  var selectedTag: String? {
    get {
      if case .tag(let tag) = listFilter { return tag }
      return nil
    }
    set {
      listFilter = newValue.map(ListFilter.tag) ?? .all
    }
  }

  @ObservationIgnored private var fileService: FileService?
  @ObservationIgnored private var subscriptionService: SubscriptionService?
  @ObservationIgnored private var collectionService: CollectionService?
  @ObservationIgnored private var archiveService: ArchiveService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var currentContextID: String?
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
  }

  var filteredFiles: [FileDefinition] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return files.filter { file in
      let matchesSearch =
        keyword.isEmpty
        || file.name.localizedCaseInsensitiveContains(keyword)
        || file.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (file.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (file.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
      let matchesFilter: Bool
      switch listFilter {
      case .all:
        matchesFilter = true
      case .remote:
        matchesFilter =
          file.source == "remote"
          || (file.normalizedType == .mihomo && file.sourceType == "remote")
      case .local:
        matchesFilter =
          file.source == "local"
          || (file.source == nil && file.sourceType != "remote")
      case .regular:
        matchesFilter = file.normalizedType == .regular
      case .mihomo:
        matchesFilter = file.normalizedType == .mihomo
      case .untagged:
        matchesFilter = (file.tag ?? []).isEmpty
      case .tag(let tag):
        matchesFilter = (file.tag ?? []).contains(tag)
      }
      return matchesSearch && matchesFilter
    }
  }

  private var discoveredTags: [String] {
    orderedUniqueTags(files.map { $0.tag ?? [] })
  }

  private var tagContextID: String? {
    currentContextID ?? baseURL?.absoluteString
  }

  var tags: [String] {
    tagPreferences.orderedTags(
      for: .files,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasCustomTagOrder: Bool {
    tagPreferences.hasCustomOrder(
      for: .files,
      contextID: tagContextID,
      discovered: discoveredTags
    )
  }

  var hasRemoteFiles: Bool {
    files.contains {
      $0.source == "remote"
        || ($0.normalizedType == .mihomo && $0.sourceType == "remote")
    }
  }

  var hasLocalFiles: Bool {
    files.contains {
      $0.source == "local"
        || ($0.source == nil && $0.sourceType != "remote")
    }
  }

  var hasMihomoFiles: Bool {
    files.contains { $0.normalizedType == .mihomo }
  }

  var hasUntaggedFiles: Bool {
    files.contains { ($0.tag ?? []).isEmpty }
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
    Set(filteredFiles.map(\.name))
  }

  var isAllFilteredSelected: Bool {
    let visible = visibleSelectionNames
    return !visible.isEmpty && visible.isSubset(of: selectedNames)
  }

  func clearFilters() {
    searchText = ""
    listFilter = .all
  }

  func toggleSelection(_ file: FileDefinition) {
    if selectedNames.contains(file.name) {
      selectedNames.remove(file.name)
    } else {
      selectedNames.insert(file.name)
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

  func configure(client: any APIClient, baseURL: URL?) {
    files = []
    subscriptions = []
    collections = []
    previewingFileName = nil
    isSelectionMode = false
    selectedNames.removeAll()
    vaporizingNames.removeAll()
    batchProgress = nil
    loadState = .idle
    writeState = .ready
    loadedContextID = nil
    currentContextID = nil
    needsReload = false
    self.baseURL = baseURL
    fileService = FileService(client: client)
    subscriptionService = SubscriptionService(client: client)
    collectionService = CollectionService(client: client)
    archiveService = ArchiveService(client: client)
  }

  func bindContext(
    _ contextID: String,
    client: any APIClient,
    baseURL: URL?
  ) {
    if currentContextID == contextID {
      self.baseURL = baseURL
      fileService = FileService(client: client)
      subscriptionService = SubscriptionService(client: client)
      collectionService = CollectionService(client: client)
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
    guard let baseURL, let fileService, let subscriptionService, let collectionService else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    if !silent && !hadLoadedBefore && files.isEmpty {
      loadState = .loading
    } else if hadLoadedBefore {
      loadState = .refreshing
    }
    do {
      async let files = fileService.summaries(baseURL: baseURL)
      async let subscriptions = subscriptionService.list(baseURL: baseURL)
      async let collections = collectionService.list(baseURL: baseURL)
      self.files = try await files
      self.subscriptions = (try? await subscriptions) ?? []
      self.collections = (try? await collections) ?? []
      loadedContextID = currentContextID
      needsReload = false
      pruneSelection()
      loadState = self.files.isEmpty ? .empty : .loaded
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

  func draft(for route: FilesRoute) async throws -> FileDraft {
    switch route {
    case .create(let kind):
      return FileDraft(kind: kind)
    case .edit(let name):
      guard let baseURL, let fileService else {
        throw SubscriptionStoreError.missingConnection
      }
      let fullFile = try await fileService.detail(name: name, baseURL: baseURL)
      return FileDraft(file: fullFile)
    }
  }

  func validationIssue(for draft: FileDraft) -> String? {
    if draft.normalizedName.isEmpty {
      return L10n.tr("请输入文件名称")
    }
    if draft.normalizedName.contains("/") {
      return L10n.tr("文件名称不能包含斜杠 /")
    }
    if !isUnique(draft) {
      return L10n.tr("已存在同名文件，请更换名称")
    }
    if draft.kind == .regular, draft.source == .remote, draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return L10n.tr("远程文件必须填写远程链接")
    }
    if draft.kind == .mihomo {
      if [.subscription, .collection].contains(draft.sourceType),
        draft.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return L10n.tr("请选择 Mihomo 来源名称")
      }
      if draft.sourceType == .remote,
        draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return L10n.tr("远程来源必须填写远程链接")
      }
    }
    return nil
  }

  func save(_ draft: FileDraft, successMessage: String = L10n.tr("保存成功")) async -> Bool {
    if let issue = validationIssue(for: draft) {
      writeState = .failed(issue)
      return false
    }
    writeState = .submitting
    guard let baseURL, let fileService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      let result =
        draft.originalName == nil
        ? try await fileService.create(draft, baseURL: baseURL)
        : try await fileService.update(draft, baseURL: baseURL)
      replace(originalName: draft.originalName, with: result)
      writeState = .succeeded(successMessage)
      loadState = .loaded
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  /// 生成不与现有文件冲突的克隆名称，自动保留扩展名（如 `clash.conf` -> `clash 副本.conf` -> `clash 副本 2.conf`）。
  nonisolated static func uniqueCloneName(
    for baseName: String,
    existingNames: Set<String>
  ) -> String {
    let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
    let fallback = trimmed.isEmpty ? L10n.tr("文件") : trimmed

    let stem: String
    let ext: String
    if let dotIndex = fallback.lastIndex(of: "."),
      dotIndex != fallback.startIndex,
      fallback.index(after: dotIndex) < fallback.endIndex
    {
      stem = String(fallback[..<dotIndex])
      ext = String(fallback[dotIndex...])
    } else {
      stem = fallback
      ext = ""
    }

    let firstCandidate = L10n.tr("%@ 副本%@", stem, ext)
    if !existingNames.contains(firstCandidate) {
      return firstCandidate
    }
    var index = 2
    while true {
      let candidate = L10n.tr("%@ 副本 %lld%@", stem, Int64(index), ext)
      if !existingNames.contains(candidate) {
        return candidate
      }
      index += 1
    }
  }

  /// 一键克隆文件（完整拉取定义与源码并自动防重名编号）。
  @discardableResult
  func cloneFile(_ file: FileDefinition) async -> FileDefinition? {
    do {
      var clonedDraft = try await draft(for: .edit(file.name))
      let existingNames = Set(files.map(\.name))
      let cloneName = Self.uniqueCloneName(for: file.name, existingNames: existingNames)
      clonedDraft.originalName = nil
      clonedDraft.name = cloneName
      if let display = file.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
        !display.isEmpty
      {
        clonedDraft.displayName = L10n.tr("%@ 副本", display)
      }
      guard await save(clonedDraft, successMessage: L10n.tr("已克隆文件「%@」", cloneName)) else {
        return nil
      }
      return files.first { $0.name == cloneName }
    } catch {
      writeState = .failed(L10n.tr("克隆文件失败：%@", error.localizedDescription))
      return nil
    }
  }

  /// 持久化文件代码预览/编辑语言到后端定义。
  @discardableResult
  func persistPreviewLanguage(name: String, language: EditorLanguage) async -> Bool {
    do {
      var fullDraft = try await draft(for: .edit(name))
      guard fullDraft.editorLanguage != language else { return true }
      fullDraft.editorLanguage = language
      guard let baseURL, let fileService else { return false }
      let updated = try await fileService.update(fullDraft, baseURL: baseURL)
      replace(originalName: fullDraft.originalName, with: updated)
      return true
    } catch {
      return false
    }
  }

  @discardableResult
  func delete(name: String, mode: DeleteMode) async -> ArchivedUndoToken? {
    writeState = .submitting
    guard let baseURL, let fileService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      try await fileService.delete(name: name, mode: mode, baseURL: baseURL)
      vaporizingNames.insert(name)
      try? await Task.sleep(for: .milliseconds(SubStoreRemovalMotion.collapseDelayMilliseconds))
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        files.removeAll { $0.name == name }
      }
      vaporizingNames.remove(name)
      updateEmptyState()
      writeState = .succeeded(mode == .archive ? L10n.tr("已移到归档") : L10n.tr("已永久删除"))
      guard mode == .archive else { return nil }
      var latestArchiveID: String?
      if let archiveService, let entries = try? await archiveService.list(baseURL: baseURL) {
        latestArchiveID =
          entries
          .filter { $0.itemType == .file && $0.name == name }
          .sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
          .first?.id
      }
      return ArchivedUndoToken(name: name, archiveID: latestArchiveID)
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  /// 批量删除当前选中的文件，逐条回报进度并在结束后自动退出多选模式。
  @discardableResult
  func deleteSelected(mode: DeleteMode) async -> Int {
    guard !isRunningBatchOperation else { return 0 }
    let selected = files.filter { selectedNames.contains($0.name) }
    guard !selected.isEmpty else { return 0 }

    writeState = .submitting
    guard let baseURL, let fileService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return 0
    }

    let progressTitle = mode == .archive ? L10n.tr("正在归档文件…") : L10n.tr("正在永久删除文件…")
    let progressStyle: BatchOperationProgress.Style = mode == .archive ? .primary : .danger
    let clock = ContinuousClock()
    var pendingCollapse: [(name: String, readyAt: ContinuousClock.Instant)] = []
    let total = selected.count
    var completed = 0
    var succeeded = 0

    func flushReadyRemovals(forceAll: Bool) {
      let now = clock.now
      let readyNames = pendingCollapse.filter { forceAll || $0.readyAt <= now }.map(\.name)
      guard !readyNames.isEmpty else { return }
      let readySet = Set(readyNames)
      pendingCollapse.removeAll { readySet.contains($0.name) }
      withAnimation(SubStoreRemovalMotion.collapseAnimation) {
        files.removeAll { readySet.contains($0.name) }
      }
      vaporizingNames.subtract(readySet)
    }

    defer {
      batchProgress = nil
      vaporizingNames.removeAll()
    }

    for file in selected {
      batchProgress = BatchOperationProgress(
        actionTitle: progressTitle,
        completed: completed,
        total: total,
        currentItemName: file.displayTitle,
        style: progressStyle
      )
      do {
        try await fileService.delete(name: file.name, mode: mode, baseURL: baseURL)
        succeeded += 1
        vaporizingNames.insert(file.name)
        selectedNames.remove(file.name)
        pendingCollapse.append((
          name: file.name,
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
        currentItemName: file.displayTitle,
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
      writeState = .succeeded(L10n.tr("%@ %lld 个文件", actionLabel, Int64(succeeded)))
    } else {
      writeState = .failed(L10n.tr("批量处理完成：成功 %lld 个，失败 %lld 个", Int64(succeeded), Int64(selected.count - succeeded)))
    }
    return succeeded
  }

  private func pruneSelection() {
    guard !selectedNames.isEmpty else { return }
    let validNames = Set(files.map(\.name))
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
    files.move(fromOffsets: offsets, toOffset: destination)
    guard let baseURL, let fileService else { return }
    do {
      files = try await fileService.sort(names: files.map(\.name), baseURL: baseURL)
    } catch {
      writeState = .failed(L10n.tr("文件排序失败：%@", error.localizedDescription))
      await load(force: true)
    }
  }

  /// 从列表触发预览并维护 `previewingFileName` 行尾加载指示态。
  func beginPreview(name: String) async throws -> (draft: FileDraft, result: FilePreviewResult) {
    previewingFileName = name
    defer {
      if previewingFileName == name {
        previewingFileName = nil
      }
    }
    let fullDraft = try await draft(for: .edit(name))
    let result = try await preview(fullDraft)
    return (fullDraft, result)
  }

  func preview(_ draft: FileDraft) async throws -> FilePreviewResult {
    guard let baseURL, let fileService else {
      throw SubscriptionStoreError.missingConnection
    }
    return try await fileService.preview(draft, baseURL: baseURL)
  }

  /// 生成 `/api/file/:name` 下载直链（供右滑/长按复制）。
  func downloadURL(name: String) -> URL? {
    guard let baseURL else { return nil }
    return SubscriptionDownloadURLBuilder.fileDownloadURL(baseURL: baseURL, name: name)
  }

  func export(name: String, processed: Bool) async -> URL? {
    guard let baseURL, let fileService else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return nil
    }
    do {
      let file =
        processed
        ? try await fileService.processedContent(name: name, baseURL: baseURL)
        : try await fileService.exportDefinition(name: name, baseURL: baseURL)
      let fallback = processed ? name : "sub-store_file_\(name).json"
      let filename = ExportFilenameSanitizer.sanitized(
        file.suggestedFilename ?? fallback,
        fallback: processed ? "sub-store-file" : "sub-store_file.json"
      )
      let directory = FileManager.default.temporaryDirectory
        .appending(path: "SubStoreFileExports", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appending(path: filename, directoryHint: .notDirectory)
      try file.data.write(to: url, options: .atomic)
      return url
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  func importDefinitions(_ data: Data) async -> Int {
    let decoder = JSONDecoder()
    let definitions: [FileDefinition]
    if let values = try? decoder.decode([FileDefinition].self, from: data) {
      definitions = values
    } else if let value = try? decoder.decode(FileDefinition.self, from: data) {
      definitions = [value]
    } else {
      writeState = .failed(L10n.tr("无法识别导入文件"))
      return 0
    }
    var count = 0
    for definition in definitions {
      var draft = FileDraft(file: definition)
      draft.originalName = nil
      if await save(draft) { count += 1 }
    }
    writeState = .succeeded(L10n.tr("已导入 %lld 项", Int64(count)))
    return count
  }

  func clearWriteState() {
    writeState = .ready
  }

  func report(_ error: Error) {
    writeState = .failed(error.localizedDescription)
  }

  private var isFailed: Bool {
    if case .failed = loadState { return true }
    return false
  }

  private func isUnique(_ draft: FileDraft) -> Bool {
    draft.originalName == draft.normalizedName
      || !files.contains { $0.name == draft.normalizedName }
  }

  private func replace(originalName: String?, with value: FileDefinition) {
    if let originalName, let index = files.firstIndex(where: { $0.name == originalName }) {
      files[index] = value
    } else if let index = files.firstIndex(where: { $0.name == value.name }) {
      files[index] = value
    } else {
      files.append(value)
    }
  }

  private func updateEmptyState() {
    loadState = files.isEmpty ? .empty : .loaded
  }
}

// MARK: - 标签排序与全局标签管理

extension FilesStore: ResourceTagManageable {
  var tagScope: ResourceTagScope { .files }

  var tagBindableResources: [ResourceTagBindableResource] {
    files.map { file in
      ResourceTagBindableResource(
        id: file.name,
        title: file.displayTitle,
        subtitle: file.normalizedType == .mihomo ? L10n.tr("Mihomo 配置") : L10n.tr("普通文件"),
        systemImage: file.normalizedType == .mihomo ? "slider.horizontal.3" : "doc.text",
        tags: file.tag ?? []
      )
    }
  }

  func selectTagFilter(_ tag: String) {
    listFilter = .tag(tag)
  }

  func reorderTags(from offsets: IndexSet, to destination: Int) {
    var reordered = tags
    reordered.move(fromOffsets: offsets, toOffset: destination)
    tagPreferences.saveOrder(reordered, for: .files, contextID: tagContextID)
  }

  func resetTagOrder() {
    tagPreferences.resetOrder(for: .files, contextID: tagContextID)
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
      tagPreferences.addCustomTag(tag, for: .files, contextID: tagContextID)
      let message = L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    guard let baseURL, let fileService else {
      tagPreferences.addCustomTag(tag, for: .files, contextID: tagContextID)
      let message = L10n.tr("尚未连接后端，已仅在本地创建标签「%@」", tag)
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: resourceIDs.count, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in files.indices {
      let file = files[index]
      guard resourceIDs.contains(file.name) else { continue }
      let nextTags = ResourceTags.adding(tag, to: file.tag ?? [])
      guard nextTags != (file.tag ?? []) else { continue }
      do {
        files[index] = try await fileService.updateTags(
          name: file.name,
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
      message = succeeded > 0 ? L10n.tr("已创建标签「%@」并关联 %lld 个文件", tag, Int64(succeeded)) : L10n.tr("已创建标签「%@」", tag)
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("标签「%@」已创建：成功关联 %lld 个，失败 %lld 个", tag, Int64(succeeded), Int64(failed))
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

    let affectedIndices = files.indices.filter { (files[$0].tag ?? []).contains(oldTag) }
    if affectedIndices.isEmpty {
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .files, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      let message = L10n.tr("已将标签重命名为「%@」", newTag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let fileService else {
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
      let file = files[index]
      let nextTags = ResourceTags.replacing(oldTag, with: newTag, in: file.tag ?? [])
      do {
        files[index] = try await fileService.updateTags(
          name: file.name,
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
      tagPreferences.renameTag(from: oldTag, to: newTag, for: .files, contextID: tagContextID)
      if listFilter == .tag(oldTag) {
        listFilter = .tag(newTag)
      }
      message = L10n.tr("已将「%@」更新为「%@」（影响 %lld 个文件）", oldTag, newTag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("重命名部分失败：成功 %lld 个，失败 %lld 个", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func deleteTag(_ tag: String) async -> ResourceTagMutationResult {
    let affectedIndices = files.indices.filter { (files[$0].tag ?? []).contains(tag) }
    if affectedIndices.isEmpty {
      tagPreferences.removeTag(tag, for: .files, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      let message = L10n.tr("已删除标签「%@」", tag)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }

    guard let baseURL, let fileService else {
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
      let file = files[index]
      let nextTags = ResourceTags.removing(tag, from: file.tag ?? [])
      do {
        files[index] = try await fileService.updateTags(
          name: file.name,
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
      tagPreferences.removeTag(tag, for: .files, contextID: tagContextID)
      if listFilter == .tag(tag) {
        listFilter = .all
      }
      message = L10n.tr("已删除标签「%@」（已从 %lld 个文件移除）", tag, Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("删除标签部分失败：成功 %lld 个，失败 %lld 个", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  func updateTagAssignments(
    for tag: String,
    assignedResourceIDs: Set<String>
  ) async -> ResourceTagMutationResult {
    guard let baseURL, let fileService else {
      let message = L10n.tr("尚未连接后端")
      writeState = .failed(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 1, message: message)
    }

    var succeeded = 0
    var failed = 0
    for index in files.indices {
      let file = files[index]
      let currentlyHas = (file.tag ?? []).contains(tag)
      let shouldHave = assignedResourceIDs.contains(file.name)
      guard currentlyHas != shouldHave else { continue }
      let nextTags = shouldHave
        ? ResourceTags.adding(tag, to: file.tag ?? [])
        : ResourceTags.removing(tag, from: file.tag ?? [])
      do {
        files[index] = try await fileService.updateTags(
          name: file.name,
          tags: nextTags,
          baseURL: baseURL
        )
        succeeded += 1
      } catch {
        failed += 1
      }
    }

    if assignedResourceIDs.isEmpty {
      tagPreferences.addCustomTag(tag, for: .files, contextID: tagContextID)
    }

    let message: String
    if failed == 0 {
      message = succeeded > 0 ? L10n.tr("已更新「%@」的关联文件（变更 %lld 个）", tag, Int64(succeeded)) : L10n.tr("关联文件未变化")
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("更新关联部分失败：成功 %lld 个，失败 %lld 个", Int64(succeeded), Int64(failed))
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
    let affectedIndices = files.indices.filter { index in
      (files[index].tag ?? []).contains { sourceSet.contains($0) }
    }
    if affectedIndices.isEmpty {
      tagPreferences.mergeTags(sources: normalizedSources, into: normalizedTarget, contextID: tagContextID)
      syncFilterAfterTagMutation(.merge(sources: normalizedSources, target: normalizedTarget))
      let message = L10n.tr("已合并标签至「%@」", normalizedTarget)
      writeState = .succeeded(message)
      return ResourceTagMutationResult(succeededCount: 0, failedCount: 0, message: message)
    }
    guard let baseURL, let fileService else {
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
      let file = files[index]
      let nextTags = ResourceTags.replacing(
        sources: normalizedSources,
        with: normalizedTarget,
        in: file.tag ?? []
      )
      do {
        files[index] = try await fileService.updateTags(
          name: file.name,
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
      message = L10n.tr("合并成功，已更新 %lld 个文件", Int64(succeeded))
      writeState = .succeeded(message)
    } else {
      message = L10n.tr("合并标签部分失败：成功 %lld 个，失败 %lld 个", Int64(succeeded), Int64(failed))
      writeState = .failed(message)
    }
    return ResourceTagMutationResult(succeededCount: succeeded, failedCount: failed, message: message)
  }

  /// 全局标签变更成功后立即转换内存条目与当前 `listFilter`。
  func applyTagMutationLocally(_ mutation: TagMutation) {
    for index in files.indices {
      if let current = files[index].tag {
        let next = ResourceTags.transform(current, mutation: mutation)
        if next != current {
          files[index].tag = next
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
