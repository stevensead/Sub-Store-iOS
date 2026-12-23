import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct ArtifactServiceTests {
  @Test
  func 未知平台和恢复产生的不完整条目仍可解码() throws {
    let data = Data(
      """
      [
        {
          "name":"future.yaml",
          "type":"future-source",
          "source":"future",
          "platform":"FutureOS"
        },
        {
          "name":"restored.json",
          "display-name":"远程恢复",
          "url":"https://example.com/restored.json"
        }
      ]
      """.utf8
    )

    let artifacts = try JSONDecoder().decode([Artifact].self, from: data)

    #expect(artifacts.count == 2)
    #expect(artifacts[0].type == .unknown("future-source"))
    #expect(artifacts[0].platform == .unknown("FutureOS"))
    #expect(artifacts[1].type == nil)
    #expect(artifacts[1].platform == nil)
    #expect(artifacts[1].displayTitle == "远程恢复")
  }

  @Test
  func 名称校验与后端规则一致() {
    var draft = ArtifactDraft()
    draft.source = "source"

    for validName in ["stash.yaml", "A_B-1.json", ".profile"] {
      draft.name = validName
      #expect(draft.isValid)
    }

    for invalidName in ["", "含中文.yaml", "a/b", "a b", ".sub-store-placeholder"] {
      draft.name = invalidName
      #expect(!draft.isValid)
    }
  }

  @Test
  func 创建更新和排序使用正确契约() async throws {
    let client = ArtifactContractClient(
      responses: [
        #"{"status":"success","data":{"name":"stash.yaml","type":"collection","source":"A","platform":"Stash"}}"#,
        #"{"status":"success","data":{"name":"stash.yaml","type":"collection","source":"B","platform":"Stash"}}"#,
        #"{"status":"success","data":[{"name":"stash.yaml","type":"collection","source":"B","platform":"Stash"}]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com/prefix"))
    let service = ArtifactService(client: client)
    var draft = ArtifactDraft()
    draft.name = "stash.yaml"
    draft.type = .collection
    draft.source = "A"
    draft.prettyYaml = true

    _ = try await service.create(draft, baseURL: baseURL)
    draft.originalName = "stash.yaml"
    draft.source = "B"
    _ = try await service.update(draft, baseURL: baseURL)
    _ = try await service.sort(names: ["stash.yaml"], baseURL: baseURL)

    #expect(
      await client.paths()
        == [
          ["api", "artifacts"],
          ["api", "artifact", "stash.yaml"],
          ["api", "sort", "artifacts"],
        ]
    )
    #expect(await client.methods() == [.post, .patch, .post])
    let createBody = try #require(await client.bodies().first ?? nil)
    let object = try #require(
      JSONSerialization.jsonObject(with: createBody) as? [String: Any]
    )
    #expect(object["type"] as? String == "collection")
    #expect(object["source"] as? String == "A")
    #expect(object["prettyYaml"] as? Bool == true)
  }

  @Test
  func 单项批量同步与Gist恢复使用长超时端点() async throws {
    let client = ArtifactContractClient(
      responses: [
        #"{"status":"success","data":{"name":"stash.yaml","type":"collection","source":"A","platform":"Stash","updated":1710000000000}}"#,
        #"{"status":"success"}"#,
        #"{"status":"success"}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let service = ArtifactService(client: client)

    let artifact = try await service.syncOne(name: "stash.yaml", baseURL: baseURL)
    try await service.syncAll(baseURL: baseURL)
    try await service.restore(baseURL: baseURL)

    #expect(artifact.updated == 1_710_000_000_000)
    #expect(
      await client.paths()
        == [
          ["api", "sync", "artifact", "stash.yaml"],
          ["api", "sync", "artifacts"],
          ["api", "artifacts", "restore"],
        ]
    )
    #expect(await client.timeouts() == [120, 180, 120])
  }

  @Test
  func 删除响应保留远程占位和失败状态() async throws {
    let client = ArtifactContractClient(
      responses: [
        """
        {
          "status":"success",
          "data":{
            "artifact":{
              "name":"stash.yaml",
              "type":"collection",
              "source":"A",
              "platform":"Stash"
            },
            "remote":{
              "attempted":true,
              "status":"placeholder_retained",
              "placeholderFilename":".sub-store-placeholder"
            }
          }
        }
        """
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))

    let result = try await ArtifactService(client: client).delete(
      name: "stash.yaml",
      mode: .permanent,
      baseURL: baseURL
    )

    #expect(result.remote.status == .placeholderRetained)
    #expect(result.remote.placeholderFilename == ".sub-store-placeholder")
    #expect(
      await client.queries().first
        == [URLQueryItem(name: "mode", value: "permanent")]
    )
  }

  @Test
  func 完全成功与部分失败同步可以稳定汇总() {
    let completed = ArtifactSyncSummary.completed(total: 3)
    #expect(completed.outcome == .succeeded)
    #expect(completed.succeeded == 3)

    let error = NetworkError.business(
      APIErrorBody(
        code: "FAILED_TO_SYNC_ARTIFACTS",
        type: "InternalServerError",
        message: "Failed to sync all artifacts",
        details: "Reason: 同步配置成功 2 个, 失败 1 个, 详情请查看日志"
      )
    )
    let partial = ArtifactSyncSummary.from(error: error, total: 3)

    #expect(partial.outcome == .partiallyFailed)
    #expect(partial.succeeded == 2)
    #expect(partial.failed == 1)
  }

  @Test @MainActor
  func 取消同步会进入已取消状态() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let baseURL = try #require(URL(string: "https://example.com"))
      let store = ArtifactsStore()
      store.configure(
        client: CancellableArtifactSyncClient(),
        baseURL: baseURL
      )
      await store.load(force: true)

      let task = Task { await store.syncAll() }
      try? await Task.sleep(for: .milliseconds(30))
      task.cancel()
      await task.value

      guard case .finished(let summary) = store.syncState else {
        Issue.record("同步应进入终态")
        return
      }
      #expect(summary.outcome == .canceled)
      #expect(summary.message == "同步已取消")
    }
  }

  @Test @MainActor
  func 同步多选支持全选与批量归档并退出多选() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let baseURL = try #require(URL(string: "https://example.com"))
      let client = InMemoryArtifactsAPIClient()
      let store = ArtifactsStore()
      store.configure(client: client, baseURL: baseURL)
      await store.load(force: true)

      #expect(store.artifacts.count == 2)
      store.isSelectionMode = true
      store.toggleSelectAll()
      #expect(store.isAllFilteredSelected)
      #expect(store.selectedCount == 2)

      store.toggleSelectAll()
      #expect(!store.isAllFilteredSelected)
      #expect(store.selectedCount == 0)

      let first = try #require(store.artifacts.first)
      store.toggleSelection(first)
      let archived = await store.deleteSelected(mode: .archive)

      #expect(archived == 1)
      #expect(!store.isSelectionMode)
      #expect(store.selectedCount == 0)
      #expect(store.artifacts.map(\.name) == ["clash.yaml"])
      #expect(store.writeState == .succeeded("已归档 1 项同步产物"))
    }
  }
}

