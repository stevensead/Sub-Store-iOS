import Foundation
import Testing

@testable import SubStoreNative

struct ResourceTagsTests {
  @Test
  func 标签文本会去空白去重并保留顺序() {
    #expect(ResourceTags.parse(" SO, Surge, SO, , iOS ") == ["SO", "Surge", "iOS"])
    #expect(ResourceTags.format([" SO ", "Surge", "SO", ""]) == "SO, Surge")
  }

  @Test
  func 标签建议会优先保留当前选择顺序() {
    #expect(
      ResourceTags.merged(
        ["Surge", "机场", "SO"],
        selected: ["SO", "iOS"]
      ) == ["SO", "iOS", "Surge", "机场"]
    )
  }

  @Test
  func orderedUniqueTags按首次出现顺序保序去重且过滤空字符串不做字母排序() {
    let result = orderedUniqueTags([
      ["Demo", "S2", ""],
      ["Surge", "   ", "S1", "Demo"],
      ["Flower", "S2"],
    ])
    #expect(result == ["Demo", "S2", "Surge", "S1", "Flower"])
  }

  @Test
  func 单标签校验与替换合并删除工具正确() {
    #expect(ResourceTags.normalizeSingle("  VIP  ") == "VIP")
    #expect(ResourceTags.normalizeSingle("   ") == nil)
    #expect(ResourceTags.normalizeSingle("a,b") == nil)
    #expect(ResourceTags.normalizeSingle(String(repeating: "x", count: 31)) == nil)
    #expect(ResourceTags.normalizeSingle(String(repeating: "x", count: 30))?.count == 30)

    #expect(ResourceTags.replacing("旧标签", with: "新标签", in: ["机场", "旧标签", "常用"]) == ["机场", "新标签", "常用"])
    // 合并到已存在的目标标签时自动去重且保留首次出现顺序
    #expect(ResourceTags.replacing("旧标签", with: "常用", in: ["机场", "旧标签", "常用"]) == ["机场", "常用"])
    #expect(ResourceTags.removing("旧标签", from: ["机场", "旧标签", "常用"]) == ["机场", "常用"])
    #expect(ResourceTags.adding("VIP", to: ["机场"]) == ["机场", "VIP"])
    #expect(ResourceTags.adding("机场", to: ["机场", "常用"]) == ["机场", "常用"])
  }

  @Test
  func orderedTags正确应用自定义排序并追加新增与预设标签() {
    let result = ResourceTags.orderedTags(
      discovered: ["A", "B", "C", "D"],
      customTags: ["预设1", "B"],
      customOrder: ["C", "不存在的旧标签", "A"]
    )
    #expect(result == ["C", "A", "B", "D", "预设1"])
  }

  @Test
  @MainActor
  func ResourceTagPreferencesStore按上下文与模块持久化排序与增删改() throws {
    let suiteName = "ResourceTagPreferencesStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.tags")
    let ctxA = "backend-A"
    let ctxB = "backend-B"

    store.saveOrder(["C", "A", "B"], for: .subscriptions, contextID: ctxA)
    store.addCustomTag("本地预设", for: .subscriptions, contextID: ctxA)

    #expect(
      store.orderedTags(for: .subscriptions, contextID: ctxA, discovered: ["A", "B", "C"])
        == ["C", "A", "B", "本地预设"]
    )
    #expect(
      store.hasCustomOrder(for: .subscriptions, contextID: ctxA, discovered: ["A", "B", "C"])
    )
    // 不同后端上下文与不同模块互不影响
    #expect(
      store.orderedTags(for: .subscriptions, contextID: ctxB, discovered: ["A", "B", "C"])
        == ["A", "B", "C"]
    )
    #expect(
      store.orderedTags(for: .files, contextID: ctxA, discovered: ["A", "B", "C"])
        == ["A", "B", "C"]
    )

    // 重命名保留槽位，并持久化到重新创建的仓库实例
    store.renameTag(from: "C", to: "核心", for: .subscriptions, contextID: ctxA)
    let reloaded = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.tags")
    #expect(
      reloaded.orderedTags(for: .subscriptions, contextID: ctxA, discovered: ["A", "B", "核心"])
        == ["核心", "A", "B", "本地预设"]
    )

    // 删除本地预设与恢复默认顺序
    reloaded.removeTag("本地预设", for: .subscriptions, contextID: ctxA)
    reloaded.resetOrder(for: .subscriptions, contextID: ctxA)
    #expect(
      reloaded.orderedTags(for: .subscriptions, contextID: ctxA, discovered: ["A", "B", "核心"])
        == ["A", "B", "核心"]
    )
    #expect(
      !reloaded.hasCustomOrder(for: .subscriptions, contextID: ctxA, discovered: ["A", "B", "核心"])
    )
  }

  @Test
  @MainActor
  func 订阅模块支持标签排序与全局增删改查并联动组合订阅关联标签() async throws {
    let suiteName = "SubTagsStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tagPrefs = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.sub.tags")
    let client = InMemoryTagManagementAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))
    let store = SubscriptionsStore(tagPreferences: tagPrefs)
    store.bindContext("ctx-1", client: client, baseURL: baseURL)
    await store.load(force: true)

    #expect(store.tags == ["机场", "备用", "合集"])

    // 1. 拖拽排序
    store.reorderTags(from: IndexSet(integer: 2), to: 0)
    #expect(store.tags == ["合集", "机场", "备用"])
    #expect(store.hasCustomTagOrder)

    // 2. 新建标签并关联单条订阅
    let createRes = await store.createTag(
      "高速",
      assigningTo: [SubscriptionsStore.subscriptionTagResourceID("Sub-2")]
    )
    #expect(createRes.isSuccess)
    #expect(createRes.succeededCount == 1)
    #expect(store.tags.contains("高速"))
    #expect(store.subscriptions.first(where: { $0.name == "Sub-2" })?.tag?.contains("高速") == true)

    // 3. 全局重命名标签：同时更新单条订阅 tag、组合订阅 subscriptionTags 与当前激活筛选器
    store.selectTagFilter("机场")
    let renameRes = await store.renameTag(from: "机场", to: "主力")
    #expect(renameRes.isSuccess)
    #expect(store.listFilter == .tag("主力"))
    #expect(store.tags == ["合集", "主力", "备用", "高速"])
    #expect(store.subscriptions.first(where: { $0.name == "Sub-1" })?.tag == ["主力"])
    #expect(store.collections.first(where: { $0.name == "Col-1" })?.subscriptionTags == ["主力"])

    // 4. 批量修改标签关联
    let assignRes = await store.updateTagAssignments(
      for: "高速",
      assignedResourceIDs: [
        SubscriptionsStore.subscriptionTagResourceID("Sub-1"),
        SubscriptionsStore.collectionTagResourceID("Col-1"),
      ]
    )
    #expect(assignRes.isSuccess)
    #expect(assignRes.succeededCount == 3) // Sub-1 加, Sub-2 减, Col-1 加
    #expect(store.subscriptions.first(where: { $0.name == "Sub-1" })?.tag?.contains("高速") == true)
    #expect(store.subscriptions.first(where: { $0.name == "Sub-2" })?.tag?.contains("高速") == false)
    #expect(store.collections.first(where: { $0.name == "Col-1" })?.tag?.contains("高速") == true)

    // 5. 全局删除当前筛选中的标签：移除所有引用并重置筛选器为 .all
    let deleteRes = await store.deleteTag("主力")
    #expect(deleteRes.isSuccess)
    #expect(store.listFilter == .all)
    #expect(!store.tags.contains("主力"))
    #expect(store.subscriptions.first(where: { $0.name == "Sub-1" })?.tag?.contains("主力") == false)
    #expect(store.collections.first(where: { $0.name == "Col-1" })?.subscriptionTags == [])
  }

  @Test
  @MainActor
  func 文件同步产物与分享模块均支持标签排序与全局增删改() async throws {
    let suiteName = "MultiModuleTagsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tagPrefs = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.multi.tags")
    let client = InMemoryTagManagementAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))

    // FilesStore
    let filesStore = FilesStore(tagPreferences: tagPrefs)
    filesStore.bindContext("ctx-1", client: client, baseURL: baseURL)
    await filesStore.load(force: true)
    #expect(filesStore.tags == ["规则", "模板"])
    filesStore.reorderTags(from: IndexSet(integer: 1), to: 0)
    #expect(filesStore.tags == ["模板", "规则"])
    let fileRename = await filesStore.renameTag(from: "规则", to: "分流")
    #expect(fileRename.isSuccess)
    #expect(filesStore.tags == ["模板", "分流"])
    #expect(filesStore.files.first(where: { $0.name == "rules.yaml" })?.tag == ["分流"])
    let fileDelete = await filesStore.deleteTag("分流")
    #expect(fileDelete.isSuccess)
    #expect(!filesStore.tags.contains("分流"))

    // ArtifactsStore
    let artifactsStore = ArtifactsStore(tagPreferences: tagPrefs)
    artifactsStore.bindContext("ctx-1", client: client, baseURL: baseURL)
    await artifactsStore.load(force: true)
    #expect(artifactsStore.tags == ["云端"])
    let artifactCreate = await artifactsStore.createTag("自动同步", assigningTo: ["Art-1"])
    #expect(artifactCreate.isSuccess)
    #expect(artifactsStore.tags == ["云端", "自动同步"])
    let artifactDelete = await artifactsStore.deleteTag("云端")
    #expect(artifactDelete.isSuccess)
    #expect(artifactsStore.tags == ["自动同步"])

    // SharesStore（通过 delete + create 重建并保序）
    let sharesStore = SharesStore(tagPreferences: tagPrefs)
    sharesStore.bindContext("ctx-1", client: client, baseURL: baseURL)
    await sharesStore.load(force: true)
    #expect(sharesStore.tags == ["公开"])
    let shareRename = await sharesStore.renameTag(from: "公开", to: "好友")
    #expect(shareRename.isSuccess)
    #expect(sharesStore.tags == ["好友"])
    #expect(sharesStore.shares.first?.tag == ["好友"])
    let shareDelete = await sharesStore.deleteTag("好友")
    #expect(shareDelete.isSuccess)
    #expect(sharesStore.tags.isEmpty)
  }

  @Test
  @MainActor
  func 卡片标签条候序列与溢出计数计算准确且订阅行感知标签变化() {
    #expect(ResourceCardTagStrip.candidateVisibleCounts(totalCount: 0) == [])
    #expect(ResourceCardTagStrip.candidateVisibleCounts(totalCount: 1) == [1])
    #expect(ResourceCardTagStrip.candidateVisibleCounts(totalCount: 4) == [4, 3, 2, 1])
    #expect(
      ResourceCardTagStrip.candidateVisibleCounts(totalCount: 12)
        == [8, 7, 6, 5, 4, 3, 2, 1]
    )
    #expect(ResourceCardTagStrip.overflowCount(totalCount: 4, visibleCount: 4) == 0)
    #expect(ResourceCardTagStrip.overflowCount(totalCount: 4, visibleCount: 3) == 1)
    #expect(ResourceCardTagStrip.overflowCount(totalCount: 12, visibleCount: 8) == 4)

    let strip = ResourceCardTagStrip(tags: [" 主力 ", "", "香港", "主力", "流媒体"])
    #expect(strip.tags == ["主力", "香港", "流媒体"])

    let flows = ObservedByKey<String, FlowState>()
    let subA = Subscription(
      name: "Sub-A",
      url: "https://example.com/a",
      source: .remote,
      tag: ["主力"],
      process: []
    )
    let subB = Subscription(
      name: "Sub-A",
      url: "https://example.com/a",
      source: .remote,
      tag: ["主力", "香港"],
      process: []
    )
    let rowA = SubscriptionRowView(
      subscription: subA,
      flowStates: flows,
      isPreviewing: false,
      showsQuotaRing: false
    )
    let rowB = SubscriptionRowView(
      subscription: subB,
      flowStates: flows,
      isPreviewing: false,
      showsQuotaRing: false
    )
    #expect(rowA != rowB)
    #expect(rowB.tags == ["主力", "香港"])
  }
}

