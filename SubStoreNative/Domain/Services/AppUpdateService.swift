import Foundation
import Observation
import UIKit

/// GitHub Release 发布的 iOS 客户端新版本元数据。
nonisolated struct AppUpdateRelease: Equatable, Sendable, Codable {
  let tagName: String
  let version: String
  let title: String
  let notes: String
  let releaseURL: URL
  let ipaDownloadURL: URL?
  let ipaFileName: String?
  let ipaByteSize: Int64?
  let publishedAt: Date?

  /// 供 UI 展示的包体积文本（如 `3.4 MB`）。
  var formattedIPASize: String? {
    guard let ipaByteSize, ipaByteSize > 0 else { return nil }
    return ByteCountFormatter.string(fromByteCount: ipaByteSize, countStyle: .file)
  }
}

/// 手动检查更新的结果分类。
nonisolated enum AppUpdateCheckResult: Equatable, Sendable {
  case updateAvailable(AppUpdateRelease)
  case upToDate(currentVersion: String)
  case failed(message: String)
}

/// 更新检查结构化结果（供服务内部与状态机消费）。
nonisolated enum AppUpdateCheckOutcome: Equatable, Sendable {
  case updateAvailable(AppUpdateRelease)
  case upToDate(AppUpdateRelease?)
  case failed(AppUpdateFailureDetail)
}

/// 更新检查使用的 GitHub API 令牌来源模式。
nonisolated enum AppUpdateGitHubTokenSource: String, CaseIterable, Identifiable, Sendable {
  case none
  case reuseGistToken
  case custom

  var id: Self { self }

  var title: String {
    switch self {
    case .none: L10n.tr("不使用（匿名）")
    case .reuseGistToken: L10n.tr("复用 Gist 令牌")
    case .custom: L10n.tr("独立个人令牌")
    }
  }

  var detailDescription: String {
    switch self {
    case .none:
      L10n.tr("按网络 IP 每小时共享 60 次 GitHub API 请求")
    case .reuseGistToken:
      L10n.tr("直接复用当前激活后端的 GitHub Gist 令牌（自动屏蔽 GitLab 令牌）")
    case .custom:
      L10n.tr("使用独立配置的 GitHub 个人访问令牌，安全保存在系统钥匙串")
    }
  }
}

/// 当前激活后端的 Gist 令牌上下文快照。
nonisolated struct AppUpdateGistTokenSnapshot: Equatable, Sendable {
  let profileID: UUID?
  let profileName: String?
  let syncPlatform: String?
  let token: String?
}

/// 当前激活后端 Gist 令牌的复用可用性状态。
nonisolated enum AppUpdateGistTokenAvailability: Equatable, Sendable {
  case available(token: String, profileName: String?)
  case noActiveBackend
  case unsupportedPlatform(platform: String, profileName: String?)
  case missingToken(profileName: String?)

  var usableToken: String? {
    if case .available(let token, _) = self {
      return token
    }
    return nil
  }

  var isAvailable: Bool {
    usableToken != nil
  }
}

/// GitHub Core API 配额快照。
nonisolated struct AppUpdateRateLimitInfo: Equatable, Sendable, Codable {
  let limit: Int
  let remaining: Int
  let resetAt: Date?
  let usedToken: Bool
  let authenticatedLogin: String?
  let updatedAt: Date
}

/// 结构化更新检查失败原因。
nonisolated enum AppUpdateFailureDetail: Equatable, Sendable {
  case rateLimited(resetAt: Date?, usedToken: Bool)
  case invalidToken
  case network(String)
  case httpStatus(Int)

  var isRateLimited: Bool {
    if case .rateLimited = self { return true }
    return false
  }

  var isInvalidToken: Bool {
    self == .invalidToken
  }

  var isActionableAuthOrRateLimit: Bool {
    isRateLimited || isInvalidToken
  }

  func shortSummary(
    locale: Locale = AppLocalization.currentLocale,
    timeZone: TimeZone = .current
  ) -> String {
    switch self {
    case .rateLimited(let resetAt, _):
      if let resetAt {
        return L10n.tr(
          "GitHub API 访问频率受限，预计 %@ 重置",
          AppUpdateService.formattedResetTime(resetAt, locale: locale, timeZone: timeZone)
        )
      }
      return L10n.tr("GitHub API 访问频率受限，请稍后再试")
    case .invalidToken:
      return L10n.tr("GitHub 令牌无效或已过期，请检查或重新配置")
    case .network(let message):
      return L10n.tr("无法连接 GitHub：%@", message)
    case .httpStatus(let code):
      return L10n.tr("检查更新失败（HTTP %lld）", Int64(code))
    }
  }

  func detailedMessage(
    tokenSource: AppUpdateGitHubTokenSource,
    locale: Locale = AppLocalization.currentLocale,
    timeZone: TimeZone = .current
  ) -> String {
    switch self {
    case .rateLimited(let resetAt, let usedToken):
      if usedToken {
        if let resetAt {
          return L10n.tr(
            "当前 GitHub 令牌的 API 配额已用尽，预计 %@ 重置，请稍后再试或更换其他令牌。",
            AppUpdateService.formattedResetTime(resetAt, locale: locale, timeZone: timeZone)
          )
        }
        return L10n.tr("当前 GitHub 令牌的 API 配额已用尽，请稍后再试或更换其他令牌。")
      } else {
        if let resetAt {
          return L10n.tr(
            "GitHub API 匿名配额已用尽（同网络每小时共享 60 次），预计 %@ 重置，配置 GitHub 令牌可提升至每小时 5,000 次。",
            AppUpdateService.formattedResetTime(resetAt, locale: locale, timeZone: timeZone)
          )
        }
        return L10n.tr(
          "GitHub API 匿名配额已用尽（同网络每小时共享 60 次），配置 GitHub 令牌可提升至每小时 5,000 次。"
        )
      }

    case .invalidToken:
      switch tokenSource {
      case .reuseGistToken:
        return L10n.tr("当前复用的 GitHub Gist 令牌无效或已过期（HTTP 401），请前往同步设置更新，或改用独立 GitHub 令牌。")
      case .custom:
        return L10n.tr("当前配置的独立 GitHub 令牌无效或已过期（HTTP 401），请检查更新或移除后重试。")
      case .none:
        return L10n.tr("GitHub API 身份验证失败（HTTP 401），请检查令牌配置或稍后重试。")
      }

    case .network(let message):
      return L10n.tr("无法连接 GitHub：%@", message)

    case .httpStatus(let code):
      return L10n.tr("检查更新失败（HTTP %lld），请稍后重试或前往 GitHub Releases 查看。", Int64(code))
    }
  }
}

