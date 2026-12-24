import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct ShareServiceTests {
  @Test
  func 四种失效方式编码符合接口契约() throws {
    var draft = ShareDraft()
    draft.sourceName = "机场 订阅"
    draft.token = "自定义 token"
    draft.agePublicKey = "age1public"

    draft.expirationMode = .duration
    draft.expiresUnit = .lifetime
    draft.expiresValue = ""
    #expect(draft.isLifetimeExpiration)
    #expect(draft.isValid)
    var object = try encodedObject(draft)
    var options = try #require(object["options"] as? [String: Any])
    #expect(options["mode"] as? String == "duration")
    #expect(options["expiresUnit"] as? String == "lifetime")
    #expect(options["expiresIn"] == nil)
    #expect(options["expiresValue"] == nil)

    // 历史 .forever 编程态统一走标准 lifetime 契约
    draft.expirationMode = .forever
    object = try encodedObject(draft)
    options = try #require(object["options"] as? [String: Any])
    #expect(options["mode"] as? String == "duration")
    #expect(options["expiresUnit"] as? String == "lifetime")
    #expect(options["expiresIn"] == nil)
    #expect(options["expiresValue"] == nil)

    draft.expirationMode = .duration
    draft.expiresValue = "2"
    draft.expiresUnit = .month
    object = try encodedObject(draft)
    options = try #require(object["options"] as? [String: Any])
    #expect(options["mode"] as? String == "duration")
    #expect(options["expiresIn"] as? String == "60d")
    #expect(options["expiresValue"] as? String == "2")
    #expect(options["expiresUnit"] as? String == "month")

    draft.expirationMode = .dateTime
    draft.exactDate = Date(timeIntervalSince1970: 1_900_000_000)
    object = try encodedObject(draft)
    options = try #require(object["options"] as? [String: Any])
    #expect(options["mode"] as? String == "datetime")
    #expect(options["exp"] as? Int64 == 1_900_000_000_000)

    draft.expirationMode = .count
    draft.count = "20"
    draft.usedCount = "3"
    object = try encodedObject(draft)
    options = try #require(object["options"] as? [String: Any])
    #expect(options["mode"] as? String == "count")
    #expect(options["count"] as? Int == 20)
    #expect(options["usedCount"] as? Int == 3)

    let payload = try #require(object["payload"] as? [String: Any])
    #expect(payload["token"] as? String == "自定义 token")
    #expect(payload["age-public-key"] as? String == "age1public")
  }

  @Test
  func 日期时间边界与后端版本门禁符合前端契约() {
    let minimumDate = Date(
      timeIntervalSince1970:
        Double(ShareExpirationDateContract.minimumMilliseconds) / 1_000
    )
    let tooEarly = minimumDate.addingTimeInterval(-0.001)
    let tooLarge = Date(
      timeIntervalSince1970:
        Double(ShareExpirationDateContract.maximumMilliseconds + 1) / 1_000
    )

    #expect(ShareExpirationDateContract.milliseconds(for: minimumDate) != nil)
    #expect(ShareExpirationDateContract.milliseconds(for: tooEarly) == nil)
    #expect(ShareExpirationDateContract.milliseconds(for: tooLarge) == nil)
    #expect(ShareExpirationDateContract.supportsBackendVersion("v2.22.6"))
    #expect(ShareExpirationDateContract.supportsBackendVersion("Sub-Store 2.23"))
    #expect(!ShareExpirationDateContract.supportsBackendVersion("2.22.5"))
    #expect(!ShareExpirationDateContract.supportsBackendVersion(nil))

    #expect(ShareExpirationDateContract.minimumLifetimeBackendVersion == "2.42.5")
    #expect(ShareExpirationDateContract.supportsLifetimeBackendVersion("2.42.5"))
    #expect(ShareExpirationDateContract.supportsLifetimeBackendVersion("v2.42.5"))
    #expect(ShareExpirationDateContract.supportsLifetimeBackendVersion("2.43.0"))
    #expect(!ShareExpirationDateContract.supportsLifetimeBackendVersion("2.42.4"))
    #expect(!ShareExpirationDateContract.supportsLifetimeBackendVersion("2.41.9"))
    #expect(!ShareExpirationDateContract.supportsLifetimeBackendVersion(nil))
  }

  @Test
  func 长期有效分享与未知时长单位解码容错且历史永不过期平滑映射() throws {
    let data = Data(
      """
      [
        {
          "type":"sub",
          "name":"LifetimeSub",
          "token":"LIFE-1",
          "mode":"duration",
          "expiresUnit":"lifetime"
        },
        {
          "type":"col",
          "name":"LegacyForever",
          "token":"FOREVER-1"
        },
        {
          "type":"sub",
          "name":"FutureUnitSub",
          "token":"FUTURE-1",
          "mode":"duration",
          "expiresUnit":"decade",
          "expiresIn":"3650d"
        }
      ]
      """.utf8
    )

    let shares = try JSONDecoder().decode([ShareRecord].self, from: data)
    #expect(shares.count == 3)

    let lifetime = shares[0]
    #expect(lifetime.isLifetimeExpiration)
    #expect(!lifetime.isExpired)
    #expect(lifetime.expirationStatus == .valid)
    AppLocalization.withLanguage("zh-Hans") {
      #expect(lifetime.expirationSummary == "长期有效")
    }
    AppLocalization.withLanguage("en") {
      #expect(lifetime.expirationSummary == "Lifetime")
    }

    let lifetimeDraft = ShareDraft(share: lifetime)
    #expect(lifetimeDraft.expirationMode == .duration)
    #expect(lifetimeDraft.expiresUnit == .lifetime)
    #expect(lifetimeDraft.isLifetimeExpiration)
    #expect(lifetimeDraft.isValid)
    #expect(lifetimeDraft.expiresIn == nil)

    // 历史无 mode/exp 分享平滑映射为 duration + lifetime，避免编辑保存丢体验
    let legacy = shares[1]
    #expect(!legacy.isLifetimeExpiration)
    #expect(!legacy.isExpired)
    #expect(legacy.effectiveExpirationMode == .forever)
    let legacyDraft = ShareDraft(share: legacy)
    #expect(legacyDraft.expirationMode == .duration)
    #expect(legacyDraft.expiresUnit == .lifetime)
    #expect(legacyDraft.isLifetimeExpiration)
    #expect(legacyDraft.isValid)

    // 未来未知 expiresUnit 容错解码，不导致 GET /api/tokens 列表整体崩溃
    let future = shares[2]
    #expect(future.expiresUnit == .unknown("decade"))
    #expect(!future.isLifetimeExpiration)
    let futureDraft = ShareDraft(share: future)
    #expect(futureDraft.expirationMode == .duration)
    #expect(futureDraft.expiresUnit == .year)
    #expect(futureDraft.expiresValue == "10")
  }

  @Test
  func 毫秒时间戳次数进度和未知类型可稳定解码() throws {
    let data = Data(
      """
      [
        {
          "type":"sub",
          "name":"A",
          "token":"COUNT",
          "mode":"count",
          "count":20,
          "usedCount":3,
          "createdAt":1710000000000
        },
        {
          "type":"future",
          "name":"B",
          "token":"UNKNOWN",
          "mode":"future-expiration"
        }
      ]
      """.utf8
    )

    let shares = try JSONDecoder().decode([ShareRecord].self, from: data)

    #expect(shares[0].createdDate == Date(timeIntervalSince1970: 1_710_000_000))
    AppLocalization.withLanguage("zh-Hans") {
      #expect(shares[0].expirationSummary == "已使用 3 / 20 次")
    }
    #expect(shares[1].type == .unknown("future"))
    #expect(shares[1].effectiveExpirationMode == .unknown("future-expiration"))
  }

  @Test
  func 公开地址会编码来源名称和Token() throws {
    let share = ShareRecord(
      type: .file,
      name: "规则 文件/中文",
      token: "a+b&c"
    )
    let baseURL = try #require(URL(string: "https://example.com/prefix"))
    let url = try #require(share.publicURL(baseURL: baseURL))
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

    #expect(url.path == "/prefix/share/file/规则 文件/中文")
    #expect(components.queryItems == [URLQueryItem(name: "token", value: "a+b&c")])
  }

  @Test
  func 分享CRUD排序和删除查询使用正确契约() async throws {
    let client = ShareContractClient(
      responses: [
        #"{"status":"success","data":[]}"#,
        #"{"status":"success","data":{"token":"NEW"}}"#,
        #"{"status":"success"}"#,
        #"{"status":"success","data":[]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let service = ShareService(client: client)
    var draft = ShareDraft()
    draft.sourceName = "A"

    _ = try await service.list(type: .subscription, name: "A", baseURL: baseURL)
    _ = try await service.create(draft, baseURL: baseURL)
    try await service.delete(
      token: "TOKEN",
      type: .subscription,
      name: "A",
      mode: .archive,
      baseURL: baseURL
    )
    _ = try await service.sort(ids: ["sub-A-TOKEN"], baseURL: baseURL)

    #expect(
      await client.paths()
        == [
          ["api", "tokens"],
          ["api", "token"],
          ["api", "token", "TOKEN"],
          ["api", "sort", "tokens"],
        ]
    )
    #expect(await client.methods() == [.get, .post, .delete, .post])
    #expect(
      await client.queries()[0]
        == [
          URLQueryItem(name: "type", value: "sub"),
          URLQueryItem(name: "name", value: "A"),
        ]
    )
    #expect(
      await client.queries()[2]
        == [
          URLQueryItem(name: "type", value: "sub"),
          URLQueryItem(name: "name", value: "A"),
          URLQueryItem(name: "mode", value: "archive"),
        ]
    )
  }

  @Test @MainActor
  func 编辑时旧Token删除成功但新建失败会保留明确状态() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let client = ShareReplacementFailureClient()
      let baseURL = try #require(URL(string: "https://example.com"))
      let store = SharesStore()
      store.configure(
        client: client,
        baseURL: baseURL
      )
      await store.load(force: true)
      let draft = try store.draft(
        for: .edit(type: .subscription, name: "A", token: "OLD")
      )

      let result = await store.save(draft)

      #expect(result == nil)
      guard case .failed(let message) = store.writeState else {
        Issue.record("新分享创建失败后应进入失败状态")
        return
      }
      #expect(message.contains("旧分享已删除"))
      #expect(message.contains("保留当前页面并重试"))
    }
  }

  private func encodedObject(_ draft: ShareDraft) throws -> [String: Any] {
    let data = try JSONEncoder().encode(ShareCreateRequest(draft: draft))
    return try #require(
      JSONSerialization.jsonObject(with: data) as? [String: Any]
    )
  }
}

