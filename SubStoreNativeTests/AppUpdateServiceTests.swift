import Foundation
import Testing

@testable import SubStoreNative

@MainActor
struct AppUpdateServiceTests {
  // MARK: - 1. 语义化版本比对、Release IPA 解析与安装工具 Deep Link

  @Test func semanticVersionComparatorHandlesMajorMinorPatchAndPrerelease() {
    #expect(SemanticVersionComparator.isNewer("v1.0.2", than: "1.0.1"))
    #expect(SemanticVersionComparator.isNewer("1.0.10", than: "1.0.2"))
    #expect(SemanticVersionComparator.isNewer("1.1.0", than: "1.0.99"))
    #expect(SemanticVersionComparator.isNewer("1.0.2", than: "1.0.2-beta.1"))
    #expect(!SemanticVersionComparator.isNewer("v1.0.1", than: "1.0.1"))
    #expect(!SemanticVersionComparator.isNewer("1.0.0", than: "1.0.1"))
    #expect(!SemanticVersionComparator.isNewer("1.0.1-beta.1", than: "1.0.1"))
  }

  @Test func parseGitHubReleaseSelectsIPAAssetAndSkipsDraft() throws {
    let validJSON = """
      {
        "tag_name": "v1.0.2",
        "name": "Sub-Store Native iOS v1.0.2",
        "body": "- 新增自动更新\\n- 修复卡片样式",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.2",
        "draft": false,
        "prerelease": false,
        "published_at": "2026-12-03T01:00:00Z",
        "assets": [
          {
            "name": "checksums.txt",
            "size": 128,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/checksums.txt"
          },
          {
            "name": "SubStoreNative-v1.0.2-unsigned.ipa",
            "size": 3565158,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
          }
        ]
      }
      """

    let release = try #require(try AppUpdateService.parseRelease(from: Data(validJSON.utf8)))
    #expect(release.version == "1.0.2")
    #expect(release.ipaFileName == "SubStoreNative-v1.0.2-unsigned.ipa")
    #expect(release.ipaByteSize == 3_565_158)
    #expect(
      release.ipaDownloadURL?.absoluteString
        == "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
    )