/// 令牌验证与配额查询结果。
nonisolated struct AppUpdateTokenValidationResult: Equatable, Sendable {
  let rateLimit: AppUpdateRateLimitInfo
  let login: String?
  let usedToken: Bool
}

/// 令牌验证与配额查询状态。
nonisolated enum AppUpdateTokenValidationState: Equatable, Sendable {
  case idle
  case checking
  case verified(AppUpdateTokenValidationResult)
  case failed(String)
}

private nonisolated struct GitHubRateLimitResponsePayload: Decodable, Sendable {
  struct Resources: Decodable, Sendable {
    let core: Bucket
  }

  struct Bucket: Decodable, Sendable {
    let limit: Int
    let remaining: Int
    let reset: TimeInterval
  }

  let resources: Resources
}

private nonisolated struct GitHubUserResponsePayload: Decodable, Sendable {
  let login: String
}

// MARK: - 可注入网络拉取协议（支持 100% 离线单测）

nonisolated protocol AppUpdateFetching: Sendable {
  func fetchData(from request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

nonisolated struct URLSessionUpdateFetcher: AppUpdateFetching {
  private let session: URLSession

  init(session: URLSession? = nil, timeoutInterval: TimeInterval = 12) {
    if let session {
      self.session = session
    } else {
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = timeoutInterval
      config.timeoutIntervalForResource = max(timeoutInterval, 30)
      config.requestCachePolicy = .reloadIgnoringLocalCacheData
      self.session = URLSession(configuration: config)
    }
  }

  func fetchData(from request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw AppUpdateError.invalidResponse
    }
    return (data, http)
  }
}

/// 语义化版本号解析与比较（兼容 `v` 前缀、任意段数与 `-prerelease` 标识）。
nonisolated enum SemanticVersionComparator {
  static func normalizedVersion(from raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
      return String(trimmed.dropFirst())
    }
    return trimmed
  }

  /// 返回 `remote` 是否严格新于 `current`。
  static func isNewer(_ remote: String, than current: String) -> Bool {
    compare(remote, current) == .orderedDescending
  }

  static func compare(_ lhsRaw: String, _ rhsRaw: String) -> ComparisonResult {
    let lhs = parse(lhsRaw)
    let rhs = parse(rhsRaw)

    let maxCount = max(lhs.core.count, rhs.core.count)
    for index in 0..<maxCount {
      let left = index < lhs.core.count ? lhs.core[index] : 0
      let right = index < rhs.core.count ? rhs.core[index] : 0
      if left != right {
        return left > right ? .orderedDescending : .orderedAscending
      }
    }

    // 正式版 > 预发布版（如 1.0.1 > 1.0.1-beta.1）
    switch (lhs.prerelease, rhs.prerelease) {
    case (nil, nil):
      return .orderedSame
    case (nil, _?):
      return .orderedDescending
    case (_?, nil):
      return .orderedAscending
    case (let lPre?, let rPre?):
      return lPre.localizedStandardCompare(rPre)
    }
  }

  private static func parse(_ raw: String) -> (core: [Int], prerelease: String?) {
    let normalized = normalizedVersion(from: raw)
    let withoutBuild =
      normalized.split(separator: "+", maxSplits: 1).first.map(String.init) ?? normalized
    let parts = withoutBuild.split(separator: "-", maxSplits: 1).map(String.init)
    let corePart = parts.first ?? ""
    let prerelease = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    let numbers =
      corePart
      .split(separator: ".")
      .map { segment -> Int in
        let digits = segment.prefix { $0.isNumber }
        return Int(digits) ?? 0
      }
    return (numbers.isEmpty ? [0] : numbers, prerelease)
  }
}

/// 支持通过 URL Scheme 直接拉起安装远程 IPA 的常见 iOS 自签/巨魔工具。
/// 注：LCSign、轻松签（ESign）、Feather 等基于 `.ipa` 文件关联的签名工具，
/// 则通过「应用内下载 IPA → 系统打开方式/分享面板」通用通道一键导入签名安装。
nonisolated enum SideloadInstallTool: String, CaseIterable, Identifiable, Sendable {
  case trollStore
  case sideStore
  case altStore

  var id: String { rawValue }

  var title: String {
    switch self {
    case .trollStore: "TrollStore"
    case .sideStore: "SideStore"
    case .altStore: "AltStore"
    }
  }

  var systemImage: String {
    switch self {
    case .trollStore: "sparkles.rectangle.stack"
    case .sideStore: "arrow.down.app"
    case .altStore: "square.and.arrow.down"
    }
  }

  var queryScheme: String {
    switch self {
    case .trollStore: "apple-magnifier"
    case .sideStore: "sidestore"
    case .altStore: "altstore"
    }
  }

  /// 构造直装 Deep Link（如 `apple-magnifier://install?url=<encoded>`）。
  func installURL(for ipaURL: URL) -> URL? {
    var components = URLComponents()
    components.scheme = queryScheme
    components.host = "install"
    components.queryItems = [URLQueryItem(name: "url", value: ipaURL.absoluteString)]
    return components.url
  }

  /// 在真机上通过 `UIApplication.canOpenURL` 探测实际已安装的直装签名工具。
  @MainActor
  static func installedTools() -> [SideloadInstallTool] {
    allCases.filter { tool in
      guard let probeURL = URL(string: "\(tool.queryScheme)://") else { return false }
      return UIApplication.shared.canOpenURL(probeURL)
    }
  }
}

