import Foundation
import Observation

/// 全局标签管理协调器：
/// 统一封装新后端（Sub-Store >= 2.46.0 `/api/tags*` 原子接口 + 影响预览 + `expectedImpact` 乐观校验）
/// 与旧后端（`< 2.46.0` 逐条 `PATCH` + `PATCH /api/settings` 兜底）两条执行链路，
/// 并确保变更后立即完成内存态转换、`listFilter` 联动与 `ResourceSyncBus` 广播。
@MainActor
@Observable
final class GlobalTagManager {
  enum MutationOutcome: Equatable, Sendable {
    case succeeded(message: String, updatedCount: Int, refreshWarning: String?)
    case impactChanged(message: String)
    case failed(message: String)
  }

  private(set) var remoteSummaries: [GlobalTagSummaryItem]?
  private(set) var isLoadingSummaries = false
  private(set) var loadError: String?

  @ObservationIgnored private let tabStores: AppTabStores
  @ObservationIgnored private let syncBus: ResourceSyncBus
  @ObservationIgnored private let tagPreferences: ResourceTagPreferencesStore
  @ObservationIgnored private var tagService: TagService?
  @ObservationIgnored private var apiClient: (any APIClient)?
  @ObservationIgnored private var baseURL: URL?
  @ObservationIgnored private var profileID: UUID?
  @ObservationIgnored private var contextID: String?
  @ObservationIgnored private(set) var supportsTags = false
  @ObservationIgnored private(set) var includeShares = true

  init(
    tabStores: AppTabStores,
    syncBus: ResourceSyncBus,
    tagPreferences: ResourceTagPreferencesStore? = nil
  ) {
    self.tabStores = tabStores
    self.syncBus = syncBus
    self.tagPreferences = tagPreferences ?? tabStores.tagPreferences
  }

  func configure(
    contextID: String,
    client: any APIClient,
    baseURL: URL?,
    profileID: UUID?,
    supportsTags: Bool,
    includeShares: Bool
  ) {
    self.contextID = contextID
    self.apiClient = client
    self.baseURL = baseURL
    self.profileID = profileID
    self.supportsTags = supportsTags
    self.includeShares = includeShares
    self.tagService = TagService(client: client)
  }

  /// 当前全局有序标签摘要列表。
  var summaries: [GlobalTagSummaryItem] {
    let _ = tagPreferences.revision
    let tagOrder = tagPreferences.tagOrder(contextID: contextID)
    let customTags = tagPreferences.customTags(contextID: contextID)

    if supportsTags, let remoteSummaries {
      let orderedNames = ResourceTags.orderedTags(
        discovered: remoteSummaries.map(\.name),
        customTags: customTags,
        customOrder: tagOrder
      )
      let byName = Dictionary(uniqueKeysWithValues: remoteSummaries.map { ($0.name, $0) })
      return orderedNames.map { name in
        byName[name] ?? GlobalTagSummaryItem(name: name, counts: GlobalTagModuleCounts())
      }
    }

    return tabStores.globalTagSummaries(contextID: contextID, includeShares: includeShares)
  }

  var allTagNames: [String] {
    summaries.map(\.name)
  }

  var hasCustomGlobalOrder: Bool {
    let _ = tagPreferences.revision
    return !tagPreferences.tagOrder(contextID: contextID).isEmpty
  }

  /// 打开全局标签管理时拉取权威数据：
  /// - 新后端直接调用 `GET /api/tags`；
  /// - 旧后端并发确保各模块 Store 已加载以完整聚合跨模块标签。
  func loadSummaries() async {
    loadError = nil
    isLoadingSummaries = true
    defer { isLoadingSummaries = false }

    if supportsTags, let baseURL, let tagService {
      do {
        let response = try await tagService.getTags(baseURL: baseURL)
        remoteSummaries = response.globalSummaries
        tabStores.settings.applyRemoteTagSettings(
          tagOrder: response.tagOrder,
          customTags: response.customTags,
          remoteSummaries: response.globalSummaries
        )
      } catch TagServiceError.unsupportedBackend {
        supportsTags = false
        await loadLegacySummaries()
      } catch {
        loadError = error.localizedDescription
      }
    } else {
      await loadLegacySummaries()
    }
  }

