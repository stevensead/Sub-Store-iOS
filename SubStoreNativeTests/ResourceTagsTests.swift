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

    #expect(
      ResourceTags.replacing("旧标签", with: "新标签", in: ["机场", "旧标签", "常用"]) == ["机场", "新标签", "常用"])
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
  func tagPreferences按上下文全局统一排序并与各模块共享() throws {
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
    // 不同后端上下文互不影响
    #expect(
      store.orderedTags(for: .subscriptions, contextID: ctxB, discovered: ["A", "B", "C"])
        == ["A", "B", "C"]
    )
    // 同一后端上下文下，不同模块共享全局 tagOrder（对齐 Web 2.35.0 全局排序）
    #expect(
      store.orderedTags(for: .files, contextID: ctxA, discovered: ["A", "B", "C"])
        == ["C", "A", "B", "本地预设"]
    )
    // 归档页不混入未使用的 customTags，但遵循全局 tagOrder
    #expect(
      store.orderedTags(contextID: ctxA, discovered: ["A", "B", "C"], includeCustomTags: false)
        == ["C", "A", "B"]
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
    #expect(assignRes.succeededCount == 3)  // Sub-1 加, Sub-2 减, Col-1 加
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

  // MARK: - 上游 2.35.0 / 2.46.0 全局标签集中管理单测

  @Test
  func 能力探测与RemoteSettings和资源模型容错解码正确() throws {
    let envWithTags = try JSONDecoder().decode(
      BackendEnvironment.self,
      from: Data(
        #"{"backend":"Node","version":"2.46.1","feature":{"archive":true,"share":true,"tags":true}}"#
          .utf8)
    )
    #expect(envWithTags.capabilities.tags)
    #expect(envWithTags.supportsTags)

    let legacyEnv = try JSONDecoder().decode(
      BackendEnvironment.self,
      from: Data(#"{"backend":"Node","version":"2.45.0","feature":{"archive":true}}"#.utf8)
    )
    #expect(!legacyEnv.capabilities.tags)
    #expect(!legacyEnv.supportsTags)

    // RemoteSettings 容错解码 tagOrder / customTags（数组、逗号脏字符串与缺失）
    let dirtySettings = try JSONDecoder().decode(
      RemoteSettings.self,
      from: Data(#"{"tagOrder":"主力, 备用, 主力","customTags":[" 预设A ", "", 123, "预设B"]}"#.utf8)
    )
    #expect(dirtySettings.tagOrder == ["主力", "备用"])
    #expect(dirtySettings.customTags == ["预设A", "预设B"])

    // 资源模型对历史逗号分隔字符串 tag / subscriptionTags 的容错解码
    let dirtySub = try JSONDecoder().decode(
      Subscription.self,
      from: Data(#"{"name":"S1","source":"remote","tag":"机场, 流媒体, 机场","process":[]}"#.utf8)
    )
    #expect(dirtySub.tag == ["机场", "流媒体"])

    let dirtyCol = try JSONDecoder().decode(
      Collection.self,
      from: Data(
        #"{"name":"C1","process":[],"subscriptions":["S1"],"tag":"合集, 常用","subscriptionTags":"机场, 备用"}"#
          .utf8)
    )
    #expect(dirtyCol.tag == ["合集", "常用"])
    #expect(dirtyCol.subscriptionTags == ["机场", "备用"])

    let dirtyFile = try JSONDecoder().decode(
      FileDefinition.self,
      from: Data(#"{"name":"rules.yaml","tag":"规则, 模板"}"#.utf8)
    )
    #expect(dirtyFile.tag == ["规则", "模板"])

    let dirtyArtifact = try JSONDecoder().decode(
      Artifact.self,
      from: Data(#"{"name":"A1","tag":"同步, 云端"}"#.utf8)
    )
    #expect(dirtyArtifact.tag == ["同步", "云端"])

    let dirtyShare = try JSONDecoder().decode(
      ShareRecord.self,
      from: Data(#"{"type":"sub","name":"S1","tag":"公开, 好友"}"#.utf8)
    )
    #expect(dirtyShare.tag == ["公开", "好友"])

    let dirtyArchive = try JSONDecoder().decode(
      ArchiveEntry.self,
      from: Data(#"{"id":"ar-1","itemType":"sub","name":"S1","tag":"归档A, 归档B"}"#.utf8)
    )
    #expect(dirtyArchive.tag == ["归档A", "归档B"])
  }

  @Test
  func tagService完整编解码与冲突错误识别准确() async throws {
    let client = AtomicTagsMockAPIClient()
    let service = TagService(client: client)
    let baseURL = try #require(URL(string: "https://example.com"))

    // 1. GET /api/tags
    let summary = try await service.getTags(baseURL: baseURL)
    #expect(summary.tagOrder == ["机场", "规则"])
    #expect(summary.customTags == ["预设"])
    #expect(summary.tags.first(where: { $0.name == "机场" })?.subscriptionTagRefs == 1)

    // 2. POST /api/tags
    let created = try await service.createTag(name: "流媒体", baseURL: baseURL)
    #expect(created.tag == "流媒体")
    #expect(created.customTags.contains("流媒体"))

    // 3. POST /api/tags/preview + expectedImpact 严格编码（不含 subscriptionTags: null/false）
    let impact = try await service.preview(
      mutation: .rename(from: "机场", to: "主力"),
      baseURL: baseURL
    )
    #expect(impact.items.count == 2)
    #expect(impact.subscriptionTagRefCount == 1)
    #expect(impact.collections.first?.shares == ["分享A"])

    let encodedImpact = try JSONEncoder().encode(impact)
    let impactJSON = try #require(String(data: encodedImpact, encoding: .utf8))
    #expect(impactJSON.contains(#""subscriptionTags":true"#))
    #expect(!impactJSON.contains(#""subscriptionTags":null"#))
    #expect(!impactJSON.contains(#""subscriptionTags":false"#))

    // 4. TAG_IMPACT_CHANGED 结构化识别
    await client.setFailNextWithImpactChanged(true)
    do {
      _ = try await service.rename(
        from: "机场",
        to: "主力",
        expectedImpact: impact,
        baseURL: baseURL
      )
      Issue.record("预期抛出 TagServiceError.impactChanged")
    } catch let error as TagServiceError {
      #expect(error.isImpactChanged)
    }

    // 5. 正常 rename / merge / delete / order
    let renameRes = try await service.rename(
      from: "机场",
      to: "主力",
      expectedImpact: impact,
      baseURL: baseURL
    )
    #expect(renameRes.totalUpdated == 2)
    #expect(renameRes.tagOrder.contains("主力"))

    let mergeRes = try await service.merge(
      sources: ["主力", "备用"],
      target: "核心",
      expectedImpact: impact,
      baseURL: baseURL
    )
    #expect(mergeRes.action == "merge")
    #expect(mergeRes.target == "核心")

    let deleteRes = try await service.delete(
      tags: ["核心"],
      expectedImpact: impact,
      baseURL: baseURL
    )
    #expect(deleteRes.action == "delete")

    let orderRes = try await service.updateTagOrder(["规则", "预设"], baseURL: baseURL)
    #expect(orderRes.tagOrder == ["规则", "预设"])
  }

  @Test
  @MainActor
  func 归档列表接入全局tagOrder排序且不混入未使用预设标签() async throws {
    let suiteName = "ArchiveGlobalTagOrderTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tagPrefs = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.archive.tags")
    let client = ArchiveOrderMockAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))

    tagPrefs.syncFromServer(
      tagOrder: ["B", "C", "A"],
      customTags: ["未归档预设"],
      contextID: "ctx-archive"
    )

    let store = ArchivesStore(tagPreferences: tagPrefs)
    store.configure(client: client, baseURL: baseURL, contextID: "ctx-archive")
    await store.load(force: true)

    #expect(store.tags == ["B", "A"])
    #expect(!store.tags.contains("未归档预设"))
  }

  @Test
  func 跨模块标签复用与组合订阅subscriptionTags关闭跨模块语义正确() {
    let summaries = ResourceTags.buildGlobalSummaries(
      subscriptions: [
        Subscription(name: "S1", source: .remote, tag: ["主力"], process: [])
      ],
      collections: [
        Collection(
          name: "C1",
          process: [],
          subscriptions: ["S1"],
          subscriptionTags: ["联动"],
          tag: ["合集"]
        )
      ],
      shares: [
        ShareRecord(type: .subscription, name: "S1", tag: ["公开"])
      ],
      files: [
        FileDefinition(name: "rules.yaml", tag: ["规则", "主力"])
      ],
      artifacts: [
        Artifact(name: "A1", tag: ["同步"])
      ],
      tagOrder: ["规则", "主力", "公开", "同步"],
      customTags: ["未用预设"],
      includeShares: true
    )

    // 订阅自身标签选择器：允许跨模块复用（可见文件/分享/同步标签及来源徽章）
    let subTagPicker = ResourceTags.collectCrossModuleTags(
      currentScope: .subscriptions,
      summaries: summaries,
      includeShares: true,
      includeOtherModules: true
    )
    #expect(subTagPicker.currentTags == ["主力", "合集", "联动", "未用预设"])
    #expect(subTagPicker.otherTags.map(\.name) == ["规则", "公开", "同步"])
    #expect(subTagPicker.otherTags.first(where: { $0.name == "规则" })?.scopes == [.files])

    // 组合订阅 subscriptionTags 选择器：关闭跨模块建议与孤立预设标签
    let linkTagPicker = ResourceTags.collectCrossModuleTags(
      currentScope: .subscriptions,
      summaries: summaries,
      includeShares: true,
      includeOtherModules: false
    )
    #expect(linkTagPicker.currentTags == ["主力", "合集", "联动"])
    #expect(linkTagPicker.otherTags.isEmpty)
  }

  @Test
  @MainActor
  func 新后端原子变更后即时转换本地状态筛选器草稿并广播即使远端刷新失败也不回滚() async throws {
    let suiteName = "GlobalTagManagerAtomicTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tagPrefs = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.atomic.tags")
    let tabStores = AppTabStores(tagPreferences: tagPrefs)
    let syncBus = ResourceSyncBus()
    let client = AtomicTagsMockAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))

    tabStores.subscriptions.bindContext("ctx-atomic", client: client, baseURL: baseURL)
    tabStores.files.bindContext("ctx-atomic", client: client, baseURL: baseURL)
    tabStores.settings.bindContext("ctx-atomic", client: client, baseURL: baseURL, profileID: nil)
    await tabStores.subscriptions.load(force: true)
    await tabStores.files.load(force: true)
    tabStores.subscriptions.selectTagFilter("机场")

    let manager = GlobalTagManager(tabStores: tabStores, syncBus: syncBus, tagPreferences: tagPrefs)
    manager.configure(
      contextID: "ctx-atomic",
      client: client,
      baseURL: baseURL,
      profileID: nil,
      supportsTags: true,
      includeShares: true
    )
    await manager.loadSummaries()

    // 模拟重命名成功但随后的 GET 刷新失败：本地内存与筛选器仍保持已保存结果并给出提示
    let impact = try await manager.preview(.rename(from: "机场", to: "主力"))
    await client.setFailNextListRefresh(true)
    var draftTags = "机场, 备用"
    var draftSubscriptionTags = "机场"

    let outcome = await manager.submitMutation(
      .rename(from: "机场", to: "主力"), expectedImpact: impact)
    if case .succeeded(_, let updatedCount, let warning) = outcome {
      #expect(updatedCount == 2)
      #expect(warning != nil)
    } else {
      Issue.record("预期返回 succeeded 且附带 refreshWarning")
    }

    #expect(
      tabStores.subscriptions.subscriptions.first(where: { $0.name == "Sub-1" })?.tag == ["主力"])
    #expect(
      tabStores.subscriptions.collections.first(where: { $0.name == "Col-1" })?.subscriptionTags
        == ["主力"])
    #expect(tabStores.subscriptions.listFilter == .tag("主力"))
    #expect(syncBus.tagMutationRevision == 1)
    #expect(syncBus.lastTagMutation?.action == .rename(from: "机场", to: "主力"))

    // 模拟已打开编辑器监听 syncBus 更新未保存草稿
    if let mutation = syncBus.lastTagMutation?.action.tagMutation {
      draftTags = ResourceTags.transformString(draftTags, mutation: mutation)
      draftSubscriptionTags = ResourceTags.transformString(
        draftSubscriptionTags, mutation: mutation)
    }
    #expect(draftTags == "主力, 备用")
    #expect(draftSubscriptionTags == "主力")

    // 删除当前筛选中的标签后，listFilter 自动回退 .all
    await client.setFailNextListRefresh(false)
    let deleteImpact = try await manager.preview(.delete(tags: ["主力"]))
    let deleteOutcome = await manager.submitMutation(
      .delete(tags: ["主力"]), expectedImpact: deleteImpact)
    if case .succeeded = deleteOutcome {
      #expect(tabStores.subscriptions.listFilter == .all)
      #expect(syncBus.lastTagMutation?.action == .delete(tags: ["主力"]))
    } else {
      Issue.record("预期删除成功")
    }
  }

  @Test
  @MainActor
  func 旧后端不支持tags接口时走逐条PATCH与PATCH_settings兜底完成重命名合并删除与排序() async throws {
    let suiteName = "GlobalTagManagerLegacyTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let tagPrefs = ResourceTagPreferencesStore(defaults: defaults, storageKey: "test.legacy.tags")
    let tabStores = AppTabStores(tagPreferences: tagPrefs)
    let syncBus = ResourceSyncBus()
    let client = InMemoryTagManagementAPIClient()
    let baseURL = try #require(URL(string: "https://example.com"))

    let manager = GlobalTagManager(tabStores: tabStores, syncBus: syncBus, tagPreferences: tagPrefs)
    manager.configure(
      contextID: "ctx-legacy",
      client: client,
      baseURL: baseURL,
      profileID: nil,
      supportsTags: false,
      includeShares: true
    )
    await manager.loadSummaries()
    #expect(manager.allTagNames.contains("机场"))
    #expect(manager.allTagNames.contains("规则"))

    // 1. 旧后端全局排序持久化到 PATCH /api/settings
    let orderOutcome = await manager.reorderGlobalTags(["规则", "机场", "备用"])
    if case .succeeded = orderOutcome {
      #expect(await client.persistedTagOrder() == ["规则", "机场", "备用"])
    } else {
      Issue.record("预期旧后端保存全局排序成功")
    }

    // 2. 旧后端多选合并标签（机场 + 备用 -> 核心）
    tabStores.subscriptions.selectTagFilter("备用")
    let mergeOutcome = await manager.submitMutation(
      .merge(sources: ["机场", "备用"], target: "核心"),
      expectedImpact: nil
    )
    if case .succeeded(_, let updatedCount, _) = mergeOutcome {
      #expect(updatedCount == 3)  // Sub-1, Sub-2, Col-1(subscriptionTags)
    } else {
      Issue.record("预期旧后端多选合并成功")
    }
    #expect(tabStores.subscriptions.listFilter == .tag("核心"))
    #expect(
      tabStores.subscriptions.subscriptions.first(where: { $0.name == "Sub-1" })?.tag == ["核心"])
    #expect(
      tabStores.subscriptions.subscriptions.first(where: { $0.name == "Sub-2" })?.tag == ["核心"])
    #expect(
      tabStores.subscriptions.collections.first(where: { $0.name == "Col-1" })?.subscriptionTags
        == ["核心"])

    // 3. 旧后端删除标签
    let deleteOutcome = await manager.submitMutation(.delete(tags: ["核心"]), expectedImpact: nil)
    if case .succeeded = deleteOutcome {
      #expect(tabStores.subscriptions.listFilter == .all)
      #expect(tabStores.subscriptions.subscriptions.first(where: { $0.name == "Sub-1" })?.tag == [])
    } else {
      Issue.record("预期旧后端删除成功")
    }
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

  private var settingsTagOrder: [String] = []
  private var settingsCustomTags: [String] = []

  func persistedTagOrder() -> [String] {
    settingsTagOrder
  }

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
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: subs)), response)
    case (.get, ["api", "collections"]):
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: cols)), response)
    case (.get, ["api", "files"]):
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: files)), response)
    case (.get, ["api", "artifacts"]):
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: artifacts)), response)
    case (.get, ["api", "tokens"]):
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: shares)), response)

    case (.patch, let segments)
    where segments.count == 3 && segments[0] == "api" && segments[1] == "sub":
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

    case (.patch, let segments)
    where segments.count == 3 && segments[0] == "api" && segments[1] == "file":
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
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: shares)), response)

    case (.get, ["api", "settings"]):
      let settings = RemoteSettings(values: [
        "tagOrder": .array(settingsTagOrder.map(JSONValue.string)),
        "customTags": .array(settingsCustomTags.map(JSONValue.string)),
      ])
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: settings)), response)

    case (.patch, ["api", "settings"]):
      if let body = endpoint.body,
        let patch = try? JSONDecoder().decode([String: JSONValue].self, from: body)
      {
        if let rawOrder = patch["tagOrder"] {
          settingsTagOrder = RemoteSettings.decodeTagArray(rawOrder)
        }
        if let rawCustom = patch["customTags"] {
          settingsCustomTags = RemoteSettings.decodeTagArray(rawCustom)
        }
      }
      let settings = RemoteSettings(values: [
        "tagOrder": .array(settingsTagOrder.map(JSONValue.string)),
        "customTags": .array(settingsCustomTags.map(JSONValue.string)),
      ])
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: settings)), response)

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