/// GitHub Release 更新检测与 API 令牌管理服务（零第三方依赖）。
@MainActor
@Observable
final class AppUpdateService {
  nonisolated static let defaultRepositoryOwner = "stevensead"
  nonisolated static let defaultRepositoryName = "Sub-Store-iOS"

  nonisolated static var defaultLatestReleaseEndpoint: URL {
    URL(
      string:
        "https://api.github.com/repos/\(defaultRepositoryOwner)/\(defaultRepositoryName)/releases/latest"
    )!
  }

  nonisolated static var releasesPageURL: URL {
    URL(string: "https://github.com/\(defaultRepositoryOwner)/\(defaultRepositoryName)/releases")!
  }

  nonisolated static let rateLimitAPIURL = URL(string: "https://api.github.com/rate_limit")!
  nonisolated static let userAPIURL = URL(string: "https://api.github.com/user")!
  nonisolated static let createTokenPageURL = URL(
    string: "https://github.com/settings/tokens/new?description=Sub-Store%20iOS%20Updates"
  )!
  nonisolated static let githubAPIVersion = "2022-11-28"

  private(set) var lastCheckedAt: Date?
  private(set) var latestRelease: AppUpdateRelease?
  private(set) var lastFailureDetail: AppUpdateFailureDetail?
  private(set) var lastRateLimit: AppUpdateRateLimitInfo?
  private(set) var tokenValidationState: AppUpdateTokenValidationState = .idle
  private(set) var hasCustomGitHubToken = false
  private(set) var customTokenLogin: String?
  private(set) var gistContextRevision = 0
  private(set) var deferredUpdateVersion: String?

  var githubTokenSource: AppUpdateGitHubTokenSource {
    didSet {
      defaults.set(githubTokenSource.rawValue, forKey: Keys.githubTokenSource)
      if oldValue != githubTokenSource {
        tokenValidationState = .idle
      }
    }
  }

  @ObservationIgnored private let endpoint: URL
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let secureStore: any SecureStoring
  @ObservationIgnored private let fetcher: any AppUpdateFetching
  @ObservationIgnored private var gistContextProvider:
    (@MainActor () -> AppUpdateGistTokenSnapshot)?
  @ObservationIgnored private var cachedReleaseETag: String?

  init(
    endpoint: URL = AppUpdateService.defaultLatestReleaseEndpoint,
    defaults: UserDefaults = .standard,
    secureStore: (any SecureStoring)? = nil,
    fetcher: (any AppUpdateFetching)? = nil,
    session: URLSession? = nil,
    gistContextProvider: (@MainActor () -> AppUpdateGistTokenSnapshot)? = nil
  ) {
    self.endpoint = endpoint
    self.defaults = defaults
    self.secureStore = secureStore ?? KeychainStore()
    self.fetcher = fetcher ?? URLSessionUpdateFetcher(session: session)
    self.gistContextProvider = gistContextProvider

    self.githubTokenSource =
      AppUpdateGitHubTokenSource(rawValue: defaults.string(forKey: Keys.githubTokenSource) ?? "")
      ?? .none

    if let timestamp = defaults.object(forKey: Keys.lastCheckedAt) as? Double {
      self.lastCheckedAt = Date(timeIntervalSince1970: timestamp)
    }

    if let data = defaults.data(forKey: Keys.cachedLatestRelease),
      let cached = try? JSONDecoder().decode(AppUpdateRelease.self, from: data)
    {
      self.latestRelease = cached
      if let etag = defaults.string(forKey: Keys.cachedReleaseETag),
        !etag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        self.cachedReleaseETag = etag
      }
    }

    if let cached = defaults.string(forKey: Keys.deferredUpdateVersion)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !cached.isEmpty
    {
      self.deferredUpdateVersion = SemanticVersionComparator.normalizedVersion(from: cached)
    } else {
      self.deferredUpdateVersion = nil
    }

