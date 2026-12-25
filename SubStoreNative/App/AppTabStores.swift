import Foundation
import Observation

/// 会话级主 Tab Store 容器：
/// 统一持有五个长期存活的业务 Store，在 `RootView` 通过 `.environment(...)` 注入，
/// 彻底消除切换主 Tab 或切换分发子分段（分享 / 同步）时重建 Store 与重复全量拉取。
@MainActor
@Observable
final class AppTabStores {
  let subscriptions: SubscriptionsStore
  let files: FilesStore
  let shares: SharesStore
  let artifacts: ArtifactsStore
  let settings: SettingsStore
  @ObservationIgnored let tagPreferences: ResourceTagPreferencesStore

  init(tagPreferences: ResourceTagPreferencesStore = .shared) {
    self.tagPreferences = tagPreferences
    self.subscriptions = SubscriptionsStore(tagPreferences: tagPreferences)
    self.files = FilesStore(tagPreferences: tagPreferences)
    self.shares = SharesStore(tagPreferences: tagPreferences)
    self.artifacts = ArtifactsStore(tagPreferences: tagPreferences)
    self.settings = SettingsStore(tagPreferences: tagPreferences)
  }

  /// 响应 `ResourceSyncBus` 变更：仅按依赖关系标脏，待用户切回对应 Tab 时静默刷新。
  func handleSubscriptionsChanged(source: ResourceSyncSource?) {
    if source != .subscriptions {
      subscriptions.markNeedsReload()
    }
    files.markNeedsReload()
    shares.markNeedsReload()
    artifacts.markNeedsReload()
    settings.markArchiveCountNeedsReload()
  }

  func handleFilesChanged(source: ResourceSyncSource?) {
    if source != .files {
      files.markNeedsReload()
    }
    shares.markNeedsReload()
    artifacts.markNeedsReload()
    settings.markArchiveCountNeedsReload()
  }

  func handleArtifactsChanged(source: ResourceSyncSource?) {
    if source != .artifacts {
      artifacts.markNeedsReload()
    }
    settings.markArchiveCountNeedsReload()
  }

  func handleSharesChanged(source: ResourceSyncSource?) {
    if source != .shares {
      shares.markNeedsReload()
    }
    settings.markArchiveCountNeedsReload()
  }

  /// 汇总全模块全局标签统计（已加载本地资源 + 服务端全局 `tagOrder`/`customTags`；当新后端已拉取权威摘要且部分模块尚未加载时可融合补充）。
  func globalTagSummaries(
    contextID: String?,
    includeShares: Bool = true
  ) -> [GlobalTagSummaryItem] {
    let tagOrder = tagPreferences.tagOrder(contextID: contextID)
    let customTags = tagPreferences.customTags(contextID: contextID)
    let allLocalLoaded =
      subscriptions.loadState != .idle
      && files.loadState != .idle
      && artifacts.loadState != .idle
      && (!includeShares || shares.loadState != .idle)

    if !allLocalLoaded, let remote = settings.remoteTagSummaries {
      let orderedNames = ResourceTags.orderedTags(
        discovered: remote.map(\.name),
        customTags: customTags,
        customOrder: tagOrder
      )
      let byName = Dictionary(uniqueKeysWithValues: remote.map { ($0.name, $0) })
      return orderedNames.map { name in
        byName[name] ?? GlobalTagSummaryItem(name: name, counts: GlobalTagModuleCounts())
      }
    }

    return ResourceTags.buildGlobalSummaries(
      subscriptions: subscriptions.subscriptions,
      collections: subscriptions.collections,
      shares: shares.shares,
      files: files.files,
      artifacts: artifacts.artifacts,
      tagOrder: tagOrder,
      customTags: customTags,
      includeShares: includeShares
    )
  }