private actor InMemoryArtifactsAPIClient: APIClient {
  private var artifacts: [Artifact] = [
    Artifact(name: "stash.yaml", type: .collection, source: "A", platform: .stash, sync: true),
    Artifact(name: "clash.yaml", type: .subscription, source: "B", platform: .clash, sync: false),
  ]

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    let encoder = JSONEncoder()
    switch (endpoint.method, endpoint.pathSegments) {
    case (.get, ["api", "artifacts"]):
      let data = try encoder.encode(ArtifactTestEnvelope(status: "success", data: artifacts))
      return try endpoint.decode(data, response)
    case (.delete, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "artifact":
      let name = segments[2]
      let removed = artifacts.first { $0.name == name } ?? Artifact(name: name)
      artifacts.removeAll { $0.name == name }
      let payload = ArtifactDeleteEnvelope(
        status: "success",
        data: ArtifactDeletePayload(
          artifact: removed,
          remote: ArtifactRemotePayload(attempted: false, status: "not_attempted")
        )
      )
      return try endpoint.decode(try encoder.encode(payload), response)
    default:
      return try endpoint.decode(Data(#"{"status":"success","data":[]}"#.utf8), response)
    }
  }
}

private struct ArtifactTestEnvelope<T: Encodable>: Encodable {
  let status: String
  let data: T
}

private struct ArtifactDeleteEnvelope: Encodable {
  let status: String
  let data: ArtifactDeletePayload
}

private struct ArtifactDeletePayload: Encodable {
  let artifact: Artifact
  let remote: ArtifactRemotePayload
}

private struct ArtifactRemotePayload: Encodable {
  let attempted: Bool
  let status: String
}

private actor CancellableArtifactSyncClient: APIClient {
  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    if endpoint.pathSegments == ["api", "sync", "artifacts"] {
      try await Task.sleep(for: .seconds(5))
    }
    let json: String
    switch endpoint.pathSegments {
    case ["api", "artifacts"]:
      json =
        #"{"status":"success","data":[{"name":"stash.yaml","type":"collection","source":"A","platform":"Stash","sync":true}]}"#
    default:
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

private actor ArtifactContractClient: APIClient {
  private var responseData: [Data]
  private var recordedPaths: [[String]] = []
  private var recordedMethods: [HTTPMethod] = []
  private var recordedQueries: [[URLQueryItem]] = []
  private var recordedBodies: [Data?] = []
  private var recordedTimeouts: [TimeInterval] = []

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
    recordedBodies.append(endpoint.body)
    recordedTimeouts.append(endpoint.timeout)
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
  func bodies() -> [Data?] { recordedBodies }
  func timeouts() -> [TimeInterval] { recordedTimeouts }
}
