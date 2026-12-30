import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppState {
  enum Phase: Equatable {
    case booting
    case needsConnection
    case connecting
    case connected
    case failed(message: String)
  }

  private(set) var phase: Phase = .booting
  private(set) var isBootstrappingConnection = false
  private(set) var currentProfile: BackendProfile?
  private(set) var environment: BackendEnvironment?
  private(set) var lastEnvironmentRefreshedAt: Date?
  private(set) var securityWarning: String?
  private(set) var profiles: [BackendProfile] = []
  private(set) var connectionContextID = UUID()
  private(set) var switchingProfileID: UUID?
  private(set) var availableUpdate: AppUpdateRelease?
  private(set) var isCheckingUpdate = false
  private(set) var lastCheckedUpdateAt: Date?
  private(set) var lastUpdateFailure: AppUpdateFailureDetail?
  private(set) var pendingWhatsNewRelease: AppWhatsNewRelease?
  var showsWhatsNewSheet = false
  var showsUpdateAvailableSheet = false
  var showsUpdateFailureSheet = false
  var showsGitHubTokenSettingsSheet = false
  let backendMenu = BackendScopeMenuState()

  /// 当前是否检测到新版本客户端（联动底部设置角标、顶栏红点与设置页「关于」提醒）。
  var hasAvailableUpdate: Bool {
    availableUpdate != nil
  }

  /// 当前是否正处于平滑切换后端探测中。
  var isSwitchingBackend: Bool {
    switchingProfileID != nil
  }

  /// 当前正在切换的目标后端（供顶栏胶囊呈现切换中目标名称）。
  var switchingProfile: BackendProfile? {
    guard let switchingProfileID else { return nil }
    return profiles.first { $0.id == switchingProfileID }
  }

  private let profileStore: BackendProfileStore
  private let environmentService: EnvironmentService
  let updateService: AppUpdateService
  let whatsNewStore: AppWhatsNewStore
  @ObservationIgnored
  let apiClient: any APIClient
  @ObservationIgnored
  private let now: @Sendable () -> Date
  @ObservationIgnored
  private var connectionTask: Task<Void, Never>?
  @ObservationIgnored
  private var environmentRefreshTask: Task<BackendEnvironment?, Never>?
  @ObservationIgnored
  private var environmentRefreshProfileID: UUID?
  @ObservationIgnored
  private var environmentRefreshTaskID: UUID?
  @ObservationIgnored
  private var hasEnteredBackgroundSinceLastActive = false
  @ObservationIgnored
  private var silentUpdateTask: Task<Void, Never>?
  @ObservationIgnored
  private weak var attachedNotifications: AppNotificationCenter?
  @ObservationIgnored
  private var hasEvaluatedWhatsNewOnLaunch = false
  @ObservationIgnored
  private var hasShownWhatsNewInSession = false
  @ObservationIgnored
  private var hasAutoPresentedUpdateVersionInSession: String?

  func attachNotifications(_ center: AppNotificationCenter) {
    attachedNotifications = center
  }

  static func resolvedBackendName(_ name: String?, fallbackURL url: URL) -> String {
    let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (trimmed?.isEmpty == false ? trimmed : nil) ?? (url.host ?? "Sub-Store")
  }

  init(
    profileStore: BackendProfileStore? = nil,
    environmentService: EnvironmentService? = nil,
    apiClient: (any APIClient)? = nil,
    updateService: AppUpdateService? = nil,
    whatsNewStore: AppWhatsNewStore? = nil,
    now: @escaping @Sendable () -> Date = { .now }
  ) {
    let client = apiClient ?? URLSessionAPIClient()
    self.apiClient = client
    self.now = now
    self.profileStore = profileStore ?? BackendProfileStore()
    self.environmentService = environmentService ?? EnvironmentService(client: client)
    self.updateService = updateService ?? AppUpdateService()
    self.whatsNewStore = whatsNewStore ?? AppWhatsNewStore()
    self.profiles = self.profileStore.profiles()
    self.currentProfile = self.profileStore.currentProfile()
    self.lastCheckedUpdateAt = self.updateService.lastCheckedAt
    if let cached = self.updateService.latestRelease,
      SemanticVersionComparator.isNewer(cached.version, than: Self.currentAppVersion)
    {
      self.availableUpdate = cached
    }
  }

  /// 绑定当前后端与设置存储，供更新服务在复用 Gist 令牌时动态读取平台与密钥。
  func bindUpdateGistContext(settingsStore: SettingsStore?) {
    updateService.bindGistTokenContext(appState: self, settingsStore: settingsStore)
  }

  /// 通知更新服务刷新 Gist 令牌复用状态。
  func notifyUpdateGistContextChanged() {
    updateService.notifyGistTokenContextChanged()
  }

  /// 当前客户端版本号（读取 `CFBundleShortVersionString`）。
  static var currentAppVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
  }

  /// 启动时后台静默检查更新：不阻塞冷启动、失败静默忽略，发现新版本自动点亮设置与关于提醒。
  func checkForUpdatesSilently(currentVersion: String? = nil) {
    if ProcessInfo.processInfo.arguments.contains("--ui-testing-connection") {
      return
    }
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      return
    }
    guard silentUpdateTask == nil else { return }
    let resolvedVersion = currentVersion ?? Self.currentAppVersion
    silentUpdateTask = Task {
      defer { silentUpdateTask = nil }
      let outcome = await updateService.checkLatestRelease(
        currentVersion: resolvedVersion,
        manual: false
      )
      guard !Task.isCancelled else { return }
      switch outcome {
      case .updateAvailable(let release):
        lastCheckedUpdateAt = updateService.lastCheckedAt ?? .now
        availableUpdate = release
      case .upToDate:
        lastCheckedUpdateAt = updateService.lastCheckedAt ?? .now
        availableUpdate = nil
      case .failed:
        // 静默检查失败不打扰用户
        break
      }
    }
  }

  /// 冷启动时快照评估是否需要展示本版本 What's New（必须在全新用户首次连接后端前执行，避免误判全新安装）。
  func prepareWhatsNewOnLaunch(currentVersion: String? = nil) {
    guard !hasEvaluatedWhatsNewOnLaunch else { return }
    hasEvaluatedWhatsNewOnLaunch = true
    let resolvedVersion = currentVersion ?? Self.currentAppVersion
    pendingWhatsNewRelease = whatsNewStore.evaluateLaunch(
      currentVersion: resolvedVersion,
      hasExistingProfiles: !profiles.isEmpty
    )
  }

  /// 进入主界面后优先尝试弹出待展示的 What's New 弹窗。
  @discardableResult
  func presentPendingWhatsNewIfNeeded() -> Bool {
    guard pendingWhatsNewRelease != nil, !showsWhatsNewSheet else { return false }
    showsWhatsNewSheet = true
    hasShownWhatsNewInSession = true
    return true
  }

  /// 用户点击「知道了」或关闭 What's New 弹窗后落盘已读版本号，避免同版本重复弹出。
  func markWhatsNewSeen(currentVersion: String? = nil) {
    let seenVersion = pendingWhatsNewRelease?.version ?? currentVersion ?? Self.currentAppVersion
    whatsNewStore.markSeen(version: seenVersion)
    pendingWhatsNewRelease = nil
    showsWhatsNewSheet = false
  }

  /// 手动展示「发现新版本」详情弹窗（不受「稍后」暂缓记录限制）。
  func presentUpdateAvailableSheet() {
    guard availableUpdate != nil else { return }
    showsUpdateAvailableSheet = true
  }

  /// 点击「发现新版本」弹窗中的「稍后」：记录该版本已暂缓并关闭弹窗。
  func deferAvailableUpdate() {
    if let release = availableUpdate {
      updateService.deferUpdate(version: release.version)
    }
    showsUpdateAvailableSheet = false
  }

  /// 判断静默更新检查发现的新版本在本次启动中是否应自动弹窗提醒。
  func shouldAutoPresentUpdateSheet(for release: AppUpdateRelease) -> Bool {
    if hasShownWhatsNewInSession || pendingWhatsNewRelease != nil {
      return false
    }
    if updateService.isVersionDeferred(release.version) {
      return false
    }
    let normalized = SemanticVersionComparator.normalizedVersion(from: release.version)
    if hasAutoPresentedUpdateVersionInSession == normalized {
      return false
    }
    return true
  }

  /// 进入主界面后按条件自动弹出一次「发现新版本」弹窗（不与 What's New 冲突、不重复打扰已暂缓版本）。
  @discardableResult
  func presentStartupUpdateSheetIfNeeded() -> Bool {
    guard let release = availableUpdate,
      !showsUpdateAvailableSheet,
      shouldAutoPresentUpdateSheet(for: release)
    else {
      return false
    }
    hasAutoPresentedUpdateVersionInSession = SemanticVersionComparator.normalizedVersion(
      from: release.version
    )
    showsUpdateAvailableSheet = true
    return true
  }

  /// 用户在「关于」页面或失败弹窗主动检查更新。
  @discardableResult
  func checkForUpdatesManually(
    currentVersion: String? = nil,
    presentFailureSheetIfActionable: Bool = true,
    presentUpdateSheetIfAvailable: Bool = true
  ) async -> AppUpdateCheckResult {
    let resolvedVersion = currentVersion ?? Self.currentAppVersion
    isCheckingUpdate = true
    defer { isCheckingUpdate = false }
    let outcome = await updateService.checkLatestRelease(
      currentVersion: resolvedVersion,
      manual: true
    )
    switch outcome {
    case .updateAvailable(let release):
      lastCheckedUpdateAt = updateService.lastCheckedAt ?? .now
      availableUpdate = release
      lastUpdateFailure = nil
      showsUpdateFailureSheet = false
      if presentUpdateSheetIfAvailable {
        showsUpdateAvailableSheet = true
      }
      return .updateAvailable(release)
    case .upToDate:
      lastCheckedUpdateAt = updateService.lastCheckedAt ?? .now
      availableUpdate = nil
      lastUpdateFailure = nil
      showsUpdateFailureSheet = false
      showsUpdateAvailableSheet = false
      return .upToDate(currentVersion: resolvedVersion)
    case .failed(let detail):
      lastUpdateFailure = detail
      if presentFailureSheetIfActionable, detail.isActionableAuthOrRateLimit {
        showsUpdateFailureSheet = true
      }
      return .failed(message: detail.shortSummary())
    }
  }

  func bootstrap() async {
    guard phase == .booting else { return }

    if ProcessInfo.processInfo.arguments.contains("--ui-testing-connection") {
      isBootstrappingConnection = false
      phase = .needsConnection
      return
    }

    guard let profile = profileStore.currentProfile() else {
      isBootstrappingConnection = false
      phase = .needsConnection
      return
    }
    isBootstrappingConnection = true
    await probe(profile: profile, persist: false)
    isBootstrappingConnection = false
  }

  func connect(address: String, name: String? = nil, shareBaseAddress: String? = nil) {
    connectionTask?.cancel()
    switchingProfileID = nil
    connectionTask = Task {
      do {
        let url = try BackendProfile.normalizedURL(from: address)
        let profile = BackendProfile(
          id: UUID(),
          name: Self.resolvedBackendName(name, fallbackURL: url),
          baseURL: url,
          shareBaseURL: try normalizedOptionalURL(shareBaseAddress),
          createdAt: .now
        )
        await probe(profile: profile, persist: true)
      } catch is CancellationError {
        phase = .needsConnection
      } catch {
        phase = .failed(message: error.localizedDescription)
      }
    }
  }

  func cancelConnection() {
    connectionTask?.cancel()
    connectionTask = nil
    phase = .needsConnection
  }

  func retry() {
    guard let currentProfile else {
      phase = .needsConnection
      return
    }
    connectionTask?.cancel()
    connectionTask = Task {
      await probe(profile: currentProfile, persist: false)
    }
  }

  func showConnectionSetup() {
    connectionTask?.cancel()
    isBootstrappingConnection = false
    backendMenu.close()
    backendMenu.showsBackendManagement = false
    phase = .needsConnection
  }

  func dismissConnectionSetup() {
    connectionTask?.cancel()
    connectionTask = nil
    if currentProfile != nil, environment != nil {
      phase = .connected
    } else if let fallbackProfile = currentProfile ?? profiles.first {
      switchBackend(to: fallbackProfile)
    } else {
      phase = .needsConnection
    }
  }

  /// 在已有连接状态下新增后端并探测连通性：
  /// 探测期间不修改 `phase` 与 `currentProfile`，避免底层 `RootView` 卸载当前页面或弹窗；
  /// 探测成功后持久化保存、更新 `profiles` 并切换至新后端。
  @discardableResult
  func addAndConnectBackend(
    address: String,
    name: String? = nil,
    shareBaseAddress: String? = nil
  ) async throws -> BackendProfile {
    let url = try BackendProfile.normalizedURL(from: address)
    let profile = BackendProfile(
      id: UUID(),
      name: Self.resolvedBackendName(name, fallbackURL: url),
      baseURL: url,
      shareBaseURL: try normalizedOptionalURL(shareBaseAddress),
      createdAt: .now
    )
    let probedEnvironment = try await environmentService.probe(baseURL: profile.baseURL)
    try Task.checkCancellation()
    try profileStore.save(profile)
    cancelPendingEnvironmentRefresh()
    profiles = profileStore.profiles()
    currentProfile = profile
    environment = probedEnvironment
    lastEnvironmentRefreshedAt = now()
    securityWarning =
      profile.usesInsecureHTTP
      ? L10n.tr("当前后端使用未加密 HTTP。请仅在可信局域网、VPN 或受保护网关中使用。")
      : nil
    switchingProfileID = nil
    connectionContextID = UUID()
    phase = .connected
    updateService.notifyGistTokenContextChanged()
    return profile
  }

  func switchBackend(
    to profile: BackendProfile,
    notifications: AppNotificationCenter? = nil,
    force: Bool = false
  ) {
    if !force, currentProfile?.id == profile.id, phase == .connected {
      if switchingProfileID != nil {
        connectionTask?.cancel()
        connectionTask = nil
        switchingProfileID = nil
      }
      return
    }

    let activeNotifications = notifications ?? attachedNotifications

    if phase == .connected {
      connectionTask?.cancel()
      switchingProfileID = profile.id
      connectionTask = Task {
        await smoothSwitch(
          to: profile,
          notifications: activeNotifications,
          fallbackToFailureOnError: false
        )
      }
      return
    }

    connectionTask?.cancel()
    switchingProfileID = nil
    profileStore.select(profile.id)
    connectionTask = Task {
      await probe(profile: profile, persist: false)
    }
  }

  func testBackend(_ profile: BackendProfile) async -> BackendProbeResult {
    do {
      let environment = try await environmentService.probe(baseURL: profile.baseURL)
      if phase == .connected,
        !isSwitchingBackend,
        let currentProfile,
        currentProfile.id == profile.id,
        currentProfile.baseURL == profile.baseURL
      {
        self.environment = environment
        self.lastEnvironmentRefreshedAt = now()
      }
      return .succeeded(environment)
    } catch {
      return .failed(error.localizedDescription)
    }
  }

  func refreshEnvironment() async throws -> BackendEnvironment {
    guard let profile = currentProfile else {
      throw AppStateError.missingBackend
    }
    let profileID = profile.id
    let environment = try await environmentService.probe(baseURL: profile.baseURL)
    try Task.checkCancellation()
    guard currentProfile?.id == profileID else {
      throw CancellationError()
    }
    self.environment = environment
    self.lastEnvironmentRefreshedAt = now()
    return environment
  }

  /// 静默刷新当前后端环境（`GET /api/utils/env`），更新后端版本与能力开关。
  @discardableResult
  func refreshEnvironmentSilently(
    force: Bool = false,
    minimumInterval: TimeInterval = 3
  ) async -> BackendEnvironment? {
    guard phase == .connected, !isSwitchingBackend, let profile = currentProfile else {
      return nil
    }
    let profileID = profile.id
    let requestContextID = connectionContextID

    if let existingTask = environmentRefreshTask,
      environmentRefreshProfileID == profileID
    {
      return await existingTask.value
    }

    if !force,
      let lastRefreshedAt = lastEnvironmentRefreshedAt,
      now().timeIntervalSince(lastRefreshedAt) < minimumInterval
    {
      return environment
    }

    let taskID = UUID()
    let task = Task<BackendEnvironment?, Never> { @MainActor [weak self] in
      guard let self else { return nil }
      defer {
        if self.environmentRefreshTaskID == taskID {
          self.environmentRefreshTask = nil
          self.environmentRefreshProfileID = nil
          self.environmentRefreshTaskID = nil
        }
      }
      do {
        let probed = try await self.environmentService.probe(baseURL: profile.baseURL)
        guard !Task.isCancelled,
          self.phase == .connected,
          !self.isSwitchingBackend,
          self.currentProfile?.id == profileID,
          self.connectionContextID == requestContextID
        else {
          return nil
        }
        self.environment = probed
        self.lastEnvironmentRefreshedAt = self.now()
        return probed
      } catch {
        return nil
      }
    }

    environmentRefreshTask = task
    environmentRefreshProfileID = profileID
    environmentRefreshTaskID = taskID
    return await task.value
  }

  /// 同步记录 `scenePhase` 迁移并判断是否应触发后端环境静默刷新。
  func consumeScenePhaseRefreshTrigger(
    from oldPhase: ScenePhase,
    to newPhase: ScenePhase,
    staleInterval: TimeInterval = 300
  ) -> Bool {
    if newPhase == .background {
      hasEnteredBackgroundSinceLastActive = true
      return false
    }
    if oldPhase == .background {
      hasEnteredBackgroundSinceLastActive = true
    }
    guard newPhase == .active else {
      return false
    }

    let returnedFromBackground = hasEnteredBackgroundSinceLastActive
    hasEnteredBackgroundSinceLastActive = false

    let isStale =
      lastEnvironmentRefreshedAt.map {
        now().timeIntervalSince($0) >= staleInterval
      } ?? false

    return returnedFromBackground || isStale
  }

  /// 响应应用前后台切换：经过 `.background` 回到 `.active` 时静默检查更新后端版本；
  /// 未进后台的瞬态失焦（如拉下拉通知栏）不误触发，仅在距上次刷新超过 `staleInterval` 时兜底刷新。
  @discardableResult
  func handleScenePhaseChange(
    from oldPhase: ScenePhase,
    to newPhase: ScenePhase,
    minimumInterval: TimeInterval = 3,
    staleInterval: TimeInterval = 300
  ) async -> BackendEnvironment? {
    guard
      consumeScenePhaseRefreshTrigger(
        from: oldPhase,
        to: newPhase,
        staleInterval: staleInterval
      )
    else {
      return nil
    }
    return await refreshEnvironmentSilently(
      force: false,
      minimumInterval: minimumInterval
    )
  }

  /// 调用后端 `GET /api/utils/refresh` 清理缓存，并在成功后静默同步后端版本与能力。
  func refreshBackendCache() async throws {
    guard let profile = currentProfile else {
      throw AppStateError.missingBackend
    }
    let profileID = profile.id
    try await environmentService.refreshCache(baseURL: profile.baseURL)
    if currentProfile?.id == profileID {
      await refreshEnvironmentSilently(force: true)
    }
  }

  /// 顶栏后端胶囊主显示名。
  var backendDisplayTitle: String {
    if let profile = currentProfile {
      let trimmed = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? (profile.baseURL.host ?? "Sub-Store") : trimmed
    }
    return L10n.tr("未连接")
  }

  /// 顶栏菜单副标题（脱敏 host）。
  var backendSummarySubtitle: String {
    if let profile = currentProfile {
      return Self.redactedHostSummary(for: profile.baseURL)
    }
    return L10n.tr("点击管理后端")
  }

  /// 顶栏菜单 Header 展示的后端运行环境信息（如 `Node v2.34.6`）。
  var backendEnvironmentSummary: String {
    if let environment {
      if let version = environment.version, !version.isEmpty {
        return "\(environment.backend) v\(version)"
      }
      return environment.backend
    }
    return "Sub-Store"
  }

  /// 顶栏胶囊 8pt 连接状态圆点语义色。
  var backendStatusColor: Color {
    if isSwitchingBackend {
      return SubStorePalette.attentionDot
    }
    return switch phase {
    case .connected: SubStorePalette.online
    case .connecting, .booting: SubStorePalette.attentionDot
    case .failed, .needsConnection: SubStorePalette.dangerStrong
    }
  }

  static func redactedHostSummary(for url: URL) -> String {
    guard let host = url.host, !host.isEmpty else {
      return url.scheme ?? L10n.tr("后端")
    }
    if let port = url.port {
      return "\(host):\(port)"
    }
    return host
  }

  func removeBackend(
    _ profile: BackendProfile,
    notifications: AppNotificationCenter? = nil
  ) {
    let activeNotifications = notifications ?? attachedNotifications
    do {
      try profileStore.remove(profile.id)
      profiles = profileStore.profiles()

      if switchingProfileID == profile.id {
        connectionTask?.cancel()
        connectionTask = nil
        switchingProfileID = nil
      }

      activeNotifications?.show(
        title: L10n.tr("已删除后端“%@”", profile.name),
        kind: .success,
        channel: "backend.delete"
      )

      if currentProfile?.id == profile.id {
        if let fallbackProfile = profiles.first {
          profileStore.select(fallbackProfile.id)
          if phase == .connected {
            connectionTask?.cancel()
            switchingProfileID = fallbackProfile.id
            connectionTask = Task {
              await smoothSwitch(
                to: fallbackProfile,
                notifications: activeNotifications,
                fallbackToFailureOnError: true
              )
            }
          } else {
            switchBackend(to: fallbackProfile, notifications: activeNotifications)
          }
        } else {
          connectionTask?.cancel()
          connectionTask = nil
          cancelPendingEnvironmentRefresh()
          switchingProfileID = nil
          currentProfile = nil
          environment = nil
          lastEnvironmentRefreshedAt = nil
          securityWarning = nil
          backendMenu.close()
          backendMenu.showsBackendManagement = false
          connectionContextID = UUID()
          phase = .needsConnection
          updateService.notifyGistTokenContextChanged()
        }
      }
    } catch {
      phase = .failed(message: error.localizedDescription)
    }
  }

  func updateBackend(
    _ profile: BackendProfile,
    name: String,
    address: String,
    shareBaseAddress: String
  ) -> String? {
    do {
      let updated = BackendProfile(
        id: profile.id,
        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
        baseURL: try BackendProfile.normalizedURL(from: address),
        shareBaseURL: try normalizedOptionalURL(shareBaseAddress),
        createdAt: profile.createdAt
      )
      guard !updated.name.isEmpty else {
        return L10n.tr("后端名称不能为空")
      }
      try profileStore.save(
        updated,
        makeCurrent: currentProfile?.id == profile.id
      )
      profiles = profileStore.profiles()
      if currentProfile?.id == profile.id {
        switchBackend(to: updated, force: true)
      }
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  /// 在主界面已挂载（`.connected`）时执行无闪烁后台探测与 `WindowCrossFade` 原子切换。
  private func smoothSwitch(
    to profile: BackendProfile,
    notifications: AppNotificationCenter?,
    fallbackToFailureOnError: Bool
  ) async {
    let targetID = profile.id
    do {
      let probedEnvironment = try await environmentService.probe(baseURL: profile.baseURL)
      try Task.checkCancellation()
      profileStore.select(profile.id)
      let warning: String? =
        profile.usesInsecureHTTP
        ? L10n.tr("当前后端使用未加密 HTTP。请仅在可信局域网、VPN 或受保护网关中使用。")
        : nil

      cancelPendingEnvironmentRefresh()
      WindowCrossFade.perform(duration: 0.24) {
        self.currentProfile = profile
        self.environment = probedEnvironment
        self.lastEnvironmentRefreshedAt = self.now()
        self.securityWarning = warning
        self.connectionContextID = UUID()
        self.phase = .connected
        self.switchingProfileID = nil
      }
      updateService.notifyGistTokenContextChanged()

      notifications?.show(
        title: L10n.tr("已切换至 %@", profile.name),
        kind: .success,
        channel: "backend.switch"
      )
    } catch let error as NetworkError where error == .canceled {
      if switchingProfileID == targetID {
        switchingProfileID = nil
      }
    } catch is CancellationError {
      if switchingProfileID == targetID {
        switchingProfileID = nil
      }
    } catch {
      if switchingProfileID == targetID {
        switchingProfileID = nil
      }
      notifications?.show(
        title: L10n.tr("切换至“%@”失败：%@", profile.name, error.localizedDescription),
        kind: .error,
        channel: "backend.switch"
      )
      if fallbackToFailureOnError {
        cancelPendingEnvironmentRefresh()
        currentProfile = profile
        environment = nil
        lastEnvironmentRefreshedAt = nil
        securityWarning =
          profile.usesInsecureHTTP
          ? L10n.tr("当前后端使用未加密 HTTP。请仅在可信局域网、VPN 或受保护网关中使用。")
          : nil
        connectionContextID = UUID()
        phase = .failed(message: error.localizedDescription)
      }
    }
  }

  private func probe(profile: BackendProfile, persist: Bool) async {
    let previousProfile = currentProfile
    let previousEnvironment = environment
    let previousWarning = securityWarning
    phase = .connecting
    if !persist || previousProfile == nil {
      currentProfile = profile
      securityWarning =
        profile.usesInsecureHTTP
        ? L10n.tr("当前后端使用未加密 HTTP。请仅在可信局域网、VPN 或受保护网关中使用。")
        : nil
    }

    do {
      let environment = try await environmentService.probe(baseURL: profile.baseURL)
      try Task.checkCancellation()
      if persist {
        try profileStore.save(profile)
        profiles = profileStore.profiles()
      }
      cancelPendingEnvironmentRefresh()
      self.currentProfile = profile
      self.securityWarning =
        profile.usesInsecureHTTP
        ? L10n.tr("当前后端使用未加密 HTTP。请仅在可信局域网、VPN 或受保护网关中使用。")
        : nil
      self.environment = environment
      self.lastEnvironmentRefreshedAt = now()
      connectionContextID = UUID()
      phase = .connected
      updateService.notifyGistTokenContextChanged()
    } catch let error as NetworkError where error == .canceled {
      if persist, previousProfile != nil {
        self.currentProfile = previousProfile
        self.environment = previousEnvironment
        self.securityWarning = previousWarning
      }
      phase = .needsConnection
    } catch is CancellationError {
      if persist, previousProfile != nil {
        self.currentProfile = previousProfile
        self.environment = previousEnvironment
        self.securityWarning = previousWarning
      }
      phase = .needsConnection
    } catch {
      if persist, previousProfile != nil {
        self.currentProfile = previousProfile
        self.environment = previousEnvironment
        self.securityWarning = previousWarning
      }
      phase = .failed(message: error.localizedDescription)
    }
  }

  private func cancelPendingEnvironmentRefresh() {
    environmentRefreshTask?.cancel()
    environmentRefreshTask = nil
    environmentRefreshProfileID = nil
    environmentRefreshTaskID = nil
  }

  private func normalizedOptionalURL(_ input: String?) throws -> URL? {
    guard let input, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return try BackendProfile.normalizedURL(from: input)
  }
}

enum BackendProbeResult: Equatable, Sendable {
  case succeeded(BackendEnvironment)
  case failed(String)
}

enum AppStateError: LocalizedError {
  case missingBackend

  var errorDescription: String? {
    switch self {
    case .missingBackend:
      L10n.tr("尚未连接后端")
    }
  }
}