// MARK: - 内存 Mock APIClient

private actor InMemoryTagManagementAPIClient: APIClient {
  private var subs: [Subscription] = [
    Subscription(
      name: "Sub-1",
      url: "https://example.com/1",
      source: .remote,
      tag: ["机场"],
      process: []
    ),
    Subscription(
      name: "Sub-2",
      url: "https://example.com/2",
      source: .remote,
      tag: ["备用"],
      process: []
    ),
  ]

  private var cols: [Collection] = [
    Collection(
      name: "Col-1",
      process: [],
      subscriptions: ["Sub-1"],
      subscriptionTags: ["机场"],
      tag: ["合集"]
    )
  ]

  private var files: [FileDefinition] = [
    FileDefinition(name: "rules.yaml", source: "local", process: [], tag: ["规则"]),
    FileDefinition(name: "tpl.yaml", source: "local", process: [], tag: ["模板"]),
  ]

  private var artifacts: [Artifact] = [
    Artifact(name: "Art-1", type: .subscription, source: "Sub-1", tag: ["云端"])
  ]

  private var shares: [ShareRecord] = [
    ShareRecord(
      type: .subscription,
      name: "Sub-1",
      displayName: "测试分享",
      tag: ["公开"],
      token: "tok-001",
      mode: .forever
    )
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
    case (.get, ["api", "subs"]):
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: subs)), response)
    case (.get, ["api", "collections"]):
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: cols)), response)
    case (.get, ["api", "files"]):
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: files)), response)
    case (.get, ["api", "artifacts"]):
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: artifacts)), response)
    case (.get, ["api", "tokens"]):
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: shares)), response)

    case (.patch, let segments) where segments.count == 3 && segments[0] == "api" && segments[1] == "sub":
      let name = segments[2]
      let patch = try JSONDecoder().decode(TagOnlyPatch.self, from: endpoint.body ?? Data())
      if let idx = subs.firstIndex(where: { $0.name == name }) {
        subs[idx].tag = patch.tag
        return try endpoint.decode(
          encoder.encode(TestEnvelope(status: "success", data: subs[idx])),
          response
        )
      }
      throw NetworkError.invalidResponse

    case (.patch, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "collection":
      let name = segments[2]
      let patch = try JSONDecoder().decode(CollectionTagPatch.self, from: endpoint.body ?? Data())
      if let idx = cols.firstIndex(where: { $0.name == name }) {
        cols[idx].tag = patch.tag
        if let linked = patch.subscriptionTags {
          cols[idx].subscriptionTags = linked
        }
        return try endpoint.decode(
          encoder.encode(TestEnvelope(status: "success", data: cols[idx])),
          response
        )
      }
      throw NetworkError.invalidResponse

    case (.patch, let segments) where segments.count == 3 && segments[0] == "api" && segments[1] == "file":
      let name = segments[2]
      let patch = try JSONDecoder().decode(TagOnlyPatch.self, from: endpoint.body ?? Data())
      if let idx = files.firstIndex(where: { $0.name == name }) {
        files[idx].tag = patch.tag
        return try endpoint.decode(
          encoder.encode(TestEnvelope(status: "success", data: files[idx])),
          response
        )
      }
      throw NetworkError.invalidResponse

    case (.patch, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "artifact":
      let name = segments[2]
      let patch = try JSONDecoder().decode(TagOnlyPatch.self, from: endpoint.body ?? Data())
      if let idx = artifacts.firstIndex(where: { $0.name == name }) {
        artifacts[idx].tag = patch.tag
        return try endpoint.decode(
          encoder.encode(TestEnvelope(status: "success", data: artifacts[idx])),
          response
        )
      }
      throw NetworkError.invalidResponse

    case (.delete, let segments)
      where segments.count == 3 && segments[0] == "api" && segments[1] == "token":
      let token = segments[2]
      shares.removeAll { $0.token == token }
      return try endpoint.decode(Data(#"{"status":"success"}"#.utf8), response)

    case (.post, ["api", "token"]):
      let created = try JSONDecoder().decode(ShareCreateBody.self, from: endpoint.body ?? Data())
      let token = created.payload.token ?? "tok-new"
      let record = ShareRecord(
        type: created.payload.type,
        name: created.payload.name,
        displayName: created.payload.displayName,
        remark: created.payload.remark,
        tag: created.payload.tag,
        token: token,
        mode: .forever
      )
      shares.append(record)
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: TokenCreateResult(token: token))),
        response
      )

    case (.post, ["api", "sort", "tokens"]):
      let order = try JSONDecoder().decode([String].self, from: endpoint.body ?? Data())
      shares.sort {
        (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
      }
      return try endpoint.decode(encoder.encode(TestEnvelope(status: "success", data: shares)), response)

    default:
      return try endpoint.decode(
        Data(#"{"status":"failed","error":{"code":"NO_FLOW_INFO","message":"no flow"}}"#.utf8),
        response
      )
    }
  }
}

private struct TestEnvelope<T: Encodable>: Encodable {
  let status: String
  let data: T
}

private struct TagOnlyPatch: Decodable {
  let tag: [String]
}

private struct CollectionTagPatch: Decodable {
  let tag: [String]
  let subscriptionTags: [String]?
}

private struct ShareCreateBody: Decodable {
  struct Payload: Decodable {
    let type: ShareResourceType
    let name: String
    let displayName: String?
    let remark: String?
    let tag: [String]?
    let token: String?
  }
  let payload: Payload
}

private struct TokenCreateResult: Encodable {
  let token: String
}