  private func loadLegacySummaries() async {
    guard let contextID, let apiClient else { return }
    await tabStores.ensureAllStoresLoaded(
      contextID: contextID,
      client: apiClient,
      baseURL: baseURL,
      profileID: profileID,
      includeShares: includeShares
    )
    remoteSummaries = nil
  }

  // MARK: - 影响预览（仅新后端支持）

  func preview(_ mutation: TagMutation) async throws -> TagMutationImpact {
    guard supportsTags, let baseURL, let tagService else {
      throw TagServiceError.unsupportedBackend
    }
    return try await tagService.preview(mutation: mutation, baseURL: baseURL)
  }

  // MARK: - 全局排序与重置

  func reorderGlobalTags(_ orderedNames: [String]) async -> MutationOutcome {
    let normalized = orderedUniqueTags([orderedNames])
    let ok = await tabStores.settings.saveTagOrder(normalized, supportsTags: supportsTags)
    if ok {
      if supportsTags, let remoteSummaries {
        let byName = Dictionary(uniqueKeysWithValues: remoteSummaries.map { ($0.name, $0) })
        let reordered = ResourceTags.orderedTags(
          discovered: remoteSummaries.map(\.name),
          customTags: [],
          customOrder: normalized
        )
        let updatedSummaries = reordered.compactMap { byName[$0] }
        self.remoteSummaries = updatedSummaries
        tabStores.settings.applyRemoteTagSettings(
          tagOrder: normalized,
          remoteSummaries: updatedSummaries
        )
      }
      syncBus.notifyTagsMutated(.reorder(tagOrder: normalized))
      return .succeeded(message: L10n.tr("标签顺序已保存"), updatedCount: 0, refreshWarning: nil)
    }
    return .failed(message: L10n.tr("保存标签顺序失败"))
  }

  func resetGlobalOrder() async -> MutationOutcome {
    let ok = await tabStores.settings.saveTagOrder([], supportsTags: supportsTags)
    if ok {
      if supportsTags {
        await refreshRemoteSummarySilently()
      }
      syncBus.notifyTagsMutated(.reorder(tagOrder: []))
      return .succeeded(message: L10n.tr("已恢复默认标签顺序"), updatedCount: 0, refreshWarning: nil)
    }
    return .failed(message: L10n.tr("保存标签顺序失败"))
  }

  // MARK: - 新建标签

  func createTag(_ rawName: String) async -> MutationOutcome {
    guard let name = ResourceTags.normalizeSingle(rawName) else {
      return .failed(
        message: L10n.tr("标签名称不能为空、不能包含逗号且最多 %lld 个字符", Int64(ResourceTags.maxLength))
      )
    }
    if allTagNames.contains(name) {
      return .failed(message: L10n.tr("该标签已存在"))
    }

    if supportsTags, let baseURL, let tagService {
      do {
        let response = try await tagService.createTag(name: name, baseURL: baseURL)
        tabStores.settings.applyRemoteTagSettings(
          tagOrder: response.tagOrder,
          customTags: response.customTags
        )
        if var current = remoteSummaries, !current.contains(where: { $0.name == response.tag }) {
          current.append(GlobalTagSummaryItem(name: response.tag, counts: GlobalTagModuleCounts()))
          remoteSummaries = current
          tabStores.settings.applyRemoteTagSettings(remoteSummaries: current)
        }
        syncBus.notifyTagsMutated(.create(tag: response.tag))
        return .succeeded(message: L10n.tr("标签创建成功"), updatedCount: 0, refreshWarning: nil)
      } catch let error as TagServiceError {
        return .failed(message: error.localizedDescription)
      } catch {
        return .failed(message: error.localizedDescription)
      }
    }

    // 旧后端兜底：写入 PATCH /api/settings（失败时仍保留本地缓存）
    let currentCustom = tagPreferences.customTags(contextID: contextID)
    let nextCustom = orderedUniqueTags([currentCustom + [name]])
    let currentOrder = tagPreferences.tagOrder(contextID: contextID)
    let nextOrder = currentOrder.isEmpty ? nil : orderedUniqueTags([currentOrder + [name]])
    let ok = await tabStores.settings.saveCustomTags(nextCustom, tagOrder: nextOrder)
    if ok {
      syncBus.notifyTagsMutated(.create(tag: name))
      return .succeeded(message: L10n.tr("标签创建成功"), updatedCount: 0, refreshWarning: nil)
    }
    return .failed(message: L10n.tr("创建标签失败"))
  }

