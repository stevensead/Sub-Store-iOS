import Foundation
import Observation
import Testing

@testable import SubStoreNative

@MainActor
struct SubscriptionsPhase2Tests {
  @Test
  func 克隆名称防重名递增编号准确() {
    AppLocalization.withLanguage("zh-Hans") {
      let existing: Set<String> = ["机场A", "机场A 副本", "机场A 副本 2"]
      #expect(
        SubscriptionsStore.uniqueCloneName(for: "机场A", existingNames: existing) == "机场A 副本 3"
      )
      #expect(
        SubscriptionsStore.uniqueCloneName(for: "机场B", existingNames: existing) == "机场B 副本"
      )
    }
  }

  @Test
  func 克隆订阅与组合会自动避重并保留配置() async throws {
    try await AppLocalization.withLanguage("zh-Hans") {
      let baseURL = try #require(URL(string: "https://example.com"))
      let client = InMemorySubscriptionsAPIClient()
      let store = SubscriptionsStore()
      store.configure(client: client, baseURL: baseURL)
      await store.load(force: true)

      let sourceSub = try #require(store.subscriptions.first)
      let clonedSub1 = try #require(await store.cloneSubscription(sourceSub))
      let clonedSub2 = try #require(await store.cloneSubscription(sourceSub))
      #expect(clonedSub1.name == "\(sourceSub.name) 副本")
      #expect(clonedSub2.name == "\(sourceSub.name) 副本 2")
      #expect(clonedSub1.url == sourceSub.url)

      let sourceCol = try #require(store.collections.first)
      let clonedCol = try #require(await store.cloneCollection(sourceCol))
      #expect(clonedCol.name == "\(sourceCol.name) 副本")
      #expect(clonedCol.subscriptions == sourceCol.subscriptions)
    }
  }

  @Test
  func 归档后可通过撤销凭据一键恢复() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let client = InMemorySubscriptionsAPIClient()
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)

    let targetName = try #require(store.subscriptions.first?.name)
    let originalCount = store.subscriptions.count

    let token = try #require(
      await store.delete(kind: .subscription, name: targetName, mode: .archive)
    )
    #expect(store.subscriptions.count == originalCount - 1)
    #expect(!store.subscriptions.contains(where: { $0.name == targetName }))

    let restored = await store.restoreArchived(token)
    #expect(restored)
    #expect(store.subscriptions.count == originalCount)
    #expect(store.subscriptions.contains(where: { $0.name == targetName }))
  }

  @Test
  func ObservedByKey单Key流量更新不会触发其他Key观察回调() async throws {
    let baseURL = try #require(URL(string: "https://example.com"))
    let client = InMemorySubscriptionsAPIClient()
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)

    final class FlagBox: @unchecked Sendable {
      var value = false
    }
    let subA = FlagBox()
    let subB = FlagBox()

    withObservationTracking {
      _ = store.flowStates["Sub-A"]
    } onChange: {
      subA.value = true
    }

    withObservationTracking {
      _ = store.flowStates["Sub-B"]
    } onChange: {
      subB.value = true
    }

    store.flowStates["Sub-A"] = .loading

    #expect(subA.value)
    #expect(!subB.value)
  }

  @Test
  func 通知中心支持带撤销动作的底部Toast配置() throws {
    let center = AppNotificationCenter()
    var undoInvoked = false

    center.show(
      title: "已归档「Sub-A」",
      kind: .success,
      channel: "subscriptions.archive",
      actionTitle: "撤销"
    ) {
      undoInvoked = true
    }

    let current = try #require(center.current)
    #expect(current.actionTitle == "撤销")
    #expect(current.duration == 4.2)
    current.action?()
    #expect(undoInvoked)
  }

  @Test
  func 订阅多选支持全选取消全选与批量删除并退出多选() async throws {
    let client = InMemorySubscriptionsAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore()
    store.configure(client: client, baseURL: baseURL)
    await store.load(force: true)

    store.isSelectionMode = true
    #expect(store.selectedCount == 0)
    #expect(!store.isAllFilteredSelected)

    // 全选当前可见的单条与组合订阅
    store.toggleSelectAll()
    #expect(store.isAllFilteredSelected)
    #expect(store.selectedCount == 3)

    // 再次点击取消全选
    store.toggleSelectAll()
    #expect(!store.isAllFilteredSelected)
    #expect(store.selectedCount == 0)

    // 勾选 1 条单条订阅 + 1 条组合订阅后批量删除
    store.toggleSelection(.subscription("Sub-A"))
    store.toggleSelection(.collection("日常使用"))
    #expect(store.selectedCount == 2)

    await AppLocalization.withLanguage("zh-Hans") {
      let deleted = await store.deleteSelected(mode: .archive)
      #expect(deleted == 2)
      #expect(!store.isSelectionMode)
      #expect(store.selectedCount == 0)
      #expect(store.subscriptions.map(\.name) == ["Sub-B"])
      #expect(store.collections.isEmpty)
      #expect(store.writeState == .succeeded("已归档 2 项订阅"))
    }
  }
}

