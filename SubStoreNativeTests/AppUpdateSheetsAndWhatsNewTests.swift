import Foundation
import Testing

@testable import SubStoreNative

@MainActor
struct AppUpdateSheetsAndWhatsNewTests {
  // MARK: - 1. ReleaseNotesSectionParser Markdown 分组与条目解析

  @Test func releaseNotesParserHandlesHeadingsCategoriesListsAndInlineFormatting() {
    let markdown = """
      <!-- internal build note -->
      ## ✨ 新增
      - 支持 **GitHub 更新令牌** 与 `ETag` 零配额检查
      * 新增 [新版弹窗](https://github.com/stevensead/Sub-Store-iOS) 展示升级日志

      ---

      优化：
      • 改善深浅双色与 __15 套主题色__ 对比度
      1. 缩短冷启动检查耗时，移除 ~~旧提示~~

      ### Fixes
      - [x] 修复 `GitLab` 令牌误发问题

      ```
      ignored code fence line
      ```
      """

    let sections = ReleaseNotesSectionParser.parse(markdown)
    #expect(sections.count == 3)

    #expect(sections[0].title == "✨ 新增")
    #expect(sections[0].items.count == 2)
    #expect(sections[0].items[0].isBullet)
    #expect(sections[0].items[0].plainText == "支持 GitHub 更新令牌 与 ETag 零配额检查")
    #expect(sections[0].items[1].plainText == "新增 新版弹窗 展示升级日志")

    let spans = ReleaseNotesSectionParser.parseInlineSpans(sections[0].items[0].text)
    #expect(
      spans == [
        .plain("支持 "),
        .bold("GitHub 更新令牌"),
        .plain(" 与 "),
        .code("ETag"),
        .plain(" 零配额检查"),
      ]
    )

    #expect(sections[1].title == "优化")
    #expect(sections[1].items.count == 2)
    #expect(sections[1].items[0].isBullet)
    #expect(sections[1].items[0].plainText == "改善深浅双色与 15 套主题色 对比度")
    #expect(sections[1].items[1].isBullet)
    #expect(sections[1].items[1].plainText == "缩短冷启动检查耗时，移除 旧提示")