    let storedCustomToken = Self.readStoredCustomToken(from: self.secureStore)
    self.hasCustomGitHubToken = storedCustomToken != nil
    if storedCustomToken != nil {
      let cachedLogin = defaults.string(forKey: Keys.customTokenUsername)?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      self.customTokenLogin = cachedLogin?.isEmpty == false ? cachedLogin : nil
    } else {
      self.customTokenLogin = nil
      defaults.removeObject(forKey: Keys.customTokenUsername)
    }
  }

  /// 记录用户对指定版本点击了「稍后」，本版本静默检查不再自动打扰（手动检查不受影响）。
  func deferUpdate(version: String) {
    let normalized = SemanticVersionComparator.normalizedVersion(from: version)
    guard !normalized.isEmpty else { return }
    deferredUpdateVersion = normalized
    defaults.set(normalized, forKey: Keys.deferredUpdateVersion)
  }

  /// 检查指定版本是否已被用户暂缓（若已暂缓版本 >= 指定版本则视为已暂缓；更新版本发布后自动恢复提示）。
  func isVersionDeferred(_ version: String) -> Bool {
    guard let deferred = deferredUpdateVersion, !deferred.isEmpty else { return false }
    let normalized = SemanticVersionComparator.normalizedVersion(from: version)
    guard !normalized.isEmpty else { return false }
    return SemanticVersionComparator.compare(deferred, normalized) != .orderedAscending
  }

  /// 清除已暂缓的新版本记录。
  func clearDeferredUpdate() {
    deferredUpdateVersion = nil
    defaults.removeObject(forKey: Keys.deferredUpdateVersion)
  }

  /// 绑定当前应用的后端状态与设置存储，供复用当前后端 GitHub Gist 令牌时动态解析上下文。
  func bindGistTokenContext(
    appState: AppState,
    settingsStore: SettingsStore? = nil
  ) {
    let localDefaults = defaults
    let localSecureStore = secureStore
    gistContextProvider = { [weak appState, weak settingsStore] in
      guard let profile = appState?.currentProfile else {
        return AppUpdateGistTokenSnapshot(
          profileID: nil,
          profileName: nil,
          syncPlatform: nil,
          token: nil
        )
      }

      if let settingsStore,
        settingsStore.boundProfileID == profile.id,
        settingsStore.hasLoadedRemoteSettings
      {
        let token = settingsStore.draft.gistToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppUpdateGistTokenSnapshot(
          profileID: profile.id,
          profileName: profile.name,
          syncPlatform: settingsStore.draft.syncPlatform,
          token: token.isEmpty ? nil : token
        )
      }

      let cachedPlatform = SettingsStore.cachedSyncPlatform(
        for: profile.id,
        defaults: localDefaults
      )
      let cachedToken = SettingsStore.cachedGistToken(
        for: profile.id,
        secureStore: localSecureStore
      )
      return AppUpdateGistTokenSnapshot(
        profileID: profile.id,
        profileName: profile.name,
        syncPlatform: cachedPlatform,
        token: cachedToken
      )
    }
    notifyGistTokenContextChanged()
  }

  /// 自定义 Gist 令牌上下文提供者（供测试或特殊环境注入）。
  func setGistContextProvider(
    _ provider: (@MainActor () -> AppUpdateGistTokenSnapshot)?
  ) {
    gistContextProvider = provider
    notifyGistTokenContextChanged()
  }

  /// 通知依赖当前后端 Gist 令牌状态的视图刷新。
  func notifyGistTokenContextChanged() {
    gistContextRevision &+= 1
  }

  /// 当前激活后端的 GitHub Gist 令牌复用可用性。
  func currentGistTokenAvailability() -> AppUpdateGistTokenAvailability {
    _ = gistContextRevision
    guard let snapshot = gistContextProvider?() else {
      return .noActiveBackend
    }
    return Self.resolveGistTokenAvailability(from: snapshot)
  }

  /// 按当前来源模式解析可用于 `api.github.com` 的有效令牌（经 GitLab 防误发守卫）。
  func resolveEffectiveGitHubToken() -> String? {
    let candidate: String? =
      switch githubTokenSource {
      case .none:
        nil
      case .reuseGistToken:
        currentGistTokenAvailability().usableToken
      case .custom:
        Self.readStoredCustomToken(from: secureStore)
      }
    guard let token = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
      !token.isEmpty,
      !Self.isLikelyGitLabToken(token)
    else {
      return nil
    }
    return token
  }

  /// 关于页与配置页共用的令牌当前状态摘要。
  var tokenStatusSummary: String {
    _ = gistContextRevision
    switch githubTokenSource {
    case .none:
      return L10n.tr("未配置（匿名 60 次/小时）")

    case .reuseGistToken:
      switch currentGistTokenAvailability() {
      case .available(_, let profileName):
        if let profileName, !profileName.isEmpty {
          return L10n.tr("已复用 GitHub Gist 令牌 · %@", profileName)
        }
        return L10n.tr("已复用 GitHub Gist 令牌")
      case .unsupportedPlatform:
        return L10n.tr("当前后端使用 GitLab 同步，无法复用为 GitHub 令牌")
      case .missingToken:
        return L10n.tr("当前后端尚未配置 Gist 令牌")
      case .noActiveBackend:
        return L10n.tr("尚未连接后端，无法复用 Gist 令牌")
      }

    case .custom:
      if hasCustomGitHubToken {
        if let login = customTokenLogin, !login.isEmpty {
          return L10n.tr("已配置独立令牌 · @%@", login)
        }
        return L10n.tr("已配置独立令牌（5,000 次/小时）")
      }
      return L10n.tr("未保存独立令牌（将按匿名方式检查）")
    }
  }

  /// 请求最新 Release 并在远端版本高于 `currentVersion` 时返回 `.updateAvailable`。
  /// 支持 ETag `304 Not Modified` 零配额命中、令牌鉴权与限流/401 精准解析。
  func checkLatestRelease(
    currentVersion: String,
    manual: Bool = true
  ) async -> AppUpdateCheckOutcome {
    let previousFailure = lastFailureDetail
    let resolvedToken = resolveEffectiveGitHubToken()
    let usedToken = resolvedToken != nil

    do {
      let allowETag = latestRelease != nil && cachedReleaseETag != nil
      let (data, response) = try await fetchLatestReleaseResponse(
        currentVersion: currentVersion,
        token: resolvedToken,
        etag: allowETag ? cachedReleaseETag : nil
      )
      return try await handleLatestReleaseResponse(
        data: data,
        response: response,
        currentVersion: currentVersion,
        token: resolvedToken,
        usedToken: usedToken,
        manual: manual,
        previousFailure: previousFailure,
        canRetryWithoutETag: allowETag
      )
    } catch is CancellationError {
      lastFailureDetail = previousFailure
      return .failed(.network(L10n.tr("已取消检查更新")))
    } catch {
      let detail = AppUpdateFailureDetail.network(error.localizedDescription)
      if manual {
        lastFailureDetail = detail
      } else {
        lastFailureDetail = previousFailure
      }
      return .failed(detail)
    }
  }

  /// 保存并验证独立 GitHub 个人访问令牌（仅验证通过后密文写入系统钥匙串）。
  @discardableResult
  func saveAndVerifyCustomToken(
    _ rawToken: String,
    currentVersion: String = AppState.currentAppVersion
  ) async -> AppUpdateTokenValidationState {
    let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      let failed = AppUpdateTokenValidationState.failed(L10n.tr("请输入 GitHub 个人访问令牌"))
      tokenValidationState = failed
      return failed
    }
    guard !Self.isLikelyGitLabToken(trimmed) else {
      let failed = AppUpdateTokenValidationState.failed(
        L10n.tr("检测到 GitLab 令牌格式，请输入有效的 GitHub 个人访问令牌")
      )
      tokenValidationState = failed
      return failed
    }

    tokenValidationState = .checking
    let result = await verifyAndFetchRateLimit(token: trimmed, currentVersion: currentVersion)

    switch result {
    case .verified(let verified):
      do {
        try secureStore.set(Data(trimmed.utf8), for: Keys.customGitHubTokenKeychainKey)
      } catch {
        let failed = AppUpdateTokenValidationState.failed(
          L10n.tr("保存独立令牌至系统钥匙串失败：%@", error.localizedDescription)
        )
        tokenValidationState = failed
        return failed
      }

      hasCustomGitHubToken = true
      customTokenLogin = verified.login
      if let login = verified.login, !login.isEmpty {
        defaults.set(login, forKey: Keys.customTokenUsername)
      } else {
        defaults.removeObject(forKey: Keys.customTokenUsername)
      }
      githubTokenSource = .custom
      lastRateLimit = verified.rateLimit
      tokenValidationState = .verified(verified)
      return tokenValidationState

    case .failed, .idle, .checking:
      tokenValidationState = result
      return result
    }
  }

  /// 移除已保存的独立 GitHub 个人访问令牌。
  @discardableResult
  func removeCustomGitHubToken() -> Bool {
    do {
      try secureStore.removeValue(for: Keys.customGitHubTokenKeychainKey)
    } catch {
      tokenValidationState = .failed(
        L10n.tr("移除独立令牌失败：%@", error.localizedDescription)
      )
      return false
    }
    hasCustomGitHubToken = false
    customTokenLogin = nil
    defaults.removeObject(forKey: Keys.customTokenUsername)
    if githubTokenSource == .custom {
      githubTokenSource = .none
    }
    lastRateLimit = nil
    tokenValidationState = .idle
    return true
  }

  /// 按当前生效的令牌来源查询 GitHub API 实时配额（调用 `/rate_limit`，不消耗核心配额）。
  @discardableResult
  func fetchCurrentRateLimit(
    currentVersion: String = AppState.currentAppVersion
  ) async -> AppUpdateTokenValidationState {
    let token: String?
    switch githubTokenSource {
    case .none:
      token = nil

    case .reuseGistToken:
      switch currentGistTokenAvailability() {
      case .available(let gistToken, _):
        token = gistToken
      case .unsupportedPlatform:
        let failed = AppUpdateTokenValidationState.failed(
          L10n.tr("当前后端使用 GitLab 同步，无法复用为 GitHub 令牌")
        )
        tokenValidationState = failed
        return failed
      case .missingToken:
        let failed = AppUpdateTokenValidationState.failed(
          L10n.tr("当前后端尚未配置 Gist 令牌，请前往 GitHub／Gist 配置填写或改用独立令牌")
        )
        tokenValidationState = failed
        return failed
      case .noActiveBackend:
        let failed = AppUpdateTokenValidationState.failed(
          L10n.tr("当前尚未连接后端，无法复用 Gist 令牌")
        )
        tokenValidationState = failed
        return failed
      }

    case .custom:
      guard let stored = Self.readStoredCustomToken(from: secureStore) else {
        let failed = AppUpdateTokenValidationState.failed(
          L10n.tr("尚未保存独立 GitHub 令牌，请先输入并点击保存验证")
        )
        tokenValidationState = failed
        return failed
      }
      token = stored
    }

    tokenValidationState = .checking
    let result = await verifyAndFetchRateLimit(token: token, currentVersion: currentVersion)
    if case .verified(let verified) = result {
      lastRateLimit = verified.rateLimit
      if githubTokenSource == .custom, let login = verified.login, !login.isEmpty {
        customTokenLogin = login
        defaults.set(login, forKey: Keys.customTokenUsername)
      }
    }
    tokenValidationState = result
    return result
  }

  private func fetchLatestReleaseResponse(
    currentVersion: String,
    token: String?,
    etag: String?
  ) async throws -> (Data, HTTPURLResponse) {
    let request = Self.makeGitHubAPIRequest(
      url: endpoint,
      token: token,
      etag: etag,
      userAgent: "SubStoreNative/\(currentVersion)"
    )
    return try await fetcher.fetchData(from: request)
  }

  private func handleLatestReleaseResponse(
    data: Data,
    response: HTTPURLResponse,
    currentVersion: String,
    token: String?,
    usedToken: Bool,
    manual: Bool,
    previousFailure: AppUpdateFailureDetail?,
    canRetryWithoutETag: Bool
  ) async throws -> AppUpdateCheckOutcome {
    let now = Date()
    let parsedRateLimit = Self.parseRateLimitHeaders(
      from: response,
      usedToken: usedToken,
      authenticatedLogin: usedToken && githubTokenSource == .custom ? customTokenLogin : nil,
      now: now
    )
    if let parsedRateLimit {
      lastRateLimit = parsedRateLimit
    }

    switch response.statusCode {
    case 200:
      recordLastCheckedAt(now)
      lastFailureDetail = nil
      guard let release = try Self.parseRelease(from: data) else {
        latestRelease = nil
        defaults.removeObject(forKey: Keys.cachedLatestRelease)
        updateCachedETag(nil)
        return .upToDate(nil)
      }
      latestRelease = release
      if let encoded = try? JSONEncoder().encode(release) {
        defaults.set(encoded, forKey: Keys.cachedLatestRelease)
      }
      updateCachedETag(response.value(forHTTPHeaderField: "ETag"))
      if SemanticVersionComparator.isNewer(release.version, than: currentVersion) {
        return .updateAvailable(release)
      }
      return .upToDate(release)

    case 304:
      if let cached = latestRelease {
        recordLastCheckedAt(now)
        lastFailureDetail = nil
        if SemanticVersionComparator.isNewer(cached.version, than: currentVersion) {
          return .updateAvailable(cached)
        }
        return .upToDate(cached)
      }
      // 异常状态：无本地缓存却收到 304，清除 ETag 后降级不带 If-None-Match 重试一次
      updateCachedETag(nil)
      if canRetryWithoutETag {
        let (retryData, retryResponse) = try await fetchLatestReleaseResponse(
          currentVersion: currentVersion,
          token: token,
          etag: nil
        )
        return try await handleLatestReleaseResponse(
          data: retryData,
          response: retryResponse,
          currentVersion: currentVersion,
          token: token,
          usedToken: usedToken,
          manual: manual,
          previousFailure: previousFailure,
          canRetryWithoutETag: false
        )
      }
      let detail = AppUpdateFailureDetail.httpStatus(304)
      lastFailureDetail = manual ? detail : previousFailure
      return .failed(detail)

    case 404:
      recordLastCheckedAt(now)
      updateCachedETag(nil)
      lastFailureDetail = nil
      return .upToDate(nil)

    case 401:
      let detail = AppUpdateFailureDetail.invalidToken
      lastFailureDetail = manual ? detail : previousFailure
      return .failed(detail)

    case 403, 429:
      let detail: AppUpdateFailureDetail
      if Self.isRateLimitResponse(statusCode: response.statusCode, response: response, data: data) {
        detail = .rateLimited(resetAt: parsedRateLimit?.resetAt, usedToken: usedToken)
      } else {
        detail = .httpStatus(response.statusCode)
      }
      lastFailureDetail = manual ? detail : previousFailure
      return .failed(detail)

    default:
      let detail = AppUpdateFailureDetail.httpStatus(response.statusCode)
      lastFailureDetail = manual ? detail : previousFailure
      return .failed(detail)
    }
  }

  private func verifyAndFetchRateLimit(
    token: String?,
    currentVersion: String
  ) async -> AppUpdateTokenValidationState {
    let sanitizedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let sanitizedToken, Self.isLikelyGitLabToken(sanitizedToken) {
      return .failed(L10n.tr("检测到 GitLab 令牌格式，请输入有效的 GitHub 个人访问令牌"))
    }
    let usedToken = sanitizedToken?.isEmpty == false

    let rateRequest = Self.makeGitHubAPIRequest(
      url: Self.rateLimitAPIURL,
      token: sanitizedToken,
      etag: nil,
      userAgent: "SubStoreNative/\(currentVersion)"
    )

    do {
      let (data, response) = try await fetcher.fetchData(from: rateRequest)
      let now = Date()

      switch response.statusCode {
      case 200:
        let coreBucket = try? JSONDecoder().decode(GitHubRateLimitResponsePayload.self, from: data)
          .resources.core
        let headerRateLimit = Self.parseRateLimitHeaders(
          from: response,
          usedToken: usedToken,
          authenticatedLogin: nil,
          now: now
        )
        let limit = coreBucket?.limit ?? headerRateLimit?.limit ?? (usedToken ? 5_000 : 60)
        let remaining = coreBucket?.remaining ?? headerRateLimit?.remaining ?? 0
        let resetAt =
          coreBucket.map { Date(timeIntervalSince1970: $0.reset) } ?? headerRateLimit?.resetAt

        var login: String?
        if usedToken, let sanitizedToken {
          login = await fetchAuthenticatedUserLogin(
            token: sanitizedToken,
            currentVersion: currentVersion
          )
        }

        let rateLimitInfo = AppUpdateRateLimitInfo(
          limit: limit,
          remaining: remaining,
          resetAt: resetAt,
          usedToken: usedToken,
          authenticatedLogin: login,
          updatedAt: now
        )
        return .verified(
          AppUpdateTokenValidationResult(
            rateLimit: rateLimitInfo,
            login: login,
            usedToken: usedToken
          )
        )

      case 401:
        return .failed(L10n.tr("GitHub 令牌无效或已过期，请检查后重试"))

      case 403, 429:
        let headerRate = Self.parseRateLimitHeaders(
          from: response,
          usedToken: usedToken,
          now: now
        )
        if Self.isRateLimitResponse(statusCode: response.statusCode, response: response, data: data)
        {
          let detail = AppUpdateFailureDetail.rateLimited(
            resetAt: headerRate?.resetAt,
            usedToken: usedToken
          )
          return .failed(detail.shortSummary())
        }
        return .failed(L10n.tr("验证失败（HTTP %lld）", Int64(response.statusCode)))

      default:
        return .failed(L10n.tr("验证失败（HTTP %lld）", Int64(response.statusCode)))
      }
    } catch is CancellationError {
      return .idle
    } catch {
      return .failed(L10n.tr("无法连接 GitHub：%@", error.localizedDescription))
    }
  }

  /// 尝试读取令牌所属 GitHub 登录名；若 Fine-grained PAT 无 user 权限（如 403/404）优雅降级为 nil，不视为失败。
  private func fetchAuthenticatedUserLogin(
    token: String,
    currentVersion: String
  ) async -> String? {
    guard !Self.isLikelyGitLabToken(token) else { return nil }
    let userRequest = Self.makeGitHubAPIRequest(
      url: Self.userAPIURL,
      token: token,
      etag: nil,
      userAgent: "SubStoreNative/\(currentVersion)"
    )
    do {
      let (data, response) = try await fetcher.fetchData(from: userRequest)
      guard response.statusCode == 200 else { return nil }
      let payload = try JSONDecoder().decode(GitHubUserResponsePayload.self, from: data)
      let trimmed = payload.login.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    } catch {
      return nil
    }
  }

  private func recordLastCheckedAt(_ date: Date) {
    lastCheckedAt = date
    defaults.set(date.timeIntervalSince1970, forKey: Keys.lastCheckedAt)
  }

  private func updateCachedETag(_ etag: String?) {
    let trimmed = etag?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmed, !trimmed.isEmpty {
      cachedReleaseETag = trimmed
      defaults.set(trimmed, forKey: Keys.cachedReleaseETag)
    } else {
      cachedReleaseETag = nil
      defaults.removeObject(forKey: Keys.cachedReleaseETag)
    }
  }

  // MARK: - 纯函数解析与安全守卫（全覆盖单元测试）

  /// 检测令牌是否明显属于 GitLab（严禁发送至 `api.github.com`）。
  nonisolated static func isLikelyGitLabToken(_ token: String) -> Bool {
    let lower = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return false }
    let gitLabPrefixes = ["glpat-", "gldt-", "glrt-", "glcbt-", "glsoat-", "glim-"]
    return gitLabPrefixes.contains { lower.hasPrefix($0) }
  }

  /// 解析当前后端 Gist 令牌是否可安全复用于 GitHub API。
  nonisolated static func resolveGistTokenAvailability(
    from snapshot: AppUpdateGistTokenSnapshot
  ) -> AppUpdateGistTokenAvailability {
    guard snapshot.profileID != nil else {
      return .noActiveBackend
    }

    let normalizedPlatform =
      snapshot.syncPlatform?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""

    if normalizedPlatform == "gitlab" {
      return .unsupportedPlatform(platform: "gitlab", profileName: snapshot.profileName)
    }

    if !normalizedPlatform.isEmpty && normalizedPlatform != "github" {
      return .unsupportedPlatform(
        platform: normalizedPlatform,
        profileName: snapshot.profileName
      )
    }

    guard let rawToken = snapshot.token?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawToken.isEmpty
    else {
      return .missingToken(profileName: snapshot.profileName)
    }

    if isLikelyGitLabToken(rawToken) {
      return .unsupportedPlatform(platform: "gitlab", profileName: snapshot.profileName)
    }

    return .available(token: rawToken, profileName: snapshot.profileName)
  }

  /// 构造标准 GitHub REST API 请求（按需附加 Bearer 鉴权与 `If-None-Match` ETag）。
  nonisolated static func makeGitHubAPIRequest(
    url: URL,
    token: String?,
    etag: String?,
    userAgent: String
  ) -> URLRequest {
    var request = URLRequest(url: url)
    request.timeoutInterval = 12
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue(githubAPIVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    if let token = token?.trimmingCharacters(in: .whitespacesAndNewlines),
      !token.isEmpty,
      !isLikelyGitLabToken(token)
    {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    if let etag = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !etag.isEmpty {
      request.setValue(etag, forHTTPHeaderField: "If-None-Match")
    }
    return request
  }

  /// 从 HTTP 响应头解析 GitHub Rate Limit 信息。
  nonisolated static func parseRateLimitHeaders(
    from response: HTTPURLResponse,
    usedToken: Bool,
    authenticatedLogin: String? = nil,
    now: Date = .now
  ) -> AppUpdateRateLimitInfo? {
    let limit = response.value(forHTTPHeaderField: "X-RateLimit-Limit").flatMap(Int.init)
    let remaining = response.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
    let resetTimestamp = response.value(forHTTPHeaderField: "X-RateLimit-Reset")
      .flatMap(TimeInterval.init)

    guard limit != nil || remaining != nil || resetTimestamp != nil else {
      return nil
    }

    return AppUpdateRateLimitInfo(
      limit: limit ?? (usedToken ? 5_000 : 60),
      remaining: remaining ?? 0,
      resetAt: resetTimestamp.map { Date(timeIntervalSince1970: $0) },
      usedToken: usedToken,
      authenticatedLogin: authenticatedLogin,
      updatedAt: now
    )
  }

  /// 精准区分真正的 GitHub API 限流（429、或 403 且 Remaining == 0 / Retry-After / 响应体含 rate limit）与普通 403。
  nonisolated static func isRateLimitResponse(
    statusCode: Int,
    response: HTTPURLResponse,
    data: Data
  ) -> Bool {
    if statusCode == 429 {
      return true
    }
    guard statusCode == 403 else {
      return false
    }
    if let remaining = response.value(forHTTPHeaderField: "X-RateLimit-Remaining")
      .flatMap(Int.init),
      remaining == 0
    {
      return true
    }
    if let retryAfter = response.value(forHTTPHeaderField: "Retry-After"),
      !retryAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return true
    }
    if let body = String(data: data, encoding: .utf8)?.lowercased(),
      body.contains("rate limit")
    {
      return true
    }
    return false
  }

  /// 按当前应用语言环境将配额重置时间格式化为 `HH:mm`。
  nonisolated static func formattedResetTime(
    _ date: Date,
    locale: Locale = AppLocalization.currentLocale,
    timeZone: TimeZone = .current
  ) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }

  private nonisolated static func readStoredCustomToken(
    from secureStore: any SecureStoring
  ) -> String? {
    guard let data = try? secureStore.data(for: Keys.customGitHubTokenKeychainKey),
      let token = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !token.isEmpty
    else {
      return nil
    }
    return token
  }

  /// 解析 GitHub `/releases/latest` JSON 响应，忽略草稿与预发布版本，自动挑选 `.ipa` 资产。
  nonisolated static func parseRelease(from data: Data) throws -> AppUpdateRelease? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let payload = try decoder.decode(GitHubReleasePayload.self, from: data)
    if payload.draft == true || payload.prerelease == true {
      return nil
    }
    guard let releaseURL = URL(string: payload.htmlURL) else {
      return nil
    }

    let ipaAsset = payload.assets.first { asset in
      asset.name.lowercased().hasSuffix(".ipa")
    }
    let ipaURL = ipaAsset.flatMap { URL(string: $0.browserDownloadURL) }
    let normalizedVersion = SemanticVersionComparator.normalizedVersion(from: payload.tagName)
    let resolvedTitle =
      payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      ? payload.name!.trimmingCharacters(in: .whitespacesAndNewlines)
      : "Sub-Store v\(normalizedVersion)"

    return AppUpdateRelease(
      tagName: payload.tagName,
      version: normalizedVersion,
      title: resolvedTitle,
      notes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
      releaseURL: releaseURL,
      ipaDownloadURL: ipaURL,
      ipaFileName: ipaAsset?.name,
      ipaByteSize: ipaAsset?.size,
      publishedAt: payload.publishedAt
    )
  }

  private struct GitHubReleasePayload: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool?
    let prerelease: Bool?
    let publishedAt: Date?
    let assets: [Asset]

    struct Asset: Decodable {
      let name: String
      let size: Int64?
      let browserDownloadURL: String

      enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
      }
    }

    enum CodingKeys: String, CodingKey {
      case tagName = "tag_name"
      case name
      case body
      case htmlURL = "html_url"
      case draft
      case prerelease
      case publishedAt = "published_at"
      case assets
    }
  }

  private nonisolated enum Keys {
    static let githubTokenSource = "app.update.github-token-source"
    static let cachedReleaseETag = "app.update.cached-release-etag"
    static let cachedLatestRelease = "app.update.cached-latest-release"
    static let customTokenUsername = "app.update.custom-token-username"
    static let lastCheckedAt = "app.update.last-checked-at"
    static let deferredUpdateVersion = "app.update.deferred-version"
    static let customGitHubTokenKeychainKey = "app.update.custom-github-token"
  }
}

