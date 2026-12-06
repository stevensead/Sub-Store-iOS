import Foundation
import Testing

@testable import SubStoreNative

struct GlobalSearchTests {
  @Test
  @MainActor
  func 底栏全局搜索开关默认开启并持久化与支持重置() throws {
    let suiteName = "GlobalSearchPrefTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.showTabBarSearch == true)

    prefs.showTabBarSearch = false
    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.showTabBarSearch == false)

    reloaded.resetInterfacePreferences()
    #expect(reloaded.showTabBarSearch == true)

    let coordinator = NavigationCoordinator()
    let initial = coordinator.searchFocusRequestID
    coordinator.requestSearchFocus()
    #expect(coordinator.searchFocusRequestID == initial + 1)
  }

  @Test
  func 全局搜索匹配器覆盖订阅文件分享与同步产物多字段() {
    let subs = [
      Subscription(
        name: "flower",
        displayName: "花云主力",
        remark: "香港专线",
        url: "https://flower.example.com/sub",
        source: .remote,
        tag: ["主力", "机场"],
        process: []
      ),
      Subscription(
        name: "local-backup",
        source: .local,
        tag: ["备用"],
        process: []
      ),
    ]
    let cols = [
      Collection(
        name: "daily",
        displayName: "日常组合",
        remark: "合并多节点",
        process: [],
        subscriptions: ["flower"],
        subscriptionTags: ["主力"],
        tag: ["合集"]
      )
    ]
    let files = [
      FileDefinition(
        name: "mihomo-rules.yaml",
        displayName: "分流规则",
        remark: "广告拦截",
        source: "local",
        process: [],
        tag: ["规则"],
        sourceName: "daily"
      )
    ]
    let shares = [
      ShareRecord(
        type: .subscription,
        name: "flower",
        displayName: "好友分享",
        remark: "临时体验",
        tag: ["公开"],
        token: "abc-9988",
        mode: .forever
      )
    ]
    let artifacts = [
      Artifact(
        name: "clash-gist",
        displayName: "云端同步",
        remark: "定时推送",
        type: .collection,
        source: "daily",
        platform: .clashMeta,
        tag: ["云端"]
      )
    ]

    // 空关键词返回空结果
    #expect(GlobalSearchMatcher.filterSubscriptions(subs, query: "   ").isEmpty)
    #expect(GlobalSearchMatcher.filterFiles(files, query: "").isEmpty)

    // 按名称、备注、链接、标签、Token、平台均能命中
    #expect(GlobalSearchMatcher.filterSubscriptions(subs, query: "香港").map(\.name) == ["flower"])
    #expect(GlobalSearchMatcher.filterSubscriptions(subs, query: "FLOWER.EXAMPLE").map(\.name) == ["flower"])
    #expect(GlobalSearchMatcher.filterSubscriptions(subs, query: "备用").map(\.name) == ["local-backup"])
    #expect(GlobalSearchMatcher.filterCollections(cols, query: "主力").map(\.name) == ["daily"])
    #expect(GlobalSearchMatcher.filterFiles(files, query: "规则").map(\.name) == ["mihomo-rules.yaml"])
    #expect(GlobalSearchMatcher.filterShares(shares, query: "9988").map(\.name) == ["flower"])
    #expect(GlobalSearchMatcher.filterArtifacts(artifacts, query: "ClashMeta").map(\.name) == ["clash-gist"])

    let suggested = GlobalSearchMatcher.suggestedTags(
      subscriptions: subs,
      collections: cols,
      files: files,
      shares: shares,
      artifacts: artifacts
    )
    #expect(suggested == ["主力", "机场", "备用", "合集", "规则", "公开", "云端"])
  }
}