    let draftJSON = """
      {
        "tag_name": "v1.0.3",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.3",
        "draft": true,
        "prerelease": false,
        "assets": []
      }
      """
    #expect(try AppUpdateService.parseRelease(from: Data(draftJSON.utf8)) == nil)
  }

  @Test func sideloadInstallToolsBuildExpectedInstallDeepLinks() throws {
    let ipaURL = try #require(
      URL(
        string:
          "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.2/SubStoreNative-v1.0.2-unsigned.ipa"
      )
    )

    let trollURL = try #require(SideloadInstallTool.trollStore.installURL(for: ipaURL))
    #expect(trollURL.scheme == "apple-magnifier")
    #expect(trollURL.host == "install")
    #expect(trollURL.absoluteString.contains("url=https://github.com"))

    let sideStoreURL = try #require(SideloadInstallTool.sideStore.installURL(for: ipaURL))
    #expect(sideStoreURL.scheme == "sidestore")

    let altStoreURL = try #require(SideloadInstallTool.altStore.installURL(for: ipaURL))
    #expect(altStoreURL.scheme == "altstore")
  }

  // MARK: - 2. ETag 条件请求与 304 Not Modified 零配额命中

  @Test func etagCachingAnd304ZeroQuotaHitAcrossInstancesAndFallbackWithoutCache() async throws {
    let suite = "AppUpdateServiceTests.ETag.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let releaseJSON = Data(
      """
      {
        "tag_name": "v1.3.0",
        "name": "Sub-Store iOS v1.3.0",
        "body": "- ETag 零配额优化",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.3.0",
        "draft": false,
        "prerelease": false,
        "published_at": "2026-12-24T01:00:00Z",
        "assets": [
          {
            "name": "SubStoreNative-v1.3.0-unsigned.ipa",
            "size": 6000000,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.3.0/SubStoreNative-v1.3.0-unsigned.ipa"
          }
        ]
      }
      """.utf8
    )

    let queue = RecordingUpdateFetcher(responses: [
      .status(
        200,
        releaseJSON,
        headers: [
          "ETag": #"W/"etag-ios-v130""#,
          "X-RateLimit-Limit": "60",
          "X-RateLimit-Remaining": "59",
        ]
      ),
      .status(
        304,
        Data(),
        headers: [
          "X-RateLimit-Limit": "60",
          "X-RateLimit-Remaining": "59",
        ]
      ),
      .status(
        304,
        Data(),
        headers: [
          "X-RateLimit-Limit": "60",
          "X-RateLimit-Remaining": "59",
        ]
      ),
    ])

    let service1 = AppUpdateService(
      defaults: defaults,
      secureStore: InMemoryUpdateSecureStore(),
      fetcher: queue
    )

    // 首次请求不带 If-None-Match，收到 200 并缓存 Release 与 ETag
    let firstOutcome = await service1.checkLatestRelease(currentVersion: "1.0.12", manual: true)
    if case .updateAvailable(let info) = firstOutcome {
      #expect(info.version == "1.3.0")
    } else {
      Issue.record("预期首次返回 updateAvailable，实际 \(firstOutcome)")
    }
    let firstCheckedAt = try #require(service1.lastCheckedAt)

    // 重建服务实例验证 ETag 与缓存持久化，第二次请求携带 If-None-Match 命中 304 判定已是最新
    let service2 = AppUpdateService(
      defaults: defaults,
      secureStore: InMemoryUpdateSecureStore(),
      fetcher: queue
    )
    let secondOutcome = await service2.checkLatestRelease(currentVersion: "1.3.0", manual: true)
    if case .upToDate(let info) = secondOutcome {
      #expect(info?.version == "1.3.0")
    } else {
      Issue.record("预期 304 复用缓存判定 upToDate，实际 \(secondOutcome)")
    }
    #expect(try #require(service2.lastCheckedAt) >= firstCheckedAt)

    // 同样命中 304 但当前版本低于缓存版本时，直接返回 updateAvailable
    let thirdOutcome = await service2.checkLatestRelease(currentVersion: "1.2.0", manual: true)
    if case .updateAvailable(let info) = thirdOutcome {
      #expect(info.version == "1.3.0")
    } else {
      Issue.record("预期 304 复用缓存判定 updateAvailable，实际 \(thirdOutcome)")
    }

    let requests = await queue.capturedRequests()
    #expect(requests.count == 3)
    #expect(requests[0].value(forHTTPHeaderField: "If-None-Match") == nil)
    #expect(requests[0].value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    #expect(requests[0].value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
    #expect(requests[1].value(forHTTPHeaderField: "If-None-Match") == #"W/"etag-ios-v130""#)
    #expect(requests[2].value(forHTTPHeaderField: "If-None-Match") == #"W/"etag-ios-v130""#)

    // 仅有孤立 ETag 但无本地 Release 缓存时，不发 If-None-Match，直接正常请求 200
    let emptySuite = "AppUpdateServiceTests.ETagEmpty.\(UUID().uuidString)"
    let emptyDefaults = try #require(UserDefaults(suiteName: emptySuite))
    defer { emptyDefaults.removePersistentDomain(forName: emptySuite) }
    emptyDefaults.set(#"W/"stale-etag""#, forKey: "app.update.cached-release-etag")

    let fallbackFetcher = RecordingUpdateFetcher(responses: [
      .status(200, releaseJSON, headers: ["ETag": #"W/"fresh-etag""#])
    ])
    let serviceNoCache = AppUpdateService(
      defaults: emptyDefaults,
      secureStore: InMemoryUpdateSecureStore(),
      fetcher: fallbackFetcher
    )
    let fallbackOutcome = await serviceNoCache.checkLatestRelease(
      currentVersion: "1.0.12",
      manual: true
    )
    if case .updateAvailable(let info) = fallbackOutcome {
      #expect(info.version == "1.3.0")
      let sent = await fallbackFetcher.capturedRequests()
      #expect(sent.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
    } else {
      Issue.record("无缓存场景应拉取 200 并返回 updateAvailable，实际 \(fallbackOutcome)")
    }
  }

  // MARK: - 3. 403/429 限流响应头解析、普通 403 与 401 无效令牌区分

  @Test func rateLimit403And429Plain403And401InvalidTokenAreDistinguishedAccurately() async throws {
    let suite = "AppUpdateServiceTests.Errors.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let resetDate = Date(timeIntervalSince1970: 1_770_004_200)
    let fetcher = RecordingUpdateFetcher(responses: [
      // 1. 403 + X-RateLimit-Remaining: 0 匿名限流
      .status(
        403,
        Data(#"{"message":"API rate limit exceeded"}"#.utf8),
        headers: [
          "X-RateLimit-Limit": "60",
          "X-RateLimit-Remaining": "0",
          "X-RateLimit-Reset": "\(Int(resetDate.timeIntervalSince1970))",
        ]
      ),
      // 2. 429 限流
      .status(
        429,
        Data(),
        headers: [
          "X-RateLimit-Limit": "60",
          "X-RateLimit-Remaining": "0",
          "X-RateLimit-Reset": "\(Int(resetDate.timeIntervalSince1970))",
        ]
      ),
      // 3. 普通 403（剩余配额充足且无 rate limit 提示，不误判为限流）
      .status(
        403,
        Data(#"{"message":"Resource not accessible"}"#.utf8),
        headers: [
          "X-RateLimit-Limit": "5000",
          "X-RateLimit-Remaining": "4980",
        ]
      ),
      // 4. 401 令牌无效
      .status(401, Data(#"{"message":"Bad credentials"}"#.utf8)),
    ])

    let secureStore = InMemoryUpdateSecureStore()
    try secureStore.set(Data("ghp_valid_format_token".utf8), for: "app.update.custom-github-token")

    let service = AppUpdateService(
      defaults: defaults,
      secureStore: secureStore,
      fetcher: fetcher
    )

    // 1. 403 限流
    let outcome403Rate = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)
    #expect(outcome403Rate == .failed(.rateLimited(resetAt: resetDate, usedToken: false)))
    #expect(service.lastFailureDetail == .rateLimited(resetAt: resetDate, usedToken: false))
    #expect(service.lastRateLimit?.limit == 60)
    #expect(service.lastRateLimit?.remaining == 0)

    let utc = try #require(TimeZone(secondsFromGMT: 0))
    let expectedTime = AppUpdateService.formattedResetTime(
      resetDate,
      locale: Locale(identifier: "zh-Hans"),
      timeZone: utc
    )
    #expect(expectedTime == "03:50")

    AppLocalization.withLanguage("zh-Hans") {
      let detail = AppUpdateFailureDetail.rateLimited(resetAt: resetDate, usedToken: false)
      #expect(
        detail.shortSummary(locale: Locale(identifier: "zh-Hans"), timeZone: utc).contains("03:50"))
      #expect(
        detail.detailedMessage(
          tokenSource: .none, locale: Locale(identifier: "zh-Hans"), timeZone: utc
        ).contains("5,000"))
    }
    AppLocalization.withLanguage("en") {
      let detail = AppUpdateFailureDetail.rateLimited(resetAt: resetDate, usedToken: false)
      #expect(
        detail.shortSummary(locale: Locale(identifier: "en"), timeZone: utc).contains("03:50"))
      #expect(
        detail.detailedMessage(tokenSource: .none, locale: Locale(identifier: "en"), timeZone: utc)
          .contains("5,000"))
    }

    // 2. 429 限流
    let outcome429 = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)
    #expect(outcome429 == .failed(.rateLimited(resetAt: resetDate, usedToken: false)))
    #expect(service.lastFailureDetail?.isActionableAuthOrRateLimit == true)

    // 3. 切换独立令牌后测试普通 403 不误判为限流
    service.githubTokenSource = .custom
    let outcomePlain403 = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)
    #expect(outcomePlain403 == .failed(.httpStatus(403)))
    #expect(service.lastFailureDetail?.isRateLimited == false)

    // 4. 401 令牌无效
    let outcome401 = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)
    #expect(outcome401 == .failed(.invalidToken))
    #expect(service.lastFailureDetail?.isInvalidToken == true)
    #expect(
      service.lastFailureDetail?.detailedMessage(tokenSource: .custom).contains("401") == true
    )

    // 5. AppState 联动：手动检查遇限流自动弹出提示弹窗；静默检查遇限流不弹窗不报错
    let appStateFetcher = RecordingUpdateFetcher(responses: [
      .status(
        403,
        Data(#"{"message":"API rate limit exceeded"}"#.utf8),
        headers: ["X-RateLimit-Remaining": "0"]
      )
    ])
    let appUpdateSvc = AppUpdateService(
      defaults: defaults,
      secureStore: InMemoryUpdateSecureStore(),
      fetcher: appStateFetcher
    )
    let appState = AppState(
      profileStore: BackendProfileStore(defaults: defaults, secureStore: secureStore),
      updateService: appUpdateSvc
    )
    let manualResult = await appState.checkForUpdatesManually(currentVersion: "1.0.12")
    if case .failed = manualResult {
      #expect(appState.lastUpdateFailure?.isRateLimited == true)
      #expect(appState.showsUpdateFailureSheet)
    } else {
      Issue.record("预期手动检查遇限流返回 failed，实际 \(manualResult)")
    }
  }

  // MARK: - 4. 三种令牌来源注入与 GitLab / glpat- 防误发守卫

  @Test func tokenSourcesAndGitLabGuardNeverSendGitLabTokenToGitHubOrLeakToPlaintext() async throws
  {
    let suite = "AppUpdateServiceTests.TokenSources.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let releaseJSON = Data(
      """
      {
        "tag_name": "v1.0.12",
        "name": "v1.0.12",
        "body": "",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.12",
        "draft": false,
        "prerelease": false,
        "assets": []
      }
      """.utf8
    )

    let fetcher = RecordingUpdateFetcher(
      responses: Array(repeating: .status(200, releaseJSON), count: 5)
    )
    let secureStore = InMemoryUpdateSecureStore()
    try secureStore.set(
      Data("github_pat_11ABCDEF_fine_grained".utf8),
      for: "app.update.custom-github-token"
    )

    let profileID = UUID()
    var snapshot = AppUpdateGistTokenSnapshot(
      profileID: profileID,
      profileName: "主后端",
      syncPlatform: "github",
      token: "ghp_reused_github_gist_token"
    )

    let service = AppUpdateService(
      defaults: defaults,
      secureStore: secureStore,
      fetcher: fetcher,
      gistContextProvider: { snapshot }
    )

    // 1. .none 匿名访问：不带 Authorization
    service.githubTokenSource = .none
    _ = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)

    // 2. .reuseGistToken（GitHub 平台 + 合法令牌）：注入 Bearer Gist 令牌
    service.githubTokenSource = .reuseGistToken
    #expect(service.currentGistTokenAvailability().isAvailable)
    _ = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)

    // 3. .reuseGistToken（GitLab 平台）：绝不注入 Authorization
    snapshot = AppUpdateGistTokenSnapshot(
      profileID: profileID,
      profileName: "GitLab后端",
      syncPlatform: "gitlab",
      token: "ghp_even_if_looks_like_github"
    )
    service.notifyGistTokenContextChanged()
    #expect(
      service.currentGistTokenAvailability()
        == .unsupportedPlatform(platform: "gitlab", profileName: "GitLab后端")
    )
    #expect(service.resolveEffectiveGitHubToken() == nil)
    _ = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)

    // 4. .reuseGistToken（平台为 github 但令牌是 glpat- 前缀）：绝不注入 Authorization
    snapshot = AppUpdateGistTokenSnapshot(
      profileID: profileID,
      profileName: "误填后端",
      syncPlatform: "github",
      token: "glpat-secret-gitlab-token-12345"
    )
    service.notifyGistTokenContextChanged()
    #expect(
      service.currentGistTokenAvailability()
        == .unsupportedPlatform(platform: "gitlab", profileName: "误填后端")
    )
    #expect(service.resolveEffectiveGitHubToken() == nil)
    _ = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)

    // 5. .custom（Fine-grained PAT）：注入 Bearer 独立令牌
    service.githubTokenSource = .custom
    _ = await service.checkLatestRelease(currentVersion: "1.0.12", manual: true)

    let requests = await fetcher.capturedRequests()
    #expect(requests.count == 5)
    #expect(requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(
      requests[1].value(forHTTPHeaderField: "Authorization")
        == "Bearer ghp_reused_github_gist_token"
    )
    #expect(requests[2].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(requests[3].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(
      requests[4].value(forHTTPHeaderField: "Authorization")
        == "Bearer github_pat_11ABCDEF_fine_grained"
    )

    // 安全断言：任何令牌绝不写入 UserDefaults 明文或脱敏诊断报告
    let persistedDict = defaults.persistentDomain(forName: suite) ?? [:]
    let serializedDefaults = String(describing: persistedDict)
    #expect(!serializedDefaults.contains("github_pat_11ABCDEF_fine_grained"))
    #expect(!serializedDefaults.contains("ghp_reused_github_gist_token"))
    #expect(!serializedDefaults.contains("glpat-secret-gitlab-token-12345"))

    let appState = AppState(
      profileStore: BackendProfileStore(defaults: defaults, secureStore: secureStore),
      updateService: service
    )
    let diagnostics = AppDiagnostics.report(appState: appState)
    #expect(!diagnostics.contains("github_pat_11ABCDEF_fine_grained"))
    #expect(!diagnostics.contains("ghp_reused_github_gist_token"))
  }

  // MARK: - 5. 独立令牌 Keychain 存储/移除与 /rate_limit + /user 校验（含 Fine-grained 403 降级）

  @Test func customTokenSaveVerifyRemoveAndRateLimitWithFineGrainedFallback() async throws {
    let suite = "AppUpdateServiceTests.Validation.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let rateLimitAuthedJSON = Data(
      #"{"resources":{"core":{"limit":5000,"remaining":4992,"reset":1770007200}}}"#.utf8
    )
    let rateLimitAnonJSON = Data(
      #"{"resources":{"core":{"limit":60,"remaining":58,"reset":1770007200}}}"#.utf8
    )
    let userJSON = Data(#"{"login":"stevensead"}"#.utf8)

    let fetcher = RecordingUpdateFetcher(responses: [
      // 1. Classic PAT: /rate_limit 200 + /user 200
      .status(200, rateLimitAuthedJSON),
      .status(200, userJSON),
      // 2. Fine-grained PAT: /rate_limit 200 + /user 403（优雅降级为令牌有效）
      .status(200, rateLimitAuthedJSON),
      .status(403, Data(#"{"message":"Resource not accessible by personal access token"}"#.utf8)),
      // 3. 无效令牌: /rate_limit 401（绝不覆盖已保存令牌）
      .status(401, Data(#"{"message":"Bad credentials"}"#.utf8)),
      // 4. 移除后匿名查询配额: /rate_limit 200（不请求 /user）
      .status(200, rateLimitAnonJSON),
    ])

    let secureStore = InMemoryUpdateSecureStore()
    let service = AppUpdateService(
      defaults: defaults,
      secureStore: secureStore,
      fetcher: fetcher
    )

    // 先验证 glpat- 格式被本地拦截，零网络请求
    let gitLabResult = await service.saveAndVerifyCustomToken("glpat-should-never-send")
    if case .failed(let msg) = gitLabResult {
      #expect(msg == L10n.tr("检测到 GitLab 令牌格式，请输入有效的 GitHub 个人访问令牌"))
    } else {
      Issue.record("GitLab 令牌应在本地被拒绝，实际 \(gitLabResult)")
    }
    #expect(await fetcher.capturedRequests().isEmpty)
    #expect(!service.hasCustomGitHubToken)

    // 1. 保存并验证 Classic PAT
    let classicResult = await service.saveAndVerifyCustomToken("ghp_classic_token_123")
    if case .verified(let info) = classicResult {
      #expect(info.login == "stevensead")
      #expect(info.usedToken)
      #expect(info.rateLimit.limit == 5_000)
      #expect(info.rateLimit.remaining == 4_992)
    } else {
      Issue.record("Classic PAT 应验证成功，实际 \(classicResult)")
    }
    #expect(service.hasCustomGitHubToken)
    #expect(service.customTokenLogin == "stevensead")
    #expect(service.githubTokenSource == .custom)
    #expect(
      secureStore.string(for: "app.update.custom-github-token") == "ghp_classic_token_123"
    )

    // 2. 保存并验证 Fine-grained PAT（/user 返回 403 仍视为有效）
    let fineGrainedResult = await service.saveAndVerifyCustomToken("github_pat_fine_456")
    if case .verified(let info) = fineGrainedResult {
      #expect(info.login == nil)
      #expect(info.usedToken)
      #expect(info.rateLimit.limit == 5_000)
      #expect(info.rateLimit.remaining == 4_992)
    } else {
      Issue.record("Fine-grained PAT /user 403 应优雅降级为有效，实际 \(fineGrainedResult)")
    }
    #expect(service.hasCustomGitHubToken)
    #expect(service.customTokenLogin == nil)
    #expect(
      secureStore.string(for: "app.update.custom-github-token") == "github_pat_fine_456"
    )

    // 3. 无效令牌返回 401，不覆盖已保存的合法令牌
    let invalidResult = await service.saveAndVerifyCustomToken("ghp_invalid_token")
    if case .failed = invalidResult {
      #expect(
        secureStore.string(for: "app.update.custom-github-token") == "github_pat_fine_456"
      )
    } else {
      Issue.record("无效令牌应返回 failed，实际 \(invalidResult)")
    }

    // 4. 移除独立令牌，自动切回匿名并清理 Keychain 与缓存登录名
    #expect(service.removeCustomGitHubToken())
    #expect(!service.hasCustomGitHubToken)
    #expect(service.customTokenLogin == nil)
    #expect(service.githubTokenSource == .none)
    #expect(secureStore.string(for: "app.update.custom-github-token") == nil)

    // 5. 匿名查询当前配额（不带 Authorization，仅调 /rate_limit）
    let anonResult = await service.fetchCurrentRateLimit()
    if case .verified(let info) = anonResult {
      #expect(!info.usedToken)
      #expect(info.login == nil)
      #expect(info.rateLimit.limit == 60)
      #expect(info.rateLimit.remaining == 58)
    } else {
      Issue.record("匿名配额查询应成功，实际 \(anonResult)")
    }

    let captured = await fetcher.capturedRequests()
    #expect(captured.count == 6)
    #expect(captured[0].url == AppUpdateService.rateLimitAPIURL)
    #expect(captured[1].url == AppUpdateService.userAPIURL)
    #expect(captured[5].url == AppUpdateService.rateLimitAPIURL)
    #expect(captured[5].value(forHTTPHeaderField: "Authorization") == nil)
  }
}