  // MARK: - 重命名 / 合并 / 删除

  func submitMutation(
    _ mutation: TagMutation,
    expectedImpact: TagMutationImpact?
  ) async -> MutationOutcome {
    if supportsTags {
      return await submitAtomicMutation(mutation, expectedImpact: expectedImpact)
    }
    return await submitLegacyMutation(mutation)
  }

  private func submitAtomicMutation(
    _ mutation: TagMutation,
    expectedImpact: TagMutationImpact?
  ) async -> MutationOutcome {
    guard let baseURL, let tagService else {
      return .failed(message: L10n.tr("尚未连接后端"))
    }
    do {
      let response = try await tagService.mutate(
        mutation,
        expectedImpact: expectedImpact,
        baseURL: baseURL
      )
      // 1. 优先更新本地全局 tagOrder / customTags 与内存各 Store 状态（确保后续刷新失败也不回滚）
      tabStores.settings.applyRemoteTagSettings(
        tagOrder: response.tagOrder,
        customTags: response.customTags
      )
      tabStores.applyTagMutationLocally(mutation)
      tabStores.markTagStoresNeedsReload()

      // 2. 广播事件，实时同步已打开编辑器的草稿与所有模块筛选器
      syncBus.notifyTagsMutated(broadcastAction(for: mutation))

      // 3. 刷新远端摘要与已加载模块列表
      await refreshRemoteSummarySilently()
      let refreshedAll = await tabStores.refreshLoadedStoresAfterTagMutation()
      let refreshWarning =
        refreshedAll
        ? nil
        : L10n.tr("操作已保存，但部分列表刷新失败。请下拉刷新查看最新数据。")

      return .succeeded(
        message: successMessage(for: mutation, updatedCount: response.totalUpdated),
        updatedCount: response.totalUpdated,
        refreshWarning: refreshWarning
      )
    } catch TagServiceError.impactChanged(let message) {
      return .impactChanged(
        message: message.isEmpty
          ? L10n.tr("影响范围已变化，请查看最新预览后再提交。")
          : message
      )
    } catch let error as TagServiceError {
      return .failed(message: error.localizedDescription)
    } catch {
      return .failed(message: error.localizedDescription)
    }
  }

  /// 旧后端 `< 2.46.0` 兼容兜底：遍历各模块 Store 执行现有逐条 `PATCH` / 分享重建，并尝试 `PATCH /api/settings` 同步 `tagOrder`/`customTags`。
  private func submitLegacyMutation(_ mutation: TagMutation) async -> MutationOutcome {
    if let contextID, let apiClient {
      await tabStores.ensureAllStoresLoaded(
        contextID: contextID,
        client: apiClient,
        baseURL: baseURL,
        profileID: profileID,
        includeShares: includeShares
      )
    }

    var stores: [any ResourceTagManageable] = [
      tabStores.subscriptions,
      tabStores.files,
      tabStores.artifacts,
    ]
    if includeShares || !tabStores.shares.shares.isEmpty {
      stores.append(tabStores.shares)
    }

    var totalSucceeded = 0
    var totalFailed = 0

    for store in stores {
      let result: ResourceTagMutationResult
      switch mutation {
      case .rename(let from, let to):
        result = await store.renameTag(from: from, to: to)
      case .merge(let sources, let target):
        result = await store.mergeTags(sources: sources, into: target)
      case .delete(let tags):
        var storeSucceeded = 0
        var storeFailed = 0
        for tag in tags {
          let single = await store.deleteTag(tag)
          storeSucceeded += single.succeededCount
          storeFailed += single.failedCount
        }
        result = ResourceTagMutationResult(
          succeededCount: storeSucceeded,
          failedCount: storeFailed,
          message: ""
        )
      }
      totalSucceeded += result.succeededCount
      totalFailed += result.failedCount
    }

    if totalFailed == 0 {
      tagPreferences.applyMutation(mutation, contextID: contextID)
      let nextOrder = tagPreferences.tagOrder(contextID: contextID)
      let nextCustom = tagPreferences.customTags(contextID: contextID)
      _ = await tabStores.settings.saveCustomTags(nextCustom, tagOrder: nextOrder)
      syncBus.notifyTagsMutated(broadcastAction(for: mutation))
      syncBus.notifyAllChanged()
      return .succeeded(
        message: successMessage(for: mutation, updatedCount: totalSucceeded),
        updatedCount: totalSucceeded,
        refreshWarning: nil
      )
    }

    if totalSucceeded > 0 {
      syncBus.notifyAllChanged()
    }
    return .failed(
      message: L10n.tr(
        "部分条目同步失败：成功 %lld 条，失败 %lld 条",
        Int64(totalSucceeded),
        Int64(totalFailed)
      )
    )
  }