private actor InMemorySubscriptionsAPIClient: APIClient {
  private var subs: [Subscription] = [
    Subscription(
      name: "Sub-A",
      url: "https://example.com/sub-a",
      source: .remote,
      process: []
    ),
    Subscription(
      name: "Sub-B",
      url: "https://example.com/sub-b",
      source: .remote,
      process: []
    ),
  ]
  private var cols: [Collection] = [
    Collection(
      name: "日常使用",
      process: [],
      subscriptions: ["Sub-A", "Sub-B"]
    )
  ]
  private var archivedSubs: [(id: String, sub: Subscription)] = []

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
    let decoder = JSONDecoder()

    switch (endpoint.method, endpoint.pathSegments) {
    case (.get, ["api", "subs"]):
      let data = try encoder.encode(Envelope(status: "success", data: subs))
      return try endpoint.decode(data, response)
    case (.get, ["api", "collections"]):
      let data = try encoder.encode(Envelope(status: "success", data: cols))
      return try endpoint.decode(data, response)
    case (.post, ["api", "subs"]):
      let created = try decoder.decode(Subscription.self, from: endpoint.body ?? Data())
      subs.append(created)
      let data = try encoder.encode(Envelope(status: "success", data: created))
      return try endpoint.decode(data, response)
    case (.post, ["api", "collections"]):
      let created = try decoder.decode(Collection.self, from: endpoint.body ?? Data())
      cols.append(created)
      let data = try encoder.encode(Envelope(status: "success", data: created))
      return try endpoint.decode(data, response)
    case (.delete, let segments) where segments.count == 3 && segments[0] == "api" && segments[1] == "sub":
      let name = segments[2]
      if let idx = subs.firstIndex(where: { $0.name == name }) {
        let removed = subs.remove(at: idx)
        archivedSubs.append((id: "arc-\(name)", sub: removed))
      }
      return try endpoint.decode(Data(#"{"status":"success"}"#.utf8), response)
    case (.delete, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "collection":
      let name = segments[2]
      cols.removeAll { $0.name == name }
      return try endpoint.decode(Data(#"{"status":"success"}"#.utf8), response)
    case (.get, ["api", "archives"]):
      let entries = archivedSubs.map {
        ArchiveEntry(
          id: $0.id,
          archivedAt: 1_710_000_000_000,
          itemType: .subscription,
          shareType: nil,
          name: $0.sub.name,
          displayName: $0.sub.displayName,
          remark: $0.sub.remark,
          tag: $0.sub.tag,
          snapshot: nil
        )
      }
      let data = try encoder.encode(Envelope(status: "success", data: entries))
      return try endpoint.decode(data, response)
    case (.post, let segments)
      where segments.count == 4 && segments[0] == "api" && segments[1] == "archives"
        && segments[3] == "restore":
      let id = segments[2]
      if let idx = archivedSubs.firstIndex(where: { $0.id == id }) {
        let restored = archivedSubs.remove(at: idx)
        subs.append(restored.sub)
      }
      return try endpoint.decode(Data(#"{"status":"success","data":{}}"#.utf8), response)
    default:
      return try endpoint.decode(
        Data(#"{"status":"failed","error":{"code":"NO_FLOW_INFO","message":"no flow"}}"#.utf8),
        response
      )
    }
  }
}

private struct Envelope<T: Encodable>: Encodable {
  let status: String
  let data: T
}