// MARK: - 离线测试桩

private enum StubFetchResponse: Sendable {
  case status(Int, Data, headers: [String: String] = [:])
  case error(URLError.Code)
}

private actor RecordingUpdateFetcher: AppUpdateFetching {
  private var responses: [StubFetchResponse]
  private var requests: [URLRequest] = []

  init(responses: [StubFetchResponse]) {
    self.responses = responses
  }

  func fetchData(from request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    requests.append(request)
    let next = responses.isEmpty ? StubFetchResponse.status(500, Data()) : responses.removeFirst()
    switch next {
    case .status(let code, let data, let headers):
      let response = HTTPURLResponse(
        url: request.url ?? AppUpdateService.defaultLatestReleaseEndpoint,
        statusCode: code,
        httpVersion: "HTTP/1.1",
        headerFields: headers
      )!
      return (data, response)
    case .error(let code):
      throw URLError(code)
    }
  }

  func capturedRequests() -> [URLRequest] {
    requests
  }
}

private final class InMemoryUpdateSecureStore: SecureStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Data] = [:]

  func set(_ data: Data, for key: String) throws {
    lock.withLock { values[key] = data }
  }

  func data(for key: String) throws -> Data? {
    lock.withLock { values[key] }
  }

  func removeValue(for key: String) throws {
    _ = lock.withLock { values.removeValue(forKey: key) }
  }

  func string(for key: String) -> String? {
    lock.withLock {
      values[key].flatMap { String(data: $0, encoding: .utf8) }
    }
  }
}