  /// 为指定模块编辑器收集「当前模块标签」与「其他模块已有标签」（供 `ResourceTagPickerSheet` 跨模块复用）。
  func crossModuleTagOptions(
    for scope: ResourceTagScope,
    contextID: String?,
    includeShares: Bool = true,
    includeOtherModules: Bool = true
  ) -> (currentTags: [String], otherTags: [CrossModuleTagOption]) {
    let summaries = globalTagSummaries(contextID: contextID, includeShares: includeShares)
    let result = ResourceTags.collectCrossModuleTags(
      currentScope: scope,
      summaries: summaries,
      includeShares: includeShares,
      includeOtherModules: includeOtherModules
    )
    return (result.currentTags, result.otherTags)
  }

  /// 全局标签变更成功后，立即同步转换所有已加载 Store 的内存条目与 `listFilter`，避免后续刷新失败导致回滚。
  func applyTagMutationLocally(
    _ mutation: TagMutation,
    scopes: Set<ResourceTagScope> = Set(ResourceTagScope.allCases)
  ) {
    if scopes.contains(.subscriptions) {
      subscriptions.applyTagMutationLocally(mutation)
    }
    if scopes.contains(.files) {
      files.applyTagMutationLocally(mutation)
    }
    if scopes.contains(.artifacts) {
      artifacts.applyTagMutationLocally(mutation)
    }
    if scopes.contains(.shares) {
      shares.applyTagMutationLocally(mutation)
    }
  }

  /// 标记受影响的业务 Store 为待刷新（未加载过的 Store 在切入 Tab 时会自动拉取最新数据）。
  func markTagStoresNeedsReload(scopes: Set<ResourceTagScope> = Set(ResourceTagScope.allCases)) {
    if scopes.contains(.subscriptions) {
      subscriptions.markNeedsReload()
    }
    if scopes.contains(.files) {
      files.markNeedsReload()
    }
    if scopes.contains(.artifacts) {
      artifacts.markNeedsReload()
    }
    if scopes.contains(.shares) {
      shares.markNeedsReload()
    }
  }

  /// 并发静默刷新所有已加载过的资源模块，返回是否全部刷新成功。
  func refreshLoadedStoresAfterTagMutation(
    scopes: Set<ResourceTagScope> = Set(ResourceTagScope.allCases)
  ) async -> Bool {
    var allSucceeded = true

    if scopes.contains(.subscriptions), subscriptions.loadState != .idle {
      subscriptions.markNeedsReload()
      await subscriptions.load(force: true, silent: true)
      if subscriptions.needsReload { allSucceeded = false }
    }
    if scopes.contains(.files), files.loadState != .idle {
      files.markNeedsReload()
      await files.load(force: true, silent: true)
      if files.needsReload { allSucceeded = false }
    }
    if scopes.contains(.artifacts), artifacts.loadState != .idle {
      artifacts.markNeedsReload()
      await artifacts.load(force: true, silent: true)
      if artifacts.needsReload { allSucceeded = false }
    }
    if scopes.contains(.shares), shares.loadState != .idle {
      shares.markNeedsReload()
      await shares.load(force: true, silent: true)
      if shares.needsReload { allSucceeded = false }
    }

    return allSucceeded
  }

  /// 确保旧后端全局标签管理能聚合到所有模块的标签（并发加载尚未加载过的 Store）。
  func ensureAllStoresLoaded(
    contextID: String,
    client: any APIClient,
    baseURL: URL?,
    profileID: UUID?,
    includeShares: Bool
  ) async {
    subscriptions.bindContext(contextID, client: client, baseURL: baseURL)
    files.bindContext(contextID, client: client, baseURL: baseURL)
    artifacts.bindContext(contextID, client: client, baseURL: baseURL)
    shares.bindContext(contextID, client: client, baseURL: baseURL)
    settings.bindContext(contextID, client: client, baseURL: baseURL, profileID: profileID)

    await subscriptions.loadIfNeeded()
    await files.loadIfNeeded()
    await artifacts.loadIfNeeded()
    if includeShares {
      await shares.loadIfNeeded()
    }
    await settings.loadIfNeeded()
  }
}