nonisolated enum AppUpdateError: LocalizedError, Sendable {
  case invalidResponse
  case httpStatus(Int)
  case missingIPAAsset
  case downloadCancelled

  var errorDescription: String? {
    switch self {
    case .invalidResponse:
      L10n.tr("无法解析更新服务器响应")
    case .httpStatus(let code):
      code == 403 ? L10n.tr("GitHub 接口请求频率受限，请稍后再试") : L10n.tr("检查更新失败（HTTP %lld）", Int64(code))
    case .missingIPAAsset:
      L10n.tr("该版本未附带可下载的 IPA 安装包")
    case .downloadCancelled:
      L10n.tr("已取消下载")
    }
  }
}

// MARK: - 应用内 IPA 下载器（带实时进度与本地缓存复用）

/// 应用内下载 `.ipa` 到临时更新目录，保留 `.ipa` 扩展名以便系统分享面板直接列出 LCSign / 轻松签 / Feather / 巨魔等工具。
@MainActor
@Observable
final class AppUpdateDownloader: NSObject {
  enum State: Equatable {
    case idle
    case downloading(progress: Double, writtenBytes: Int64, expectedBytes: Int64)
    case completed(URL)
    case failed(String)
  }

  private(set) var state: State = .idle

  @ObservationIgnored private var downloadTask: URLSessionDownloadTask?
  @ObservationIgnored private var session: URLSession?
  @ObservationIgnored private var targetFileURL: URL?

