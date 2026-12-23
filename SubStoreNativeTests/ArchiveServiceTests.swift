import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct ArchiveServiceTests {
  @Test
  func 归档毫秒时间戳和未知类型可稳定解码() throws {
    let entry = try JSONDecoder().decode(
      ArchiveEntry.self,
      from: Data(
        """
        {
          "id":"A",
          "archivedAt":1710000000000,
          "itemType":"future",
          "name":"旧资源",
          "snapshot":{}
        }
        """.utf8
      )
    )

    #expect(entry.archivedDate == Date(timeIntervalSince1970: 1_710_000_000))
    #expect(entry.itemType == .unknown("future"))
    #expect(entry.displayTitle == "旧资源")
  }

  @Test
  func 归档列表详情恢复删除与排序路径完整() async throws {
    let entry =
      #"{"id":"A","archivedAt":1710000000000,"itemType":"sub","name":"旧资源","snapshot":{}}"#
    let client = ArchiveContractClient(
      responses: [
        #"{"status":"success","data":[]}"#,
        #"{"status":"success","data":\#(entry)}"#,
        #"{"status":"success","data":{"name":"旧资源"}}"#,
        #"{"status":"success","data":\#(entry)}"#,
        #"{"status":"success","data":[]}"#,
      ]
    )
    let baseURL = try #require(URL(string: "https://example.com"))
    let service = ArchiveService(client: client)

    _ = try await service.list(baseURL: baseURL)
    _ = try await service.detail(id: "A", baseURL: baseURL)
    _ = try await service.restore(id: "A", baseURL: baseURL)
    _ = try await service.delete(id: "A", baseURL: baseURL)
    _ = try await service.sort(ids: ["A"], baseURL: baseURL)

    #expect(
      await client.paths()
        == [
          ["api", "archives"],
          ["api", "archives", "A"],
          ["api", "archives", "A", "restore"],
          ["api", "archives", "A"],
          ["api", "sort", "archives"],
        ]
    )
    #expect(await client.methods() == [.get, .get, .post, .delete, .post])
  }

  @Test @MainActor
  func 同名冲突恢复失败时归档条目保留() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let baseURL = try #require(URL(string: "https://example.com"))
      let store = ArchivesStore()
      store.configure(
        client: ArchiveRestoreConflictClient(),
        baseURL: baseURL
      )
      await store.load(force: true)
      let entry = try #require(store.entries.first)

      let restored = await store.restore(entry)

      #expect(!restored)
      #expect(store.entries == [entry])
      guard case .failed(let message) = store.writeState else {
        Issue.record("恢复冲突后应进入失败状态")
        return
      }
      #expect(message.contains("归档条目已保留"))
    }
  }

  @Test @MainActor
  func 归档多选支持按分组全选与批量恢复删除() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let baseURL = try #require(URL(string: "https://example.com"))
      let client = InMemoryArchiveStoreClient()
      let store = ArchivesStore()
      store.configure(client: client, baseURL: baseURL)
      await store.load(force: true)

      store.isSelectionMode = true
      store.toggleSelectAll(for: .subscription)
      #expect(store.isAllSelected(for: .subscription))
      #expect(!store.isAllSelected(for: .file))
      #expect(store.selectedIDs == ["sub-1", "sub-2"])

      let restoredTypes = await store.restoreSelected()
      #expect(restoredTypes == [.subscription, .subscription])
      #expect(!store.isSelectionMode)
      #expect(store.entries.map(\.id) == ["file-1"])
      #expect(store.writeState == .succeeded("已恢复 2 项归档"))

      store.isSelectionMode = true
      store.toggleSelectAll()
      #expect(store.isAllFilteredSelected)
      await store.deleteSelected()
      #expect(store.entries.isEmpty)
      #expect(store.writeState == .succeeded("已永久删除 1 项归档"))
      #expect(store.batchProgress == nil)
    }
  }

  @Test @MainActor
  func 归档顶部分类切换会联动下方类型与标签筛选并重置子筛选() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let client = InMemoryArchiveCategoryClient()
    let store = ArchivesStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)

    #expect(store.entries.count == 5)
    #expect(store.selectedCategory == .all)

    // 切到订阅分类：仅展示单条与组合订阅及订阅专属标签
    store.selectedCategory = .subscriptions
    #expect(store.categoryEntries.count == 2)
    #expect(store.tags == ["机场"])
    #expect(store.hasSingleSubscriptionsInCategory)
    #expect(store.hasCollectionSubscriptionsInCategory)

    store.listFilter = .collectionSubscription
    #expect(store.filteredEntries.map(\.id) == ["col-1"])

    // 切到文件分类：自动重置子筛选，并仅展示文件标签与 Mihomo/普通子筛选
    store.selectedCategory = .files
    #expect(store.listFilter == .all)
    #expect(store.categoryEntries.count == 2)
    #expect(store.tags == ["规则"])
    #expect(store.hasRegularFilesInCategory)
    #expect(store.hasMihomoFilesInCategory)

    store.listFilter = .mihomoFile
    #expect(store.filteredEntries.map(\.id) == ["file-mihomo"])

    // 切到分享分类
    store.selectedCategory = .shares
    #expect(store.listFilter == .all)
    #expect(store.filteredEntries.map(\.id) == ["share-1"])

    // 验证批量进度比例边界
    let half = BatchOperationProgress(
      actionTitle: "正在归档…",
      completed: 3,
      total: 6,
      currentItemName: "Sub-A",
      style: .primary
    )
    #expect(half.fraction == 0.5)
    let empty = BatchOperationProgress(
      actionTitle: "正在归档…",
      completed: 0,
      total: 0,
      currentItemName: nil,
      style: .danger
    )
    #expect(empty.fraction == 0)
  }
}