    #expect(sections[2].title == "Fixes")
    #expect(sections[2].items.count == 1)
    #expect(sections[2].items[0].isBullet)
    #expect(sections[2].items[0].plainText == "修复 GitLab 令牌误发问题")
  }

  @Test func releaseNotesParserReturnsEmptyForBlankOrCommentOnlyNotes() {
    #expect(ReleaseNotesSectionParser.parse("").isEmpty)
    #expect(ReleaseNotesSectionParser.parse("   \n\n  ---  \n<!-- comment -->").isEmpty)
  }

  // MARK: - 2. What's New 首次升级 / 全新安装 / 老用户升级 / 不重复触发

  @Test func whatsNewStoreHandlesFreshInstallUpgradeLegacyTraceAndAcknowledge() throws {
    // 场景 A：全新安装（无 lastSeenVersion 且无历史痕迹）→ 静默写入当前版本，不打扰首次引导
    let freshSuite = "AppWhatsNewTests.Fresh.\(UUID().uuidString)"
    let freshDefaults = try #require(UserDefaults(suiteName: freshSuite))
    defer { freshDefaults.removePersistentDomain(forName: freshSuite) }

    let freshStore = AppWhatsNewStore(defaults: freshDefaults, bypassTestingGuard: true)
    let freshResult = freshStore.evaluateLaunch(
      currentVersion: "1.0.13",
      hasExistingProfiles: false
    )
    #expect(freshResult == nil)
    #expect(freshStore.lastSeenVersion == "1.0.13")

    // 即使全新安装随后添加了后端配置，同版本再次启动也不再弹出
    let freshSecondLaunch = freshStore.evaluateLaunch(
      currentVersion: "1.0.13",
      hasExistingProfiles: true
    )
    #expect(freshSecondLaunch == nil)

    // 场景 B：已看过 1.0.12，升级到 1.0.13 → 自动返回 1.0.13 条目，关闭落盘后不再重复弹出
    let upgradeSuite = "AppWhatsNewTests.Upgrade.\(UUID().uuidString)"
    let upgradeDefaults = try #require(UserDefaults(suiteName: upgradeSuite))
    defer { upgradeDefaults.removePersistentDomain(forName: upgradeSuite) }

    let upgradeStore = AppWhatsNewStore(defaults: upgradeDefaults, bypassTestingGuard: true)
    upgradeStore.markSeen(version: "1.0.12")
    let upgraded = upgradeStore.evaluateLaunch(
      currentVersion: "1.0.13",
      hasExistingProfiles: true
    )
    #expect(upgraded?.version == "1.0.13")
    // 确认在未点击「知道了」之前尚未写入 1.0.13
    #expect(upgradeStore.lastSeenVersion == "1.0.12")

    upgradeStore.markSeen(version: "1.0.13")
    #expect(upgradeStore.lastSeenVersion == "1.0.13")
    #expect(
      upgradeStore.evaluateLaunch(currentVersion: "1.0.13", hasExistingProfiles: true) == nil
    )

    // 场景 C：老用户从 1.0.12 及更早版本升级（无 lastSeenVersion，但有已有后端配置）→ 弹出 1.0.13
    let legacyProfileSuite = "AppWhatsNewTests.LegacyProfile.\(UUID().uuidString)"
    let legacyProfileDefaults = try #require(UserDefaults(suiteName: legacyProfileSuite))
    defer { legacyProfileDefaults.removePersistentDomain(forName: legacyProfileSuite) }

    let legacyProfileStore = AppWhatsNewStore(
      defaults: legacyProfileDefaults,
      bypassTestingGuard: true
    )
    let legacyFromProfiles = legacyProfileStore.evaluateLaunch(
      currentVersion: "1.0.13",
      hasExistingProfiles: true
    )
    #expect(legacyFromProfiles?.version == "1.0.13")

    // 场景 D：老用户无后端配置，但存在历史偏好键（如主题设置）→ 同样识别为老用户升级
    let legacyPrefSuite = "AppWhatsNewTests.LegacyPref.\(UUID().uuidString)"
    let legacyPrefDefaults = try #require(UserDefaults(suiteName: legacyPrefSuite))
    defer { legacyPrefDefaults.removePersistentDomain(forName: legacyPrefSuite) }
    legacyPrefDefaults.set("blue", forKey: "app.theme-palette")

    let legacyPrefStore = AppWhatsNewStore(
      defaults: legacyPrefDefaults,
      bypassTestingGuard: true
    )
    let legacyFromPrefs = legacyPrefStore.evaluateLaunch(
      currentVersion: "1.0.13",
      hasExistingProfiles: false
    )
    #expect(legacyFromPrefs?.version == "1.0.13")
  }

  @Test func whatsNewTakesPriorityOverAutoUpdateSheetInSameLaunch() throws {
    let suite = "AppWhatsNewTests.Priority.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let whatsNewStore = AppWhatsNewStore(defaults: defaults, bypassTestingGuard: true)
    whatsNewStore.markSeen(version: "1.0.12")

    let cachedRelease = AppUpdateRelease(
      tagName: "v1.0.14",
      version: "1.0.14",
      title: "Sub-Store v1.0.14",
      notes: "## 新增\n- 测试版本",
      releaseURL: URL(string: "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.14")!,
      ipaDownloadURL: nil,
      ipaFileName: nil,
      ipaByteSize: nil,
      publishedAt: nil
    )
    defaults.set(
      try JSONEncoder().encode(cachedRelease),
      forKey: "app.update.cached-latest-release"
    )

    let updateService = AppUpdateService(
      defaults: defaults,
      secureStore: InMemorySheetTestSecureStore()
    )
    let appState = AppState(
      profileStore: BackendProfileStore(
        defaults: defaults,
        secureStore: InMemorySheetTestSecureStore()
      ),
      updateService: updateService,
      whatsNewStore: whatsNewStore
    )

    appState.prepareWhatsNewOnLaunch(currentVersion: "1.0.13")
    #expect(appState.pendingWhatsNewRelease?.version == "1.0.13")
    #expect(!appState.shouldAutoPresentUpdateSheet(for: cachedRelease))
    #expect(appState.presentPendingWhatsNewIfNeeded())
    #expect(appState.showsWhatsNewSheet)
    #expect(!appState.presentStartupUpdateSheetIfNeeded())

    appState.markWhatsNewSeen(currentVersion: "1.0.13")
    #expect(!appState.showsWhatsNewSheet)
    #expect(whatsNewStore.lastSeenVersion == "1.0.13")
  }

  // MARK: - 3. 「发现新版本」弹窗暂缓（「稍后」）与手动检查重新展示

  @Test func deferredUpdateSuppressesAutoPromptUntilNewerReleaseButManualCheckAlwaysShows()
    async throws
  {
    let suite = "AppUpdateSheetTests.Defer.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let release1014JSON = Data(
      """
      {
        "tag_name": "v1.0.14",
        "name": "Sub-Store iOS v1.0.14",
        "body": "## 新增\\n- 支持新版更新弹窗",
        "html_url": "https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.14",
        "draft": false,
        "prerelease": false,
        "assets": [
          {
            "name": "SubStoreNative-v1.0.14-unsigned.ipa",
            "size": 6200000,
            "browser_download_url": "https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.14/SubStoreNative-v1.0.14-unsigned.ipa"
          }
        ]
      }
      """.utf8
    )

    let fetcher = SheetTestStubFetcher(responses: [
      .status(200, release1014JSON),
      .status(200, release1014JSON),
    ])

    let secureStore = InMemorySheetTestSecureStore()
    let updateService = AppUpdateService(
      defaults: defaults,
      secureStore: secureStore,
      fetcher: fetcher
    )
    let whatsNewStore = AppWhatsNewStore(defaults: defaults, bypassTestingGuard: true)
    whatsNewStore.markSeen(version: "1.0.13")

    let appState = AppState(
      profileStore: BackendProfileStore(defaults: defaults, secureStore: secureStore),
      updateService: updateService,
      whatsNewStore: whatsNewStore
    )

    // 先手动拉取到 1.0.14 但不立即弹窗，模拟静默检查入队
    let initialResult = await appState.checkForUpdatesManually(
      currentVersion: "1.0.13",
      presentUpdateSheetIfAvailable: false
    )
    guard case .updateAvailable(let release1014) = initialResult else {
      Issue.record("预期获取到 1.0.14，实际 \(initialResult)")
      return
    }
    #expect(!appState.showsUpdateAvailableSheet)
    #expect(appState.presentStartupUpdateSheetIfNeeded())
    #expect(appState.showsUpdateAvailableSheet)

    // 点击「稍后」：记录暂缓版本并关闭弹窗
    appState.deferAvailableUpdate()
    #expect(!appState.showsUpdateAvailableSheet)
    #expect(updateService.deferredUpdateVersion == "1.0.14")
    #expect(updateService.isVersionDeferred("1.0.14"))
    #expect(!updateService.isVersionDeferred("1.0.15"))

    // 模拟下次冷启动（重建服务与状态实例）：1.0.14 已被暂缓，不再自动打扰
    let restartedService = AppUpdateService(
      defaults: defaults,
      secureStore: secureStore,
      fetcher: fetcher
    )
    let restartedState = AppState(
      profileStore: BackendProfileStore(defaults: defaults, secureStore: secureStore),
      updateService: restartedService,
      whatsNewStore: whatsNewStore
    )
    #expect(restartedService.isVersionDeferred("1.0.14"))
    #expect(!restartedState.shouldAutoPresentUpdateSheet(for: release1014))
    #expect(!restartedState.presentStartupUpdateSheetIfNeeded())

    // 手动检查更新时，即使 1.0.14 之前点过「稍后」，也依然正常弹出更新弹窗
    let manualResult = await restartedState.checkForUpdatesManually(currentVersion: "1.0.13")
    if case .updateAvailable(let manualRelease) = manualResult {
      #expect(manualRelease.version == "1.0.14")
      #expect(restartedState.showsUpdateAvailableSheet)
    } else {
      Issue.record("预期手动检查返回 updateAvailable，实际 \(manualResult)")
    }
  }

  // MARK: - 4. 中英双语目录与零中文残留验证

  @Test func whatsNewCatalogAndUpdateSheetStringsHaveZeroChineseLeakInEnglishMode() throws {
    let cjkRegex = try NSRegularExpression(pattern: #"[\u4e00-\u9fff]"#)

    func containsCJK(_ text: String) -> Bool {
      let range = NSRange(text.startIndex..., in: text)
      return cjkRegex.firstMatch(in: text, range: range) != nil
    }

    // 中文模式验证
    AppLocalization.withLanguage("zh-Hans") {
      let r16 = AppWhatsNewCatalog.release(for: "1.0.16")
      #expect(r16 != nil)
      #expect(r16?.sections.count == 1)
      #expect(r16?.sections[0].category.title == "优化")
      #expect(r16?.sections[0].items.count == 2)
      #expect(AppWhatsNewCatalog.resolvedRelease(for: "9.9.9").version == "1.0.16")
      #expect(L10n.tr("Sub-Store %@ 的新功能", "1.0.16") == "Sub-Store 1.0.16 的新功能")

      let r15 = AppWhatsNewCatalog.release(for: "1.0.15")
      #expect(r15 != nil)
      #expect(r15?.sections.count == 2)
      #expect(r15?.sections[0].category.title == "新增")
      #expect(r15?.sections[0].items.count == 1)
      #expect(r15?.sections[1].category.title == "优化")
      #expect(r15?.sections[1].items.count == 1)
      #expect(L10n.tr("Sub-Store %@ 的新功能", "1.0.15") == "Sub-Store 1.0.15 的新功能")

      let r14 = AppWhatsNewCatalog.release(for: "1.0.14")
      #expect(r14 != nil)
      #expect(r14?.sections.count == 2)
      #expect(r14?.sections[0].category.title == "新增")
      #expect(r14?.sections[0].items.count == 2)
      #expect(r14?.sections[1].category.title == "优化")
      #expect(r14?.sections[1].items.count == 2)
      #expect(L10n.tr("Sub-Store %@ 的新功能", "1.0.14") == "Sub-Store 1.0.14 的新功能")

      let r13 = AppWhatsNewCatalog.release(for: "1.0.13")
      #expect(r13 != nil)
      #expect(r13?.sections.count == 3)
      #expect(r13?.sections[0].category.title == "新增")
      #expect(r13?.sections[1].category.title == "优化")
      #expect(r13?.sections[2].category.title == "修复")
      #expect(L10n.tr("Sub-Store %@ 的新功能", "1.0.13") == "Sub-Store 1.0.13 的新功能")
      #expect(L10n.tr("发现新版本") == "发现新版本")
      #expect(L10n.tr("稍后") == "稍后")
      #expect(L10n.tr("知道了") == "知道了")

      let r12 = AppWhatsNewCatalog.release(for: "1.0.12")
      #expect(r12 != nil)
      #expect(r12?.sections.count == 3)
    }

    // 英文模式零中文残留验证
    AppLocalization.withLanguage("en") {
      let allReleases = AppWhatsNewCatalog.allReleases
      #expect(allReleases.count >= 5)
      #expect(allReleases.first?.version == "1.0.16")
      for release in allReleases {
        let heading = L10n.tr("Sub-Store %@ 的新功能", release.version)
        #expect(heading == "What's New in Sub-Store \(release.version)")
        #expect(!containsCJK(heading))
        for section in release.sections {
          #expect(!section.category.title.isEmpty)
          #expect(!containsCJK(section.category.title))
          for item in section.items {
            #expect(!item.title.isEmpty)
            #expect(!item.description.isEmpty)
            #expect(!containsCJK(item.title))
            #expect(!containsCJK(item.description))
          }
        }
      }

      let uiKeys = [
        L10n.tr("发现新版本"),
        L10n.tr("稍后"),
        L10n.tr("知道了"),
        L10n.tr("下载 IPA 安装"),
        L10n.tr("打开已下载的 IPA 安装"),
        L10n.tr("前往 GitHub 更新"),
        L10n.tr("其他安装方式"),
        L10n.tr("查看更新详情"),
        L10n.tr("本版本新功能"),
        L10n.tr("此版本包含体验优化与问题修复，可前往 GitHub 查看完整发布说明。"),
      ]
      for text in uiKeys {
        #expect(!text.isEmpty)
        #expect(!containsCJK(text))
      }
    }
  }
}

// MARK: - 离线测试桩

private enum SheetTestStubResponse: Sendable {
  case status(Int, Data, headers: [String: String] = [:])
}

private actor SheetTestStubFetcher: AppUpdateFetching {
  private var responses: [SheetTestStubResponse]

  init(responses: [SheetTestStubResponse]) {
    self.responses = responses
  }

  func fetchData(from request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let next =
      responses.isEmpty ? SheetTestStubResponse.status(500, Data()) : responses.removeFirst()
    switch next {
    case .status(let code, let data, let headers):
      let response = HTTPURLResponse(
        url: request.url ?? AppUpdateService.defaultLatestReleaseEndpoint,
        statusCode: code,
        httpVersion: "HTTP/1.1",
        headerFields: headers
      )!
      return (data, response)
    }
  }
}

private final class InMemorySheetTestSecureStore: SecureStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [String: Data] = [:]

  func set(_ data: Data, for key: String) throws {
    lock.withLock { storage[key] = data }
  }

  func data(for key: String) throws -> Data? {
    lock.withLock { storage[key] }
  }

  func removeValue(for key: String) throws {
    _ = lock.withLock { storage.removeValue(forKey: key) }
  }
}