  /// 旧后端估算本地影响条数，供弹窗摘要展示。
  func legacyEstimatedImpact(for mutation: TagMutation) -> (itemsCount: Int, subTagRefCount: Int) {
    let targetSet: Set<String>
    switch mutation {
    case .rename(let from, _):
      targetSet = [from]
    case .merge(let sources, _):
      targetSet = Set(sources)
    case .delete(let tags):
      targetSet = Set(tags)
    }

    var itemsCount = 0
    var subTagRefCount = 0
    for sub in tabStores.subscriptions.subscriptions {
      if (sub.tag ?? []).contains(where: { targetSet.contains($0) }) {
        itemsCount += 1
      }
    }
    for col in tabStores.subscriptions.collections {
      let tagMatched = (col.tag ?? []).contains(where: { targetSet.contains($0) })
      let refMatched = (col.subscriptionTags ?? []).contains(where: { targetSet.contains($0) })
      if tagMatched || refMatched {
        itemsCount += 1
      }
      if refMatched {
        subTagRefCount += 1
      }
    }
    for share in tabStores.shares.shares where includeShares || !tabStores.shares.shares.isEmpty {
      if (share.tag ?? []).contains(where: { targetSet.contains($0) }) {
        itemsCount += 1
      }
    }
    for file in tabStores.files.files {
      if (file.tag ?? []).contains(where: { targetSet.contains($0) }) {
        itemsCount += 1
      }
    }
    for artifact in tabStores.artifacts.artifacts {
      if (artifact.tag ?? []).contains(where: { targetSet.contains($0) }) {
        itemsCount += 1
      }
    }
    return (itemsCount, subTagRefCount)
  }

  private func refreshRemoteSummarySilently() async {
    guard supportsTags, let baseURL, let tagService else { return }
    if let summary = try? await tagService.getTags(baseURL: baseURL) {
      remoteSummaries = summary.globalSummaries
      tabStores.settings.applyRemoteTagSettings(
        tagOrder: summary.tagOrder,
        customTags: summary.customTags,
        remoteSummaries: summary.globalSummaries
      )
    }
  }

  private func broadcastAction(for mutation: TagMutation) -> TagMutationAction {
    switch mutation {
    case .rename(let from, let to):
      .rename(from: from, to: to)
    case .merge(let sources, let target):
      .merge(sources: sources, target: target)
    case .delete(let tags):
      .delete(tags: tags)
    }
  }

  private func successMessage(for mutation: TagMutation, updatedCount: Int) -> String {
    switch mutation {
    case .rename:
      return updatedCount > 0
        ? L10n.tr("重命名成功，已更新 %lld 个条目", Int64(updatedCount))
        : L10n.tr("重命名成功")
    case .merge:
      return updatedCount > 0
        ? L10n.tr("合并成功，已更新 %lld 个条目", Int64(updatedCount))
        : L10n.tr("合并成功")
    case .delete:
      return updatedCount > 0
        ? L10n.tr("删除成功，已更新 %lld 个条目", Int64(updatedCount))
        : L10n.tr("删除成功")
    }
  }
}