  /// 检查本地是否已缓存同版本的 IPA 文件。
  func cachedIPAURL(for release: AppUpdateRelease) -> URL? {
    let fileURL = destinationURL(for: release)
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
      let size = attrs[.size] as? Int64,
      size > 100_000
    {
      return fileURL
    }
    return nil
  }

  func startDownload(for release: AppUpdateRelease) {
    guard let remoteURL = release.ipaDownloadURL else {
      state = .failed(AppUpdateError.missingIPAAsset.localizedDescription)
      return
    }
    if let cached = cachedIPAURL(for: release) {
      state = .completed(cached)
      return
    }

    cancel()
    let destination = destinationURL(for: release)
    targetFileURL = destination
    state = .downloading(progress: 0, writtenBytes: 0, expectedBytes: release.ipaByteSize ?? 0)

    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 300
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    self.session = session

    var request = URLRequest(url: remoteURL)
    request.setValue("SubStoreNative", forHTTPHeaderField: "User-Agent")
    let task = session.downloadTask(with: request)
    downloadTask = task
    task.resume()
  }

  func cancel() {
    downloadTask?.cancel()
    downloadTask = nil
    session?.invalidateAndCancel()
    session = nil
    if case .downloading = state {
      state = .idle
    }
  }

  private func destinationURL(for release: AppUpdateRelease) -> URL {
    let updatesDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SubStoreUpdates", isDirectory: true)
    try? FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
    let rawName = release.ipaFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let safeName = (rawName?.isEmpty == false ? rawName! : "SubStoreNative-v\(release.version).ipa")
      .replacingOccurrences(of: "/", with: "-")
    return updatesDir.appendingPathComponent(safeName)
  }