private actor InMemoryArchiveCategoryClient: APIClient {
  private let entries: [ArchiveEntry] = [
    ArchiveEntry(
      id: "sub-1",
      archivedAt: 1_710_000_000_000,
      itemType: .subscription,
      shareType: nil,
      name: "Sub-A",
      displayName: nil,
      remark: nil,
      tag: ["机场"],
      snapshot: nil
    ),
    ArchiveEntry(
      id: "col-1",
      archivedAt: 1_710_000_001_000,
      itemType: .collection,
      shareType: nil,
      name: "Col-A",
      displayName: nil,
      remark: nil,
      tag: nil,
      snapshot: nil
    ),
    ArchiveEntry(
      id: "file-regular",
      archivedAt: 1_710_000_002_000,
      itemType: .file,
      shareType: nil,
      name: "rules.yaml",
      displayName: nil,
      remark: nil,
      tag: ["规则"],
      snapshot: .object(["type": .string("file")])
    ),
    ArchiveEntry(
      id: "file-mihomo",
      archivedAt: 1_710_000_003_000,
      itemType: .file,
      shareType: nil,
      name: "mihomo.yaml",
      displayName: nil,
      remark: nil,
      tag: nil,
      snapshot: .object(["type": .string("mihomoProfile")])
    ),
    ArchiveEntry(
      id: "share-1",
      archivedAt: 1_710_000_004_000,
      itemType: .share,
      shareType: .subscription,
      name: "Sub-A",
      displayName: "公开分享",
      remark: nil,
      tag: ["分享标签"],
      snapshot: nil
    ),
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
    let data = try JSONEncoder().encode(ArchiveListEnvelope(status: "success", data: entries))
    return try endpoint.decode(data, response)
  }
}

private actor InMemoryArchiveStoreClient: APIClient {
  private var entries: [ArchiveEntry] = [
    ArchiveEntry(
      id: "sub-1",
      archivedAt: 1_710_000_000_000,
      itemType: .subscription,
      shareType: nil,
      name: "Sub-A",
      displayName: nil,
      remark: nil,
      tag: nil,
      snapshot: nil
    ),
    ArchiveEntry(
      id: "sub-2",
      archivedAt: 1_710_000_001_000,
      itemType: .subscription,
      shareType: nil,
      name: "Sub-B",
      displayName: nil,
      remark: nil,
      tag: nil,
      snapshot: nil
    ),
    ArchiveEntry(
      id: "file-1",
      archivedAt: 1_710_000_002_000,
      itemType: .file,
      shareType: nil,
      name: "rules.yaml",
      displayName: nil,
      remark: nil,
      tag: nil,
      snapshot: nil
    ),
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
    case (.get, ["api", "archives"]):
      let data = try encoder.encode(ArchiveListEnvelope(status: "success", data: entries))
      return try endpoint.decode(data, response)
    case (.post, let segments)
      where segments.count == 4 && segments[0] == "api" && segments[1] == "archives"
        && segments[3] == "restore":
      let id = segments[2]
      entries.removeAll { $0.id == id }
      return try endpoint.decode(Data(#"{"status":"success","data":{}}"#.utf8), response)
    case (.delete, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "archives":
      let id = segments[2]
      let removed = entries.first { $0.id == id }
      entries.removeAll { $0.id == id }
      if let removed {
        let data = try encoder.encode(ArchiveSingleEnvelope(status: "success", data: removed))
        return try endpoint.decode(data, response)
      }
      return try endpoint.decode(Data(#"{"status":"success","data":{}}"#.utf8), response)
    default:
      return try endpoint.decode(Data(#"{"status":"success","data":[]}"#.utf8), response)
    }
  }
}

private struct ArchiveListEnvelope: Encodable {
  let status: String
  let data: [ArchiveEntry]
}

private struct ArchiveSingleEnvelope: Encodable {
  let status: String
  let data: ArchiveEntry
}

private actor ArchiveContractClient: APIClient {
  private var responseData: [Data]
  private var recordedPaths: [[String]] = []
  private var recordedMethods: [HTTPMethod] = []

  init(responses: [String]) {
    responseData = responses.map { Data($0.utf8) }
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    recordedPaths.append(endpoint.pathSegments)
    recordedMethods.append(endpoint.method)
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
}

private actor ArchiveRestoreConflictClient: APIClient {
  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    if endpoint.pathSegments == ["api", "archives", "A", "restore"] {
      throw NetworkError.business(
        APIErrorBody(
          code: "DUPLICATE_NAME",
          type: nil,
          message: "同名资源已存在",
          details: nil
        )
      )
    }
    let json =
      """
      {
        "status":"success",
        "data":[{
          "id":"A",
          "archivedAt":1710000000000,
          "itemType":"sub",
          "name":"旧资源",
          "snapshot":{}
        }]
      }
      """
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    return try endpoint.decode(Data(json.utf8), response)
  }
}