private actor ShareContractClient: APIClient {
  private var responseData: [Data]
  private var recordedPaths: [[String]] = []
  private var recordedMethods: [HTTPMethod] = []
  private var recordedQueries: [[URLQueryItem]] = []

  init(responses: [String]) {
    responseData = responses.map { Data($0.utf8) }
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    recordedPaths.append(endpoint.pathSegments)
    recordedMethods.append(endpoint.method)
    recordedQueries.append(endpoint.queryItems)
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    return try endpoint.decode(responseData.removeFirst(), response)
  }

  func paths() -> [[String]] { recordedPaths }
  func methods() -> [HTTPMethod] { recordedMethods }
  func queries() -> [[URLQueryItem]] { recordedQueries }
}

private actor ShareReplacementFailureClient: APIClient {
  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    let path = endpoint.pathSegments
    if path == ["api", "token"], endpoint.method == .post {
      throw NetworkError.business(
        APIErrorBody(code: "CREATE_FAILED", type: nil, message: "创建失败", details: nil)
      )
    }

    let json: String
    if path == ["api", "tokens"] {
      json =
        #"{"status":"success","data":[{"type":"sub","name":"A","token":"OLD"}]}"#
    } else if path == ["api", "token", "OLD"] {
      json = #"{"status":"success"}"#
    } else {
      json = #"{"status":"success","data":[]}"#
    }
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    return try endpoint.decode(Data(json.utf8), response)
  }
}
