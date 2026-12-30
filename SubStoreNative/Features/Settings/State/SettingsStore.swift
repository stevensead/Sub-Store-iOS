import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
  enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case failed(String)
  }

  enum WriteState: Equatable {
    case ready
    case submitting(String)
    case succeeded(String)
    case failed(String)
  }

  private(set) var loadState: LoadState = .idle
  private(set) var writeState: WriteState = .ready
  private(set) var settings = RemoteSettings()
  private(set) var draft = SettingsDraft()
  private(set) var derivedAgePublicKey = ""
  private(set) var archiveCount: Int?
  private(set) var remoteTagSummaries: [GlobalTagSummaryItem]?
  private(set) var loadedContextID: String?
  private(set) var needsReload = false
  private(set) var archiveCountNeedsReload = false

  @ObservationIgnored private var service: SettingsService?
  @ObservationIgnored private var ageService: AgeService?
  @ObservationIgnored private var archiveService: ArchiveService?
  @ObservationIgnored private var tagService: TagService?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var profileID: UUID?
  @ObservationIgnored private var secureStore: any SecureStoring = KeychainStore()
  @ObservationIgnored private var defaults: UserDefaults = .standard
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore
  @ObservationIgnored private var currentContextID: String?

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
  }

  nonisolated static func gistTokenVaultKey(for profileID: UUID) -> String {
    "settings.\(profileID).gist-token"
  }

  nonisolated static func ageSecretKeyVaultKey(for profileID: UUID) -> String {
    "settings.\(profileID).age-secret-key"
  }

  nonisolated static func syncPlatformDefaultsKey(for profileID: UUID) -> String {
    "settings.\(profileID).sync-platform"
  }

  nonisolated static func cachedSyncPlatform(
    for profileID: UUID,
    defaults: UserDefaults = .standard
  ) -> String? {
    let raw = defaults.string(forKey: syncPlatformDefaultsKey(for: profileID))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    return raw?.isEmpty == false ? raw : nil
  }

  nonisolated static func cachedGistToken(
    for profileID: UUID,
    secureStore: any SecureStoring
  ) -> String? {
    guard let data = try? secureStore.data(for: gistTokenVaultKey(for: profileID)),
      let token = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !token.isEmpty
    else {
      return nil
    }
    return token
  }

  var boundProfileID: UUID? { profileID }

  var hasLoadedRemoteSettings: Bool {
    loadState == .loaded || loadState == .refreshing
  }

  func configure(
    client: any APIClient,
    baseURL: URL?,
    profileID: UUID?,
    secureStore: (any SecureStoring)? = nil,
    defaults: UserDefaults? = nil
  ) {
    settings = RemoteSettings()
    draft = SettingsDraft()
    derivedAgePublicKey = ""
    archiveCount = nil
    remoteTagSummaries = nil
    loadState = .idle
    writeState = .ready
    loadedContextID = nil
    currentContextID = nil
    needsReload = false
    archiveCountNeedsReload = false
    self.baseURL = baseURL
    self.profileID = profileID
    service = SettingsService(client: client)
    ageService = AgeService(client: client)
    archiveService = ArchiveService(client: client)
    tagService = TagService(client: client)
    if let secureStore {
      self.secureStore = secureStore
    }
    if let defaults {
      self.defaults = defaults
    }
  }

  func bindContext(
    _ contextID: String,
    client: any APIClient,
    baseURL: URL?,
    profileID: UUID?,
    secureStore: (any SecureStoring)? = nil,
    defaults: UserDefaults? = nil
  ) {
    if currentContextID == contextID {
      self.baseURL = baseURL
      self.profileID = profileID
      service = SettingsService(client: client)
      ageService = AgeService(client: client)
      archiveService = ArchiveService(client: client)
      tagService = TagService(client: client)
      if let secureStore {
        self.secureStore = secureStore
      }
      if let defaults {
        self.defaults = defaults
      }
      return
    }
    configure(
      client: client,
      baseURL: baseURL,
      profileID: profileID,
      secureStore: secureStore,
      defaults: defaults
    )
    currentContextID = contextID
  }

  func markNeedsReload() {
    needsReload = true
    archiveCountNeedsReload = true
  }

  func markArchiveCountNeedsReload() {
    archiveCountNeedsReload = true
  }

  func loadIfNeeded() async {
    let hasCachedResult = loadState == .loaded
    if let currentContextID,
      loadedContextID == currentContextID,
      hasCachedResult
    {
      if needsReload {
        await load(force: true, silent: true)
      }
      if archiveCountNeedsReload || archiveCount == nil {
        await loadArchiveCount()
      }
      return
    }
    await load(force: true, silent: false)
    await loadArchiveCount()
  }

  func load(force: Bool = false, silent: Bool = false) async {
    guard force || loadState == .idle || isFailed else { return }
    let hadLoadedBefore = loadState == .loaded || loadState == .refreshing
    guard let baseURL, let service else {
      loadState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    loadState = (silent || hadLoadedBefore) ? .refreshing : .loading
    do {
      settings = try await service.get(baseURL: baseURL)
      draft = SettingsDraft(settings: settings)
      tagPreferences.syncFromServer(
        tagOrder: settings.tagOrder,
        customTags: settings.customTags,
        contextID: tagContextID
      )
      try persistSecrets()
      loadedContextID = currentContextID
      needsReload = false
      loadState = .loaded
    } catch is CancellationError {
      if hadLoadedBefore {
        loadState = .loaded
      }
      return
    } catch {
      if silent && hadLoadedBefore {
        loadState = .loaded
      } else {
        loadState = .failed(error.localizedDescription)
      }
    }
  }

  /// 独立拉取归档数量供设置中心工具箱徽标展示，不影响核心设置加载链路。
  func loadArchiveCount() async {
    archiveCountNeedsReload = false
    guard let baseURL, let archiveService else { return }
    archiveCount = (try? await archiveService.list(baseURL: baseURL))?.count
  }

  /// 新后端支持 `/api/tags` 时拉取服务端全局标签摘要，确保设置页徽标与全局排序无需等待全 Tab 加载。
  func loadRemoteTagSummary(supportsTags: Bool) async {
    guard supportsTags, let baseURL, let tagService else { return }
    if let summary = try? await tagService.getTags(baseURL: baseURL) {
      remoteTagSummaries = summary.globalSummaries
      applyRemoteTagSettings(tagOrder: summary.tagOrder, customTags: summary.customTags)
    }
  }

  /// 将 `/api/tags*` 返回的最新全局 `tagOrder` / `customTags` 同步写入内存设置与全局偏好仓库。
  func applyRemoteTagSettings(
    tagOrder: [String]? = nil,
    customTags: [String]? = nil,
    remoteSummaries: [GlobalTagSummaryItem]? = nil
  ) {
    settings = settings.updatingTags(tagOrder: tagOrder, customTags: customTags)
    if let remoteSummaries {
      remoteTagSummaries = remoteSummaries
    }
    if let tagOrder, let customTags {
      tagPreferences.syncFromServer(
        tagOrder: tagOrder,
        customTags: customTags,
        contextID: tagContextID
      )
    } else if let tagOrder {
      tagPreferences.syncTagOrderFromServer(tagOrder, contextID: tagContextID)
    } else if let customTags {
      tagPreferences.syncFromServer(
        tagOrder: settings.tagOrder,
        customTags: customTags,
        contextID: tagContextID
      )
    }
  }

  /// 持久化全局 `tagOrder`：新后端走 `POST /api/tags/order`，旧后端降级走 `PATCH /api/settings`。
  @discardableResult
  func saveTagOrder(_ tagOrder: [String], supportsTags: Bool) async -> Bool {
    let normalized = orderedUniqueTags([tagOrder])
    let previousOrder = tagPreferences.tagOrder(contextID: tagContextID)
    tagPreferences.replaceGlobalOrder(normalized, contextID: tagContextID)
    settings = settings.updatingTags(tagOrder: normalized)

    guard let baseURL else { return true }
    do {
      if supportsTags, let tagService {
        let response = try await tagService.updateTagOrder(normalized, baseURL: baseURL)
        applyRemoteTagSettings(tagOrder: response.tagOrder)
        return true
      }
      if let service {
        let updated = try await service.update(
          ["tagOrder": .array(normalized.map(JSONValue.string))],
          baseURL: baseURL
        )
        settings = updated
        tagPreferences.syncFromServer(
          tagOrder: updated.tagOrder,
          customTags: updated.customTags,
          contextID: tagContextID
        )
        return true
      }
      return true
    } catch {
      tagPreferences.replaceGlobalOrder(previousOrder, contextID: tagContextID)
      settings = settings.updatingTags(tagOrder: previousOrder)
      return false
    }
  }

  /// 通过 `PATCH /api/settings` 持久化全局 `customTags`（可选同时更新 `tagOrder`），用于旧后端兜底。
  @discardableResult
  func saveCustomTags(_ customTags: [String], tagOrder: [String]? = nil) async -> Bool {
    let normalizedCustom = orderedUniqueTags([customTags])
    let previousCustom = tagPreferences.customTags(contextID: tagContextID)
    let previousOrder = tagPreferences.tagOrder(contextID: tagContextID)

    var patch: [String: JSONValue] = [
      "customTags": .array(normalizedCustom.map(JSONValue.string))
    ]
    if let tagOrder {
      let normalizedOrder = orderedUniqueTags([tagOrder])
      patch["tagOrder"] = .array(normalizedOrder.map(JSONValue.string))
      tagPreferences.syncFromServer(
        tagOrder: normalizedOrder,
        customTags: normalizedCustom,
        contextID: tagContextID
      )
      settings = settings.updatingTags(tagOrder: normalizedOrder, customTags: normalizedCustom)
    } else {
      tagPreferences.syncFromServer(
        tagOrder: previousOrder,
        customTags: normalizedCustom,
        contextID: tagContextID
      )
      settings = settings.updatingTags(customTags: normalizedCustom)
    }

    guard let baseURL, let service else { return true }
    do {
      let updated = try await service.update(patch, baseURL: baseURL)
      settings = updated
      tagPreferences.syncFromServer(
        tagOrder: updated.tagOrder,
        customTags: updated.customTags,
        contextID: tagContextID
      )
      return true
    } catch {
      tagPreferences.syncFromServer(
        tagOrder: previousOrder,
        customTags: previousCustom,
        contextID: tagContextID
      )
      settings = settings.updatingTags(tagOrder: previousOrder, customTags: previousCustom)
      return false
    }
  }

  private var tagContextID: String? {
    currentContextID ?? baseURL?.absoluteString
  }

  func saveGitHub(_ updated: SettingsDraft) async -> Bool {
    guard updated.isGitHubValid else {
      writeState = .failed(L10n.tr("GitHub／Gist 参数无效，请检查超时、批次和 age 私钥"))
      return false
    }
    return await save(updated, patch: updated.githubPatch, section: "GitHub／Gist")
  }

  func saveRequest(_ updated: SettingsDraft) async -> Bool {
    guard updated.isRequestValid else {
      writeState = .failed(L10n.tr("请求配置无效：超时和并发数必须符合范围"))
      return false
    }
    return await save(updated, patch: updated.requestPatch, section: L10n.tr("请求"))
  }

  func saveCache(_ updated: SettingsDraft) async -> Bool {
    guard updated.isCacheValid else {
      writeState = .failed(L10n.tr("缓存配置无效：TTL 必须为正数，日志上限不能为负数"))
      return false
    }
    return await save(updated, patch: updated.cachePatch, section: L10n.tr("缓存与日志"))
  }

  func saveAppearance(_ updated: SettingsDraft) async -> Bool {
    await save(updated, patch: updated.appearancePatch, section: L10n.tr("前端外观"))
  }

  func syncGist(
    action: GistSyncAction,
    tokenStrategy: GistDownloadTokenStrategy? = nil,
    rememberStrategy: Bool = false
  ) async {
    guard !draft.gistToken.isEmpty else {
      writeState = .failed(L10n.tr("请先配置 Gist Token"))
      return
    }
    if draft.gistUpload == .age, draft.ageSecretKey.isEmpty {
      writeState = .failed(L10n.tr("age 备份需要先配置私钥"))
      return
    }
    writeState = .submitting(action == .upload ? L10n.tr("正在上传 Gist 备份") : L10n.tr("正在下载 Gist 备份"))
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return
    }
    do {
      if action == .download,
        rememberStrategy,
        let strategy = tokenStrategy,
        strategy != .ask
      {
        settings = try await service.update(
          ["gistDownloadTokenStrategy": .string(strategy.rawValue)],
          baseURL: baseURL
        )
        draft = SettingsDraft(settings: settings)
        try persistSecrets()
      }

      let keep: [String]
      let encode: GistUploadMode?
      let effectiveStrategy: GistDownloadTokenStrategy?
      switch action {
      case .upload:
        keep = []
        encode = draft.gistUpload
        effectiveStrategy = nil
      case .download:
        effectiveStrategy = tokenStrategy
        keep = tokenStrategy.map(SettingsService.downloadKeepKeys(for:)) ?? []
        encode = nil
      }

      try await service.syncGist(
        action: action,
        keep: keep,
        encode: encode,
        tokenStrategy: effectiveStrategy,
        baseURL: baseURL
      )
      await load(force: true)
      writeState = .succeeded(action == .upload ? L10n.tr("Gist 备份上传成功") : L10n.tr("Gist 备份下载成功"))
    } catch {
      writeState = .failed(error.localizedDescription)
    }
  }

  func downloadBackup() async -> URL? {
    writeState = .submitting(L10n.tr("正在导出完整备份"))
    do {
      guard let baseURL, let service else {
        throw SettingsStoreError.missingConnection
      }
      let file = try await service.downloadStorage(baseURL: baseURL)
      let filename = Self.resolvedBackupFilename(suggested: file.suggestedFilename)
      let directory = Self.backupExportDirectory()
      let fileManager = FileManager.default
      try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
      let canonicalDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
      Self.cleanupPreviousBackupExports(in: canonicalDirectory, fileManager: fileManager)
      let url = try Self.resolvedBackupExportURL(filename: filename, in: canonicalDirectory)
      try file.data.write(to: url, options: .atomic)
      writeState = .succeeded(L10n.tr("完整备份已导出"))
      return url
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  /// 基于规范化后的导出目录构造并校验目标文件路径，兼容真机 `/var -> /private/var` 符号链接。
  nonisolated static func resolvedBackupExportURL(
    filename: String,
    in directory: URL
  ) throws -> URL {
    guard
      !filename.isEmpty,
      filename != ".",
      filename != "..",
      !filename.contains("/"),
      !filename.contains("\\")
    else {
      throw SettingsStoreError.invalidBackupExportPath
    }
    let canonicalDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
    let url = canonicalDirectory.appending(component: filename, directoryHint: .notDirectory)
    let expectedDirPath = normalizedDirectoryPath(canonicalDirectory)
    let actualParentPath = normalizedDirectoryPath(
      url.deletingLastPathComponent().standardizedFileURL
    )
    guard
      actualParentPath == expectedDirPath,
      url.lastPathComponent == filename
    else {
      throw SettingsStoreError.invalidBackupExportPath
    }
    return url
  }

  nonisolated private static func normalizedDirectoryPath(_ url: URL) -> String {
    var path = url.path(percentEncoded: false)
    while path.count > 1, path.hasSuffix("/") {
      path.removeLast()
    }
    return path
  }

  /// 规范化备份导出文件名，清洗非法字符并确保始终包含 `.json` 扩展名。
  nonisolated static func resolvedBackupFilename(
    suggested: String?,
    fallbackDate: Date = .now
  ) -> String {
    let defaultName = "sub-store-backup-\(timestamp(for: fallbackDate)).json"
    let sanitized = ExportFilenameSanitizer.sanitized(
      suggested ?? defaultName,
      fallback: "sub-store-backup.json"
    )
    if sanitized.lowercased().hasSuffix(".json") {
      return sanitized
    }
    let trimmedDots = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    if trimmedDots.isEmpty {
      return "sub-store-backup.json"
    }
    return "\(trimmedDots).json"
  }

  nonisolated static func backupExportDirectory(
    baseDirectory: URL = FileManager.default.temporaryDirectory
  ) -> URL {
    baseDirectory.appending(path: "SubStoreBackupExports", directoryHint: .isDirectory)
  }

  nonisolated private static func cleanupPreviousBackupExports(
    in directory: URL,
    fileManager: FileManager
  ) {
    guard
      let entries = try? fileManager.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: nil
      )
    else {
      return
    }
    for entry in entries {
      try? fileManager.removeItem(at: entry)
    }
  }

  func restoreBackup(data: Data) async -> Bool {
    do {
      let content = try validatedBackupContent(data)
      writeState = .submitting(L10n.tr("正在恢复完整备份"))
      guard let baseURL, let service else {
        throw SettingsStoreError.missingConnection
      }
      try await service.restoreStorage(content: content, baseURL: baseURL)
      writeState = .succeeded(L10n.tr("完整备份恢复成功，请刷新各资源列表"))
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  @discardableResult
  func refreshCache() async -> Bool {
    writeState = .submitting(L10n.tr("正在清理后端缓存"))
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      try await service.refresh(baseURL: baseURL)
      writeState = .succeeded(L10n.tr("Artifact Store 已刷新，资源缓存已清理"))
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  func clearBackendData() async -> Bool {
    writeState = .submitting(L10n.tr("正在清理后端全部数据"))
    let emptyStorage =
      #"{"settings":{"istabBar2":false,"istabBar3":false}}"#
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      try await service.restoreStorage(content: emptyStorage, baseURL: baseURL)
      settings = RemoteSettings()
      draft = SettingsDraft()
      remoteTagSummaries = nil
      tagPreferences.syncFromServer(tagOrder: [], customTags: [], contextID: tagContextID)
      try persistSecrets()
      writeState = .succeeded(L10n.tr("后端全部数据已清理，请重新加载各资源列表"))
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  func generateAgeKey(type: AgeKeyType) async -> String? {
    writeState = .submitting(L10n.tr("正在生成 age 密钥"))
    do {
      guard let baseURL, let ageService else {
        throw SettingsStoreError.missingConnection
      }
      let pair = try await ageService.generateKeyPair(type: type, baseURL: baseURL)
      draft.ageSecretKey = pair.secretKey
      derivedAgePublicKey = pair.publicKey
      try persistSecrets()
      writeState = .succeeded(L10n.tr("age 密钥已生成，私钥已写入系统钥匙串"))
      return pair.secretKey
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  func deriveAgePublicKey(secretKey: String) async -> String? {
    guard !secretKey.isEmpty else { return nil }
    writeState = .submitting(L10n.tr("正在派生 age 公钥"))
    do {
      guard let baseURL, let ageService else {
        throw SettingsStoreError.missingConnection
      }
      let key = try await ageService.derivePublicKey(
        secretKey: secretKey,
        baseURL: baseURL
      ).publicKey
      derivedAgePublicKey = key
      writeState = .succeeded(L10n.tr("age 公钥已派生"))
      return key
    } catch {
      writeState = .failed(error.localizedDescription)
      return nil
    }
  }

  func clearWriteState() {
    writeState = .ready
  }

  private var isFailed: Bool {
    if case .failed = loadState { return true }
    return false
  }

  private func save(
    _ updated: SettingsDraft,
    patch: [String: JSONValue],
    section: String
  ) async -> Bool {
    writeState = .submitting(L10n.tr("正在保存%@配置", section))
    guard let baseURL, let service else {
      writeState = .failed(L10n.tr("尚未连接后端"))
      return false
    }
    do {
      settings = try await service.update(patch, baseURL: baseURL)
      draft = SettingsDraft(settings: settings)
      tagPreferences.syncFromServer(
        tagOrder: settings.tagOrder,
        customTags: settings.customTags,
        contextID: tagContextID
      )
      try persistSecrets()
      writeState = .succeeded(L10n.tr("%@配置已保存", section))
      return true
    } catch {
      writeState = .failed(error.localizedDescription)
      return false
    }
  }

  private func persistSecrets() throws {
    guard let profileID else { return }
    try persist(draft.gistToken, key: Self.gistTokenVaultKey(for: profileID))
    try persist(draft.ageSecretKey, key: Self.ageSecretKeyVaultKey(for: profileID))
    let normalizedPlatform = draft.syncPlatform
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let resolvedPlatform = normalizedPlatform.isEmpty ? "github" : normalizedPlatform
    defaults.set(resolvedPlatform, forKey: Self.syncPlatformDefaultsKey(for: profileID))
  }

  private func persist(_ value: String, key: String) throws {
    if value.isEmpty {
      try secureStore.removeValue(for: key)
    } else {
      try secureStore.set(Data(value.utf8), for: key)
    }
  }

  private func validatedBackupContent(_ data: Data) throws -> String {
    guard data.count <= 20 * 1_024 * 1_024 else {
      throw SettingsStoreError.backupTooLarge
    }
    guard let rawContent = String(data: data, encoding: .utf8) else {
      throw SettingsStoreError.invalidBackup
    }
    let content = rawContent.hasPrefix("\u{FEFF}") ? String(rawContent.dropFirst()) : rawContent
    let normalizedData = Data(content.utf8)
    if let object = Self.jsonObject(from: normalizedData) {
      let minifiedData = try JSONSerialization.data(
        withJSONObject: object,
        options: [.withoutEscapingSlashes]
      )
      guard let minified = String(data: minifiedData, encoding: .utf8) else {
        throw SettingsStoreError.invalidBackup
      }
      return minified
    }
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      let decoded = Self.decodeStrictBase64(trimmed),
      decoded.count <= 20 * 1_024 * 1_024,
      Self.jsonObject(from: decoded) != nil
    else {
      throw SettingsStoreError.invalidBackup
    }
    return trimmed
  }

  private static func jsonObject(from data: Data) -> [String: Any]? {
    try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  private static func decodeStrictBase64(_ value: String) -> Data? {
    guard !value.isEmpty else { return nil }
    var compact = String()
    compact.reserveCapacity(value.count)
    for scalar in value.unicodeScalars {
      if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        continue
      }
      let isBase64Scalar =
        (scalar.value >= 0x41 && scalar.value <= 0x5A)
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || (scalar.value >= 0x30 && scalar.value <= 0x39)
        || scalar == "+"
        || scalar == "/"
        || scalar == "="
      guard isBase64Scalar else { return nil }
      compact.unicodeScalars.append(scalar)
    }
    guard !compact.isEmpty else { return nil }
    return Data(base64Encoded: compact)
  }

  nonisolated private static func timestamp(for date: Date) -> String {
    date.formatted(
      .iso8601
        .year()
        .month()
        .day()
        .timeZone(separator: .omitted)
    )
  }
}

enum SettingsStoreError: LocalizedError {
  case missingConnection
  case invalidBackup
  case backupTooLarge
  case invalidBackupExportPath

  var errorDescription: String? {
    switch self {
    case .missingConnection:
      L10n.tr("尚未连接后端")
    case .invalidBackup:
      L10n.tr("备份必须是有效的 JSON 对象或 Base64 JSON")
    case .backupTooLarge:
      L10n.tr("备份文件超过 20 MB 安全上限")
    case .invalidBackupExportPath:
      L10n.tr("无法生成安全的备份导出路径")
    }
  }
}