  private func finishSession() {
    downloadTask = nil
    session?.finishTasksAndInvalidate()
    session = nil
  }
}

extension AppUpdateDownloader: URLSessionDownloadDelegate {
  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    let ratio: Double =
      totalBytesExpectedToWrite > 0
      ? min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
      : 0
    Task { @MainActor [weak self] in
      guard let self, self.downloadTask === downloadTask else { return }
      self.state = .downloading(
        progress: ratio,
        writtenBytes: totalBytesWritten,
        expectedBytes: totalBytesExpectedToWrite
      )
    }
  }

  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    let tempCopy = FileManager.default.temporaryDirectory
      .appendingPathComponent("substore-dl-\(UUID().uuidString).ipa")
    do {
      if FileManager.default.fileExists(atPath: tempCopy.path) {
        try FileManager.default.removeItem(at: tempCopy)
      }
      try FileManager.default.moveItem(at: location, to: tempCopy)

      Task { @MainActor [weak self] in
        guard let self, let destination = self.targetFileURL else {
          try? FileManager.default.removeItem(at: tempCopy)
          return
        }
        do {
          if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
          }
          try FileManager.default.moveItem(at: tempCopy, to: destination)
          self.state = .completed(destination)
        } catch {
          try? FileManager.default.removeItem(at: tempCopy)
          self.state = .failed(L10n.tr("保存安装包失败：%@", error.localizedDescription))
        }
        self.finishSession()
      }
    } catch {
      Task { @MainActor [weak self] in
        self?.state = .failed(L10n.tr("暂存安装包失败：%@", error.localizedDescription))
        self?.finishSession()
      }
    }
  }

  nonisolated func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    guard let error else { return }
    let nsError = error as NSError
    Task { @MainActor [weak self] in
      guard let self, self.downloadTask === task else { return }
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        self.state = .idle
      } else {
        self.state = .failed(L10n.tr("下载失败：%@", error.localizedDescription))
      }
      self.finishSession()
    }
  }
}
