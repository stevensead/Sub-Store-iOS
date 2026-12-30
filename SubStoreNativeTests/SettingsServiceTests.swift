import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct SettingsServiceTests {
  @Test
  func 数值字符串与数字设置可以统一映射() throws {
    let settings = try JSONDecoder().decode(
      RemoteSettings.self,
      from: Data(
        """
        {
          "defaultTimeout":15000,
          "logsMaxCount":"1000",
          "appearanceSetting":{
            "isSimpleMode":true,
            "futureField":"keep"
          }
        }
        """.utf8
      )
    )
    let draft = SettingsDraft(settings: settings)

    #expect(draft.defaultTimeout == "15000")
    #expect(draft.logsMaxCount == "1000")
    #expect(draft.isSimpleMode)
    #expect(settings.object("appearanceSetting")["futureField"] == .string("keep"))
  }

  @Test
  func 设置字段映射覆盖Web主要分组且只提交增量字段() throws {
    var draft = SettingsDraft()
    draft.gistToken = "SECRET"
    draft.ageSecretKey = "AGE-SECRET"

    #expect(
      Set(draft.githubPatch.keys)
        == [
          "syncPlatform", "githubUser", "gistToken", "gistUpload",
          "gistDownloadTokenStrategy", "age-secret-key", "githubApiUrl",
          "githubApiTimeout", "artifactSyncBatchSize", "githubProxy",
          "githubProxyRegex",
        ]
    )
    #expect(
      Set(draft.requestPatch.keys)
        == [
          "defaultProxy", "defaultUserAgent", "defaultFlowUserAgent",
          "defaultTimeout", "backendRequestConcurrency",
          "backendRequestConcurrencyWaitTime",
        ]
    )
    #expect(
      Set(draft.cachePatch.keys)
        == [
          "cacheThreshold", "resourceCacheTtl", "headersCacheTtl",
          "scriptCacheTtl", "logsMaxCount",
        ]
    )
    #expect(Set(draft.appearancePatch.keys) == ["appearanceSetting"])

    let data = try JSONEncoder().encode(SettingsPatch(values: draft.appearancePatch))
    let object = try #require(
      JSONSerialization.jsonObject(with: data) as? [String: Any]
    )
    #expect(Set(object.keys) == ["appearanceSetting"])
  }

  @Test
  func 外观设置完整映射Web字段并兼容旧常用配置开关() throws {
    let settings = try JSONDecoder().decode(
      RemoteSettings.self,
      from: Data(
        """
        {
          "appearanceSetting":{
            "isSimpleMode":true,
            "isLeftRight":true,
            "isDefaultIcon":true,
            "isShowIcon":false,
            "iconFit":"cover",
            "isIconColor":true,
            "isSimpleReicon":false,
            "isSimpleShowRemark":true,
            "isSubItemMenuFold":false,
            "showFloatingRefreshButton":false,
            "showFloatingAddButton":false,
            "createItemPosition":"top",
            "displayPreviewInWebPage":false,
            "invalidShareFakeNode":true,
            "subProgressStyle":"background",
            "hidePublicLinkActionButton":true,
            "editorGroupingMode":"always",
            "isEditorCommon":false,
            "actionButtonsDisplayMode":"compact",
            "manualSubscriptionsDisplayMode":"expanded",
            "istabBar":true,
            "istabBar2":true,
            "istabBar3":true,
            "listPageViewMode":"dual-column",
            "listPageViewModeInWideScreenNarrowMode":"single-column",
            "useNarrowModeOnWideScreen":true
          }
        }
        """.utf8
      )
    )

    let draft = SettingsDraft(settings: settings)
    #expect(draft.isSimpleMode)
    #expect(draft.isLeftRight)
    #expect(draft.isDefaultIcon)
    #expect(!draft.isShowIcon)
    #expect(draft.iconFit == .cover)
    #expect(draft.editorGroupingMode == .always)
    #expect(draft.editorCommonDisplayMode == .hidden)
    #expect(draft.actionButtonsDisplayMode == .compact)
    #expect(draft.manualSubscriptionsDisplayMode == .expanded)
    #expect(draft.createItemPosition == .top)
    #expect(draft.listPageViewMode == .dualColumn)
    #expect(draft.listPageViewModeInWideScreenNarrowMode == .singleColumn)
    #expect(draft.useNarrowModeOnWideScreen)

    let appearance = try #require(draft.appearancePatch["appearanceSetting"])
    guard case .object(let values) = appearance else {
      Issue.record("appearanceSetting 必须编码为对象")
      return
    }
    #expect(
      Set(values.keys)
        == [
          "isSimpleMode", "isLeftRight", "isDefaultIcon", "isShowIcon",
          "iconFit", "isIconColor", "isSimpleReicon", "isSimpleShowRemark",
          "isSubItemMenuFold", "showFloatingRefreshButton",
          "showFloatingAddButton", "createItemPosition",
          "displayPreviewInWebPage", "invalidShareFakeNode",
          "subProgressStyle", "hidePublicLinkActionButton",
          "editorGroupingMode", "editorCommonDisplayMode", "isEditorCommon",
          "actionButtonsDisplayMode", "manualSubscriptionsDisplayMode",
          "istabBar", "istabBar2", "istabBar3", "listPageViewMode",
          "listPageViewModeInWideScreenNarrowMode", "useNarrowModeOnWideScreen",
        ]
    )
  }

  @Test
  func 设置读取增量更新Gist和完整备份契约完整() async throws {
    let client = SettingsContractClient(
      responses: [
        #"{"status":"success","data":{"githubUser":"test-user"}}"#,
        #"{"status":"success","data":{"defaultTimeout":"20000"}}"#,
        #"{"status":"success"}"#,
        #"{"status":"success"}"#,
        #"{"subscriptions":[]}"#,
        #"{"status":"success"}"#,
        #"{"status":"success"}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com/prefix"))
    let service = SettingsService(client: client)

    _ = try await service.get(baseURL: baseURL)
    _ = try await service.update(
      ["defaultTimeout": .string("20000")],
      baseURL: baseURL
    )
    try await service.syncGist(
      action: .upload,
      encode: .age,
      baseURL: baseURL
    )
    try await service.syncGist(
      action: .download,
      keep: [
        "settings.gistDownloadTokenStrategy",
        "settings.gistToken",
      ],
      tokenStrategy: .keep,
      baseURL: baseURL
    )
    let backup = try await service.downloadStorage(baseURL: baseURL)
    try await service.restoreStorage(
      content: String(decoding: backup.data, as: UTF8.self),
      baseURL: baseURL
    )
    try await service.refresh(baseURL: baseURL)

    #expect(
      await client.paths()
        == [
          ["api", "settings"],
          ["api", "settings"],
          ["api", "utils", "backup"],
          ["api", "utils", "backup"],
          ["api", "storage"],
          ["api", "storage"],
          ["api", "utils", "refresh"],
        ]
    )
    #expect(
      await client.methods()
        == [.get, .patch, .get, .get, .get, .post, .get]
    )
    #expect(
      await client.queries()[2]
        == [
          URLQueryItem(name: "action", value: "upload"),
          URLQueryItem(name: "encode", value: "age"),
        ]
    )
    #expect(
      await client.queries()[3]
        == [
          URLQueryItem(name: "action", value: "download"),
          URLQueryItem(
            name: "keep",
            value: "settings.gistDownloadTokenStrategy,settings.gistToken"
          ),
          URLQueryItem(name: "tokenStrategy", value: "keep"),
        ]
    )
    #expect(await client.timeouts()[2] == 120)
    #expect(await client.timeouts()[4] == 120)
  }

  @Test
  func age密钥生成和公钥派生使用正确字段() async throws {
    let client = SettingsContractClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "type":"x25519",
            "age-secret-key":"AGE-SECRET",
            "age-public-key":"age1public"
          }
        }
        """,
        #"{"status":"success","data":{"age-public-key":"age1public"}}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let service = AgeService(client: client)

    let pair = try await service.generateKeyPair(type: .x25519, baseURL: baseURL)
    let publicKey = try await service.derivePublicKey(
      secretKey: pair.secretKey,
      baseURL: baseURL
    )

    #expect(pair.publicKey == "age1public")
    #expect(publicKey.publicKey == "age1public")
    #expect(
      await client.paths()
        == [
          ["api", "utils", "age", "key-pair"],
          ["api", "utils", "age", "public-key"],
        ]
    )
    let body = try #require(await client.bodies()[1])
    let object = try #require(
      JSONSerialization.jsonObject(with: body) as? [String: String]
    )
    #expect(object["age-secret-key"] == "AGE-SECRET")
  }

  @Test @MainActor
  func 备份恢复会拒绝非法结构和超大文件并兼容BOM与Base64() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SettingsStore()
    store.configure(
      client: SettingsContractClient(
        responses: [
          #"{"status":"success"}"#,
          #"{"status":"success"}"#,
          #"{"status":"success"}"#,
          #"{"status":"success"}"#,
        ]
      ),
      baseURL: baseURL,
      profileID: nil
    )

    #expect(!(await store.restoreBackup(data: Data("not-json".utf8))))
    #expect(!(await store.restoreBackup(data: Data(#"["not-an-object"]"#.utf8))))
    #expect(
      !(await store.restoreBackup(data: Data(repeating: 0, count: 20 * 1_024 * 1_024 + 1)))
    )
    #expect(await store.restoreBackup(data: Data(#"{"subscriptions":[]}"#.utf8)))

    // 带 UTF-8 BOM 的备份 JSON
    let bomJSON = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"settings":{"isSimpleMode":true}}"#.utf8)
    #expect(await store.restoreBackup(data: bomJSON))

    // Base64 编码的完整备份（含换行与尾随空白）
    let rawJSON = Data(#"{"settings":{},"subs":[]}"#.utf8)
    let base64 = rawJSON.base64EncodedString()
    #expect(await store.restoreBackup(data: Data(base64.utf8)))
    let splitIndex = base64.index(base64.startIndex, offsetBy: base64.count / 2)
    let multilineBase64 = "\(base64[..<splitIndex])\n\(base64[splitIndex...])\n"
    #expect(await store.restoreBackup(data: Data(multilineBase64.utf8)))
  }

  @Test @MainActor
  func 恢复备份会压缩明文JSON且不转义斜杠并保持Base64原样() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let client = SettingsContractClient(
      responses: [
        #"{"status":"success"}"#,
        #"{"status":"success"}"#,
      ]
    )
    let store = SettingsStore()
    store.configure(client: client, baseURL: baseURL, profileID: nil)

    let prettyBackup = """
      {
        "settings" : {
          "githubApiUrl" : "https://api.github.com/repos/demo/sub-store"
        },
        "subs" : [
          {
            "name" : "demo",
            "url" : "https://example.com/sub/a/b?flag=1"
          }
        ]
      }
      """
    #expect(await store.restoreBackup(data: Data(prettyBackup.utf8)))

    let rawBase64 = Data(#"{"settings":{},"subs":[]}"#.utf8).base64EncodedString()
    #expect(await store.restoreBackup(data: Data(rawBase64.utf8)))

    let bodies = await client.bodies()
    let firstBody = try #require(bodies[0])
    let firstBodyString = try #require(String(data: firstBody, encoding: .utf8))
    #expect(!firstBodyString.contains(#"\/"#))
    #expect(firstBodyString.contains("https://example.com/sub/a/b?flag=1"))

    let firstPayload = try #require(
      JSONSerialization.jsonObject(with: firstBody) as? [String: String]
    )
    let sentContent = try #require(firstPayload["content"])
    #expect(!sentContent.contains("\n"))
    #expect(sentContent.count < prettyBackup.count)
    #expect(!sentContent.contains(#"\/"#))

    let decodedContent = try #require(
      JSONSerialization.jsonObject(with: Data(sentContent.utf8)) as? [String: Any]
    )
    let decodedSettings = try #require(decodedContent["settings"] as? [String: String])
    #expect(decodedSettings["githubApiUrl"] == "https://api.github.com/repos/demo/sub-store")

    let secondBody = try #require(bodies[1])
    let secondPayload = try #require(
      JSONSerialization.jsonObject(with: secondBody) as? [String: String]
    )
    #expect(secondPayload["content"] == rawBase64)
  }

  @Test
  func 导出备份文件名自动补齐json扩展名并清洗非法字符() {
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "sub-store_data_2026-12-21")
        == "sub-store_data_2026-12-21.json"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "sub-store_data_2026-12-21.json")
        == "sub-store_data_2026-12-21.json"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "BACKUP.JSON")
        == "BACKUP.JSON"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "sub-store/data:2026.")
        == "sub-store-data-2026.json"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "   ")
        == "sub-store-backup.json"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: "...")
        == "sub-store-backup.json"
    )
    #expect(
      SettingsStore.resolvedBackupFilename(suggested: nil).hasSuffix(".json")
    )
  }

  @Test @MainActor
  func 导出完整备份写入独立临时目录自动补全后缀并清理旧快照() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let client = SettingsContractClient(
      responses: [
        #"{"settings":{},"subs":[]}"#,
        #"{"settings":{},"subs":[{"name":"demo"}]}"#,
      ],
      headers: [
        ["Content-Disposition": #"attachment; filename="sub-store_data_2026-12-21""#],
        ["Content-Disposition": #"attachment; filename="sub-store_data_2026-12-22.json""#],
      ]
    )
    let store = SettingsStore()
    store.configure(client: client, baseURL: baseURL, profileID: nil)

    let firstURL = try #require(await store.downloadBackup())
    #expect(firstURL.lastPathComponent == "sub-store_data_2026-12-21.json")
    #expect(firstURL.deletingLastPathComponent().lastPathComponent == "SubStoreBackupExports")
    #expect(FileManager.default.fileExists(atPath: firstURL.path))

    let secondURL = try #require(await store.downloadBackup())
    #expect(secondURL.lastPathComponent == "sub-store_data_2026-12-22.json")
    #expect(FileManager.default.fileExists(atPath: secondURL.path))
    #expect(!FileManager.default.fileExists(atPath: firstURL.path))

    try? FileManager.default.removeItem(at: secondURL)
  }

  @Test
  func 符号链接目录下构造尚不存在的导出路径成功且非法路径仍被拦截() throws {
    let fileManager = FileManager.default
    let sandboxRoot = fileManager.temporaryDirectory.appending(
      path: "substore-symlink-export-test-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? fileManager.removeItem(at: sandboxRoot) }

    let realVar = sandboxRoot.appending(path: "private-var", directoryHint: .isDirectory)
    let realExportDir = realVar.appending(
      path: "SubStoreBackupExports",
      directoryHint: .isDirectory
    )
    let symlinkVar = sandboxRoot.appending(path: "var", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: realExportDir, withIntermediateDirectories: true)
    try fileManager.createSymbolicLink(at: symlinkVar, withDestinationURL: realVar)

    let symlinkExportDir = symlinkVar.appending(
      path: "SubStoreBackupExports",
      directoryHint: .isDirectory
    )
    let filename = "sub-store_data_2026-12-21.json"

    // 目标文件尚不存在时，通过符号链接目录构造路径并原子写入必须成功
    let targetURL = try SettingsStore.resolvedBackupExportURL(
      filename: filename,
      in: symlinkExportDir
    )
    #expect(!fileManager.fileExists(atPath: targetURL.path))

    let payload = Data(#"{"settings":{},"subs":[]}"#.utf8)
    try payload.write(to: targetURL, options: .atomic)
    let realTargetURL = realExportDir.appending(component: filename, directoryHint: .notDirectory)
    #expect(try Data(contentsOf: realTargetURL) == payload)

    // 非法文件名或路径遍历必须继续被拦截
    for invalidName in ["", ".", "..", "../escape.json", "nested/backup.json", #"a\b.json"#] {
      #expect(throws: SettingsStoreError.invalidBackupExportPath) {
        _ = try SettingsStore.resolvedBackupExportURL(
          filename: invalidName,
          in: symlinkExportDir
        )
      }
    }
  }

  @Test @MainActor
  func 远端敏感设置会同步到系统钥匙串抽象并缓存同步平台() async throws {
    let suite = "SettingsServiceTests.SyncPlatform.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let profileID = UUID()
    let secureStore = SettingsInMemorySecureStore()
    let client = SettingsContractClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "syncPlatform":"gitlab",
            "gistToken":"TOKEN",
            "age-secret-key":"AGE-SECRET"
          }
        }
        """,
        """
        {
          "status":"success",
          "data":{
            "syncPlatform":"github",
            "gistToken":"ghp_new_token",
            "age-secret-key":"AGE-SECRET"
          }
        }
        """,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SettingsStore()
    store.configure(
      client: client,
      baseURL: baseURL,
      profileID: profileID,
      secureStore: secureStore,
      defaults: defaults
    )

    await store.load(force: true)

    #expect(secureStore.string(for: "settings.\(profileID).gist-token") == "TOKEN")
    #expect(
      secureStore.string(for: "settings.\(profileID).age-secret-key") == "AGE-SECRET"
    )
    #expect(SettingsStore.cachedSyncPlatform(for: profileID, defaults: defaults) == "gitlab")
    #expect(SettingsStore.cachedGistToken(for: profileID, secureStore: secureStore) == "TOKEN")

    var updatedDraft = store.draft
    updatedDraft.syncPlatform = "github"
    updatedDraft.gistToken = "ghp_new_token"
    #expect(await store.saveGitHub(updatedDraft))
    #expect(SettingsStore.cachedSyncPlatform(for: profileID, defaults: defaults) == "github")
    #expect(
      SettingsStore.cachedGistToken(for: profileID, secureStore: secureStore) == "ghp_new_token"
    )
  }

  @Test @MainActor
  func gist下载携带keep且不传encode并支持不再询问静默保存策略() async throws {
    let client = SettingsContractClient(
      responses: [
        // 1. load()
        #"{"status":"success","data":{"gistToken":"TOK","gistUpload":"age","age-secret-key":"AGE-SEC","gistDownloadTokenStrategy":"ask"}}"#,
        // 2. upload
        #"{"status":"success"}"#,
        // 3. reload after upload
        #"{"status":"success","data":{"gistToken":"TOK","gistUpload":"age","age-secret-key":"AGE-SEC","gistDownloadTokenStrategy":"ask"}}"#,
        // 4. silent PATCH settings (rememberStrategy: true)
        #"{"status":"success","data":{"gistToken":"TOK","gistUpload":"age","age-secret-key":"AGE-SEC","gistDownloadTokenStrategy":"keep"}}"#,
        // 5. download with keep
        #"{"status":"success"}"#,
        // 6. reload after download
        #"{"status":"success","data":{"gistToken":"TOK","gistUpload":"age","age-secret-key":"AGE-SEC","gistDownloadTokenStrategy":"keep"}}"#,
        // 7. download with overwrite
        #"{"status":"success"}"#,
        // 8. reload after overwrite
        #"{"status":"success","data":{"gistToken":"TOK","gistUpload":"age","age-secret-key":"AGE-SEC","gistDownloadTokenStrategy":"keep"}}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SettingsStore()
    store.configure(client: client, baseURL: baseURL, profileID: nil)
    await store.load(force: true)

    await store.syncGist(action: .upload)
    await store.syncGist(action: .download, tokenStrategy: .keep, rememberStrategy: true)
    await store.syncGist(action: .download, tokenStrategy: .overwrite, rememberStrategy: false)

    let paths = await client.paths()
    let methods = await client.methods()
    let queries = await client.queries()
    let bodies = await client.bodies()

    // Upload: action=upload & encode=age (no keep/tokenStrategy)
    #expect(paths[1] == ["api", "utils", "backup"])
    #expect(
      queries[1] == [
        URLQueryItem(name: "action", value: "upload"),
        URLQueryItem(name: "encode", value: "age"),
      ]
    )

    // Silent PATCH before download when rememberStrategy == true
    #expect(paths[3] == ["api", "settings"])
    #expect(methods[3] == .patch)
    let patchBody = try #require(bodies[3])
    let patchObj = try #require(JSONSerialization.jsonObject(with: patchBody) as? [String: String])
    #expect(patchObj == ["gistDownloadTokenStrategy": "keep"])

    // Download (.keep): keep both strategy and gistToken, NO encode
    #expect(paths[4] == ["api", "utils", "backup"])
    #expect(
      queries[4] == [
        URLQueryItem(name: "action", value: "download"),
        URLQueryItem(
          name: "keep",
          value: "settings.gistDownloadTokenStrategy,settings.gistToken"
        ),
        URLQueryItem(name: "tokenStrategy", value: "keep"),
      ]
    )

    // Download (.overwrite): keep strategy only, NO encode
    #expect(paths[6] == ["api", "utils", "backup"])
    #expect(
      queries[6] == [
        URLQueryItem(name: "action", value: "download"),
        URLQueryItem(name: "keep", value: "settings.gistDownloadTokenStrategy"),
        URLQueryItem(name: "tokenStrategy", value: "overwrite"),
      ]
    )
  }

  @Test @MainActor
  func 缓存刷新返回布尔结果区分未连接成功与失败() async throws {
    // 1. 未连接后端时返回 false
    let disconnectedStore = SettingsStore()
    let disconnectedSucceeded = await disconnectedStore.refreshCache()
    #expect(!disconnectedSucceeded)
    if case .failed = disconnectedStore.writeState {
      #expect(true)
    } else {
      Issue.record("未连接后端时刷新缓存应进入 failed 状态")
    }

    // 2. 后端返回成功时返回 true
    let baseURL = try #require(URL(string: "https://example.com"))
    let successClient = SettingsContractClient(responses: [#"{"status":"success"}"#])
    let successStore = SettingsStore()
    successStore.configure(client: successClient, baseURL: baseURL, profileID: nil)
    let refreshSucceeded = await successStore.refreshCache()
    #expect(refreshSucceeded)
    #expect(await successClient.paths() == [["api", "utils", "refresh"]])
    if case .succeeded = successStore.writeState {
      #expect(true)
    } else {
      Issue.record("刷新缓存成功应进入 succeeded 状态")
    }

    // 3. 后端返回错误时返回 false
    let failedClient = SettingsContractClient(
      responses: [#"{"status":"failed","error":{"message":"refresh failed"}}"#]
    )
    let failedStore = SettingsStore()
    failedStore.configure(client: failedClient, baseURL: baseURL, profileID: nil)
    let refreshFailed = await failedStore.refreshCache()
    #expect(!refreshFailed)
    if case .failed = failedStore.writeState {
      #expect(true)
    } else {
      Issue.record("刷新缓存失败应进入 failed 状态")
    }
  }
}

private actor SettingsContractClient: APIClient {
  private var responseData: [Data]
  private var responseHeaders: [[String: String]?]
  private var recordedPaths: [[String]] = []
  private var recordedMethods: [HTTPMethod] = []
  private var recordedQueries: [[URLQueryItem]] = []
  private var recordedBodies: [Data?] = []
  private var recordedTimeouts: [TimeInterval] = []

  init(responses: [String], headers: [[String: String]?] = []) {
    responseData = responses.map { Data($0.utf8) }
    responseHeaders = headers
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    recordedPaths.append(endpoint.pathSegments)
    recordedMethods.append(endpoint.method)
    recordedQueries.append(endpoint.queryItems)
    recordedBodies.append(endpoint.body)
    recordedTimeouts.append(endpoint.timeout)
    let headers = responseHeaders.isEmpty ? nil : responseHeaders.removeFirst()
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: headers
    )!
    return try endpoint.decode(responseData.removeFirst(), response)
  }

  func paths() -> [[String]] { recordedPaths }
  func methods() -> [HTTPMethod] { recordedMethods }
  func queries() -> [[URLQueryItem]] { recordedQueries }
  func bodies() -> [Data?] { recordedBodies }
  func timeouts() -> [TimeInterval] { recordedTimeouts }
}

private final class SettingsInMemorySecureStore: SecureStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Data] = [:]

  func set(_ data: Data, for key: String) {
    lock.withLock { values[key] = data }
  }

  func data(for key: String) -> Data? {
    lock.withLock { values[key] }
  }

  func removeValue(for key: String) {
    _ = lock.withLock { values.removeValue(forKey: key) }
  }

  func string(for key: String) -> String? {
    lock.withLock {
      values[key].flatMap { String(data: $0, encoding: .utf8) }
    }
  }
}