// MARK: - 新后端 /api/tags* Mock APIClient

private actor AtomicTagsMockAPIClient: APIClient {
  private var subs: [Subscription] = [
    Subscription(
      name: "Sub-1", url: "https://example.com/1", source: .remote, tag: ["机场"], process: [])
  ]
  private var cols: [Collection] = [
    Collection(
      name: "Col-1", process: [], subscriptions: ["Sub-1"], subscriptionTags: ["机场"], tag: ["合集"])
  ]
  private var files: [FileDefinition] = [
    FileDefinition(name: "rules.yaml", source: "local", process: [], tag: ["规则"])
  ]
  private var tagOrder: [String] = ["机场", "规则"]
  private var customTags: [String] = ["预设"]
  private var failNextWithImpactChanged = false
  private var failNextListRefresh = false

  func setFailNextWithImpactChanged(_ value: Bool) {
    failNextWithImpactChanged = value
  }

  func setFailNextListRefresh(_ value: Bool) {
    failNextListRefresh = value
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    let okResponse = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    let createdResponse = HTTPURLResponse(
      url: baseURL,
      statusCode: 201,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    let badRequestResponse = HTTPURLResponse(
      url: baseURL,
      statusCode: 400,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    let encoder = JSONEncoder()

    switch (endpoint.method, endpoint.pathSegments) {
    case (.get, ["api", "subs"]):
      if failNextListRefresh {
        throw NetworkError.httpStatus(code: 500, message: "refresh failed")
      }
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: subs)), okResponse)
    case (.get, ["api", "collections"]):
      if failNextListRefresh {
        throw NetworkError.httpStatus(code: 500, message: "refresh failed")
      }
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: cols)), okResponse)
    case (.get, ["api", "files"]):
      if failNextListRefresh {
        throw NetworkError.httpStatus(code: 500, message: "refresh failed")
      }
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: files)), okResponse)
    case (.get, ["api", "artifacts"]):
      return try endpoint.decode(Data(#"{"status":"success","data":[]}"#.utf8), okResponse)
    case (.get, ["api", "tokens"]):
      return try endpoint.decode(Data(#"{"status":"success","data":[]}"#.utf8), okResponse)
    case (.get, ["api", "settings"]):
      let settings = RemoteSettings(values: [
        "tagOrder": .array(tagOrder.map(JSONValue.string)),
        "customTags": .array(customTags.map(JSONValue.string)),
      ])
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: settings)), okResponse)

    case (.get, ["api", "tags"]):
      let payload = """
        {
          "status": "success",
          "data": {
            "tags": [
              {"name":"机场","count":1,"modules":{"subs":1,"collections":0,"shares":0,"files":0,"artifacts":0},"subscriptionTagRefs":1},
              {"name":"规则","count":1,"modules":{"subs":0,"collections":0,"shares":0,"files":1,"artifacts":0},"subscriptionTagRefs":0},
              {"name":"预设","count":0,"modules":{"subs":0,"collections":0,"shares":0,"files":0,"artifacts":0},"subscriptionTagRefs":0}
            ],
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!),
            "customTags": \(try String(data: encoder.encode(customTags), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), okResponse)

    case (.post, ["api", "tags"]):
      let body = try JSONDecoder().decode([String: String].self, from: endpoint.body ?? Data())
      let name = body["name"] ?? ""
      if !customTags.contains(name) { customTags.append(name) }
      if !tagOrder.contains(name) { tagOrder.append(name) }
      let payload = """
        {
          "status": "success",
          "data": {
            "tag": "\(name)",
            "customTags": \(try String(data: encoder.encode(customTags), encoding: .utf8)!),
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), createdResponse)

    case (.post, ["api", "tags", "preview"]):
      let impact = TagMutationImpact(
        items: [
          TagImpactItem(scope: .subs, name: "Sub-1"),
          TagImpactItem(scope: .collections, name: "Col-1", subscriptionTags: true),
        ],
        collections: [
          TagCollectionImpact(name: "Col-1", added: ["Sub-2"], removed: ["Sub-1"], shares: ["分享A"])
        ]
      )
      return try endpoint.decode(
        encoder.encode(TestEnvelope(status: "success", data: impact)), okResponse)

    case (.post, ["api", "tags", "rename"]):
      if failNextWithImpactChanged {
        failNextWithImpactChanged = false
        let err =
          #"{"status":"failed","error":{"code":"TAG_IMPACT_CHANGED","message":"受影响的条目已变化，请重新查看后再提交"}}"#
        return try endpoint.decode(Data(err.utf8), badRequestResponse)
      }
      let json = try JSONDecoder().decode([String: JSONValue].self, from: endpoint.body ?? Data())
      let from = json["from"]?.stringValue ?? ""
      let to = json["to"]?.stringValue ?? ""
      tagOrder = ResourceTags.replacing(from, with: to, in: tagOrder)
      customTags = ResourceTags.replacing(from, with: to, in: customTags)
      let payload = """
        {
          "status": "success",
          "data": {
            "action": "rename",
            "from": "\(from)",
            "to": "\(to)",
            "scopes": ["subs","collections","shares","files","artifacts"],
            "updatedCounts": {"subs":1,"collections":0,"subscriptionTags":1,"shares":0,"files":0,"artifacts":0},
            "totalUpdated": 2,
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!),
            "customTags": \(try String(data: encoder.encode(customTags), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), okResponse)

    case (.post, ["api", "tags", "merge"]):
      let json = try JSONDecoder().decode([String: JSONValue].self, from: endpoint.body ?? Data())
      let target = json["target"]?.stringValue ?? ""
      let payload = """
        {
          "status": "success",
          "data": {
            "action": "merge",
            "sources": ["主力","备用"],
            "target": "\(target)",
            "scopes": ["subs","collections","shares","files","artifacts"],
            "updatedCounts": {"subs":1,"collections":0,"subscriptionTags":0,"shares":0,"files":0,"artifacts":0},
            "totalUpdated": 1,
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!),
            "customTags": \(try String(data: encoder.encode(customTags), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), okResponse)

    case (.post, ["api", "tags", "delete"]):
      let payload = """
        {
          "status": "success",
          "data": {
            "action": "delete",
            "tags": ["核心"],
            "scopes": ["subs","collections","shares","files","artifacts"],
            "updatedCounts": {"subs":1,"collections":0,"subscriptionTags":0,"shares":0,"files":0,"artifacts":0},
            "totalUpdated": 1,
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!),
            "customTags": \(try String(data: encoder.encode(customTags), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), okResponse)

    case (.post, ["api", "tags", "order"]):
      let json = try JSONDecoder().decode([String: JSONValue].self, from: endpoint.body ?? Data())
      tagOrder = RemoteSettings.decodeTagArray(json["tagOrder"])
      let payload = """
        {
          "status": "success",
          "data": {
            "tagOrder": \(try String(data: encoder.encode(tagOrder), encoding: .utf8)!)
          }
        }
        """
      return try endpoint.decode(Data(payload.utf8), okResponse)

    default:
      return try endpoint.decode(
        Data(#"{"status":"failed","error":{"code":"NOT_FOUND","message":"not found"}}"#.utf8),
        okResponse
      )
    }
  }
}

private actor ArchiveOrderMockAPIClient: APIClient {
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
    let data = Data(
      """
      {
        "status": "success",
        "data": [
          {"id":"1","itemType":"sub","name":"SubA","tag":["A"]},
          {"id":"2","itemType":"sub","name":"SubB","tag":["B"]}
        ]
      }
      """.utf8
    )
    return try endpoint.decode(data, response)
  }
}
