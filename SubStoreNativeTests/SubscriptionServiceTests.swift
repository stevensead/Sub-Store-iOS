import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct SubscriptionServiceTests {
  @Test
  @MainActor
  func 下载链接和连接上下文状态隔离完整() async throws {
    let client = ContractAPIClient(
      responsesByPath: [
        "api/subs": """
        {"status":"success","data":[
          {"name":"Sub-1","source":"local","content":"ss://a","process":[]},
          {"name":"Sub-2","source":"local","content":"ss://b","process":[]},
          {"name":"Sub-3","source":"local","content":"ss://c","process":[]}
        ]}
        """,
        "api/collections": #"{"status":"success","data":[]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com/prefix"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)
    #expect(store.subscriptions.count == 3)
    #expect(
      store.downloadURL(kind: .collection, name: "日常 使用")?.absoluteString
        == "https://example.com/prefix/download/collection/%E6%97%A5%E5%B8%B8%20%E4%BD%BF%E7%94%A8"
    )

    store.configure(client: URLSessionAPIClient(), baseURL: baseURL)

    #expect(store.subscriptions.isEmpty)
    #expect(store.collections.isEmpty)
    #expect(store.flowStates.isEmpty)
    #expect(store.loadState == .idle)
  }

  @Test
  @MainActor
  func 列表搜索覆盖名称显示名称和备注() async throws {
    let client = ContractAPIClient(
      responsesByPath: [
        "api/subs": """
        {"status":"success","data":[
          {
            "name":"原始名称",
            "displayName":"显示名称",
            "remark":"仅在备注中的关键字",
            "source":"local",
            "content":"ss://test",
            "process":[]
          }
        ]}
        """,
        "api/collections": #"{"status":"success","data":[]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)

    for keyword in ["原始名称", "显示名称", "关键字"] {
      store.searchText = keyword
      #expect(store.filteredSubscriptions.map(\.name) == ["原始名称"])
    }
  }

  @Test
  @MainActor
  func 编辑校验定位名称链接和重复资源() async throws {
    var draft = SubscriptionDraft(kind: .subscription)
    #expect(draft.validationIssue == .emptyName)

    draft.name = "UNTITLED"
    #expect(draft.validationIssue == .invalidName)

    draft.name = "新订阅"
    #expect(draft.validationIssue == .emptyRemoteURL)

    draft.url = "ftp://example.com/sub"
    #expect(draft.validationIssue == .invalidRemoteURL)

    draft.url = "https://example.com/a\n/api/file/local"
    #expect(draft.validationIssue == nil)

    let client = ContractAPIClient(
      responsesByPath: [
        "api/subs": """
        {"status":"success","data":[
          {"name":"已存在订阅","source":"local","content":"ss://a","process":[]}
        ]}
        """,
        "api/collections": #"{"status":"success","data":[]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)
    draft.name = try #require(store.subscriptions.first?.name)
    #expect(store.validationIssue(for: draft) == .duplicateName)
  }

  @Test
  func 单条与组合订阅列表可以解码() async throws {
    let client = ContractAPIClient(
      responses: [
        """
        {"status":"success","data":[
          {"name":"机场 A","source":"remote","url":"https://example.com","tag":["HK"],"process":[]}
        ]}
        """,
        """
        {"status":"success","data":[
          {"name":"组合 A","subscriptions":["机场 A"],"process":[]}
        ]}
        """,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com/prefix"))

    let subscriptions = try await SubscriptionService(client: client).list(baseURL: baseURL)
    let collections = try await CollectionService(client: client).list(baseURL: baseURL)

    #expect(subscriptions.map(\.name) == ["机场 A"])
    #expect(collections.first?.subscriptions == ["机场 A"])
    #expect(await client.recordedPaths() == [["api", "subs"], ["api", "collections"]])
  }

  @Test
  func 无流量信息不会导致列表失败() async throws {
    let client = ContractAPIClient(
      responses: [
        """
        {
          "status":"failed",
          "error":{
            "code":"NO_FLOW_INFO",
            "type":"FlowError",
            "message":"无流量信息"
          }
        }
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))

    let flow = try await SubscriptionService(client: client).flow(
      name: "机场/特殊 名称",
      baseURL: baseURL
    )

    #expect(flow == nil)
    #expect(
      await client.recordedPaths() == [["api", "sub", "flow", "机场/特殊 名称"]]
    )
  }

  @Test
  func 流量时间戳按毫秒解析() async throws {
    let client = ContractAPIClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "planName":"套餐",
            "expires":1710000000000,
            "total":107374182400,
            "usage":{"upload":1024,"download":2048}
          }
        }
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))

    let flow = try #require(
      try await SubscriptionService(client: client).flow(name: "A", baseURL: baseURL)
    )

    #expect(flow.expires == 1_710_000_000_000)
    #expect(flow.fractionUsed != nil)
  }

  @Test
  func 删除允许成功响应不携带data() async throws {
    let client = ContractAPIClient(
      responses: [#"{"status":"success"}"#]
    )
    let baseURL = try #require(URL(string: "https://example.com"))

    try await SubscriptionService(client: client).delete(
      name: "A",
      mode: .archive,
      baseURL: baseURL
    )

    #expect(await client.recordedMethods() == [.delete])
    #expect(await client.recordedQueries().first == [URLQueryItem(name: "mode", value: "archive")])
  }

  @Test
  func 排序使用专用接口和名称数组() async throws {
    let client = ContractAPIClient(
      responses: [
        """
        {"status":"success","data":[
          {"name":"B","source":"local","content":"","process":[]},
          {"name":"A","source":"local","content":"","process":[]}
        ]}
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))

    _ = try await SubscriptionService(client: client).sort(
      names: ["B", "A"],
      baseURL: baseURL
    )

    #expect(await client.recordedPaths() == [["api", "sort", "subs"]])
    #expect(await client.recordedBodies().first == Data(#"["B","A"]"#.utf8))
  }

  @Test
  func patch保留操作链动态字段且可以清空公钥() throws {
    var draft = SubscriptionDraft(kind: .subscription)
    draft.originalName = "原名称"
    draft.name = "新名称"
    draft.url = "https://example.com"
    draft.agePublicKey = ""
    draft.processes = [
      SubscriptionProcess(
        type: "Future Operator",
        id: "future",
        args: .object(["unknown": .array([.number(1), .bool(true)])])
      )
    ]

    let data = try JSONEncoder().encode(SubscriptionPatchRequest(draft: draft))
    let object = try #require(
      JSONSerialization.jsonObject(with: data) as? [String: Any]
    )

    #expect(object["name"] as? String == "新名称")
    #expect(object.keys.contains("age-public-key"))
    #expect(object["age-public-key"] is NSNull)
    let processes = try #require(object["process"] as? [[String: Any]])
    #expect(processes.count == 2)
    #expect(processes.last?["type"] as? String == "Future Operator")
  }

  @Test
  func 全部处理器默认参数可以无损往返() throws {
    #expect(ProcessDefinition.all.count == 14)

    for definition in ProcessDefinition.all {
      let original = definition.makeProcess()
      let data = try JSONEncoder().encode(original)
      let decoded = try JSONDecoder().decode(SubscriptionProcess.self, from: data)

      #expect(decoded.type == definition.type)
      #expect(decoded.args == definition.defaultArguments)
    }
  }

  @Test
  func 即时预览使用动态节点结果() async throws {
    let client = ContractAPIClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "original":[{"name":"A","type":"ss","future":true}],
            "processed":[{"name":"🇭🇰 A","type":"ss","future":{"x":1}}]
          }
        }
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    var draft = SubscriptionDraft(kind: .subscription)
    draft.name = "A"
    draft.url = "https://example.com/sub"

    let result = try await SubscriptionService(client: client).preview(
      draft,
      baseURL: baseURL
    )

    #expect(await client.recordedPaths() == [["api", "preview", "sub"]])
    guard case .array(let nodes) = result.processed else {
      Issue.record("处理后结果应为动态节点数组")
      return
    }
    #expect(nodes.count == 1)
  }

  @Test
  func 对比表按ID配对并区分保留与过滤节点() {
    let original: JSONValue = .array([
      .object(["id": .string("A"), "name": .string("原 A")]),
      .object(["id": .string("B"), "name": .string("已过滤 B")]),
      .object(["id": .string("C"), "name": .string("原 C")]),
    ])
    let processed: JSONValue = .array([
      .object([
        "id": .string("C"),
        "name": .string("处理 C"),
        "addresses": .array([.string("1.1.1.1"), .string("2.2.2.2")]),
        "local-port": .number(443),
        "fast-open": .bool(true),
      ]),
      .object(["id": .string("A"), "name": .string("处理 A")]),
      .object(["id": .string("D"), "name": .string("新增 D")]),
    ])

    let comparison = PreviewNodeComparison(
      result: SubscriptionPreviewResult(original: original, processed: processed)
    )

    #expect(comparison.pairs.count == 3)
    let filteredNames = comparison.filteredOriginal.map {
      PreviewNodeComparison.name(of: $0.value)
    }
    #expect(filteredNames == ["已过滤 B"])
    #expect(comparison.pairs[0].original.map(PreviewNodeComparison.name(of:)) == "原 C")
    #expect(comparison.pairs[2].original == nil)
    let firstEndpoint = PreviewNodeComparison.endpoint(of: comparison.pairs[0].processed)
    #expect(firstEndpoint == "1.1.1.1,2.2.2.2:443")
    #expect(PreviewNodeComparison.flag(["tfo", "fast-open"], in: comparison.pairs[0].processed))
    #expect(comparison.remainSummary == "3 / 4")
    #expect(comparison.filteredSummary == "1 / 4")
  }

  @Test
  func 节点信息保留后端扩展字段() async throws {
    let zhClient = ContractAPIClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "shareUrl":"ss://example",
            "info":{"country":"中国","hosting":false,"future":{"score":9}}
          }
        }
        """
      ]
    )
    let enClient = ContractAPIClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "shareUrl":"ss://example",
            "info":{"country":"China","hosting":false,"future":{"score":9}}
          }
        }
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let node: JSONValue = .object([
      "name": .string("A"),
      "server": .string("1.2.3.4"),
    ])

    let zhResult = try await AppLocalization.withLanguage("zh-Hans") {
      try await SubscriptionService(client: zhClient).nodeInfo(
        node,
        baseURL: baseURL
      )
    }
    let enResult = try await AppLocalization.withLanguage("en") {
      try await SubscriptionService(client: enClient).nodeInfo(
        node,
        baseURL: baseURL
      )
    }

    #expect(zhResult.shareURL == "ss://example")
    #expect(enResult.shareURL == "ss://example")
    #expect(await zhClient.recordedPaths() == [["api", "utils", "node-info"]])
    #expect(
      await zhClient.recordedQueries().first
        == [URLQueryItem(name: "lang", value: "zh-CN")]
    )
    #expect(await enClient.recordedPaths() == [["api", "utils", "node-info"]])
    #expect(
      await enClient.recordedQueries().first
        == [URLQueryItem(name: "lang", value: "en")]
    )
  }

  @Test
  func 单条与组合订阅完整读写noFlow和noCache字段() throws {
    let subJSON = Data(
      """
      {
        "name":"RemoteNoFlow",
        "source":"remote",
        "url":"https://example.com/sub",
        "noFlow":true,
        "noCache":true,
        "process":[]
      }
      """.utf8
    )
    let sub = try JSONDecoder().decode(Subscription.self, from: subJSON)
    #expect(sub.noFlow == true)
    #expect(sub.noCache == true)
    #expect(!sub.supportsRemoteFlowQuery)

    let subDraft = SubscriptionDraft(subscription: sub)
    #expect(subDraft.noFlow)
    #expect(subDraft.noCache)

    let createData = try JSONEncoder().encode(SubscriptionCreateRequest(draft: subDraft))
    let createObj = try #require(JSONSerialization.jsonObject(with: createData) as? [String: Any])
    #expect(createObj["noFlow"] as? Bool == true)
    #expect(createObj["noCache"] as? Bool == true)

    let patchData = try JSONEncoder().encode(SubscriptionPatchRequest(draft: subDraft))
    let patchObj = try #require(JSONSerialization.jsonObject(with: patchData) as? [String: Any])
    #expect(patchObj["noFlow"] as? Bool == true)
    #expect(patchObj["noCache"] as? Bool == true)

    let colJSON = Data(
      """
      {
        "name":"ColNoFlow",
        "subscriptions":["RemoteNoFlow"],
        "noFlow":true,
        "process":[]
      }
      """.utf8
    )
    let col = try JSONDecoder().decode(Collection.self, from: colJSON)
    #expect(col.noFlow == true)

    let colDraft = SubscriptionDraft(collection: col)
    #expect(colDraft.noFlow)

    let colCreateData = try JSONEncoder().encode(CollectionCreateRequest(draft: colDraft))
    let colCreateObj = try #require(
      JSONSerialization.jsonObject(with: colCreateData) as? [String: Any]
    )
    #expect(colCreateObj["noFlow"] as? Bool == true)

    let colPatchData = try JSONEncoder().encode(CollectionPatchRequest(draft: colDraft))
    let colPatchObj = try #require(
      JSONSerialization.jsonObject(with: colPatchData) as? [String: Any]
    )
    #expect(colPatchObj["noFlow"] as? Bool == true)
  }

  @Test
  @MainActor
  func 流量调度跳过noFlow订阅并支持本地合并远程订阅() async throws {
    let client = ContractAPIClient(
      responsesByPath: [
        "api/subs": """
        {"status":"success","data":[
          {"name":"RemoteNormal","source":"remote","url":"https://example.com/1","process":[]},
          {"name":"RemoteNoFlow","source":"remote","url":"https://example.com/2","noFlow":true,"process":[]},
          {"name":"LocalPure","source":"local","content":"ss://a","process":[]},
          {"name":"LocalMerge","source":"local","mergeSources":"remoteFirst","url":"https://example.com/3","process":[]},
          {"name":"LocalMergeNoFlow","source":"local","mergeSources":"localFirst","url":"https://example.com/4","noFlow":true,"process":[]}
        ]}
        """,
        "api/collections": #"{"status":"success","data":[]}"#,
        "api/sub/flow/RemoteNormal": """
        {"status":"success","data":{"total":1000,"usage":{"upload":10,"download":20}}}
        """,
        "api/sub/flow/LocalMerge": """
        {"status":"success","data":{"total":2000,"usage":{"upload":30,"download":40}}}
        """,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)

    await store.load(force: true)
    // 等待异步流量泵执行完毕
    try await Task.sleep(for: .milliseconds(120))

    store.requestFlowIfNeeded(for: "RemoteNoFlow", force: true)
    store.requestFlowIfNeeded(for: "LocalMergeNoFlow", force: true)
    store.requestFlowIfNeeded(for: "LocalPure", force: true)
    await store.refreshFlow(name: "RemoteNoFlow")
    store.refreshAllFlows()
    try await Task.sleep(for: .milliseconds(120))

    let flowPaths = (await client.recordedPaths()).filter { $0.prefix(3) == ["api", "sub", "flow"] }
    let queriedNames = Set(flowPaths.compactMap(\.last))

    #expect(queriedNames == ["RemoteNormal", "LocalMerge"])
    #expect(!queriedNames.contains("RemoteNoFlow"))
    #expect(!queriedNames.contains("LocalMergeNoFlow"))
    #expect(!queriedNames.contains("LocalPure"))
    #expect(store.flowStates["RemoteNoFlow"] == nil)
    #expect(store.flowStates["LocalMergeNoFlow"] == nil)
  }

  @Test
  @MainActor
  func 原始JSON导出使用规范化且已清洗的兜底文件名() async throws {
    let client = ContractAPIClient(
      responsesByPath: [
        "api/sub/香港:主线/1": #"{"name":"香港:主线/1"}"#,
        "api/collection/日常/组合": #"{"name":"日常/组合"}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)

    let subURL = try #require(
      await store.export(kind: .subscription, name: "香港:主线/1", processed: false)
    )
    let colURL = try #require(
      await store.export(kind: .collection, name: "日常/组合", processed: false)
    )

    #expect(subURL.lastPathComponent == "sub-store_sub_香港-主线-1.json")
    #expect(colURL.lastPathComponent == "sub-store_collection_日常-组合.json")
  }
}

private actor ContractAPIClient: APIClient {
  private var responses: [Data]
  private let responsesByPath: [String: Data]
  private var paths: [[String]] = []
  private var methods: [HTTPMethod] = []
  private var queries: [[URLQueryItem]] = []
  private var bodies: [Data?] = []

  init(responses: [String]) {
    self.responses = responses.map { Data($0.utf8) }
    responsesByPath = [:]
  }

  init(responsesByPath: [String: String]) {
    responses = []
    self.responsesByPath = responsesByPath.mapValues { Data($0.utf8) }
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    paths.append(endpoint.pathSegments)
    methods.append(endpoint.method)
    queries.append(endpoint.queryItems)
    bodies.append(endpoint.body)
    let path = endpoint.pathSegments.joined(separator: "/")
    let data = responsesByPath[path] ?? responses.removeFirst()
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    return try endpoint.decode(data, response)
  }

  func recordedPaths() -> [[String]] { paths }
  func recordedMethods() -> [HTTPMethod] { methods }
  func recordedQueries() -> [[URLQueryItem]] { queries }
  func recordedBodies() -> [Data?] { bodies }
}
