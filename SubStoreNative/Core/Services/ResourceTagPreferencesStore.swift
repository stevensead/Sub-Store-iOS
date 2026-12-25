import Foundation
import Observation

/// 全局标签排序与预设标签偏好仓库（与 Sub-Store 2.46.0 / Front-End 2.35.0 对齐）：
/// - 按后端连接上下文 `contextID` 统一维护全局 `tagOrder` 与 `customTags`，所有模块（含归档页）共享同一排序作用域；
/// - 以服务端 `settings.tagOrder` / `settings.customTags` 与 `/api/tags*` 返回为单一事实来源，本地 UserDefaults 仅作离线缓存与旧后端兜底。
@MainActor
@Observable
final class ResourceTagPreferencesStore {
  static let shared = ResourceTagPreferencesStore()

  struct GlobalState: Codable, Equatable, Sendable {
    var order: [String] = []
    var customTags: [String] = []
  }

  /// 每次变更递增，驱动观察本仓库的所有 Store / View 即时刷新标签顺序。
  private(set) var revision: Int = 0

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let storageKey: String
  @ObservationIgnored private var cache: [String: GlobalState]

  init(
    defaults: UserDefaults = .standard,
    storageKey: String = "substore.resource-tags.global.v2"
  ) {
    self.defaults = defaults
    self.storageKey = storageKey
    if let data = defaults.data(forKey: storageKey),
      let decoded = try? JSONDecoder().decode([String: GlobalState].self, from: data)
    {
      self.cache = decoded
    } else {
      self.cache = [:]
    }
  }

  /// 以服务端返回的全局 `tagOrder` 与 `customTags` 为单一事实来源覆盖本地缓存。
  func syncFromServer(
    tagOrder: [String],
    customTags: [String],
    contextID: String?
  ) {
    let next = GlobalState(
      order: orderedUniqueTags([tagOrder]),
      customTags: orderedUniqueTags([customTags])
    )
    let current = globalState(for: contextID)
    guard next != current else { return }
    updateState(next, for: contextID)
  }

  /// 仅更新全局 `tagOrder`（例如 `POST /api/tags/order` 返回后）。
  func syncTagOrderFromServer(_ tagOrder: [String], contextID: String?) {
    var state = globalState(for: contextID)
    let normalized = orderedUniqueTags([tagOrder])
    guard state.order != normalized else { return }
    state.order = normalized
    updateState(state, for: contextID)
  }

  /// 当前上下文的全局 `tagOrder`。
  func tagOrder(contextID: String?) -> [String] {
    _ = revision
    return globalState(for: contextID).order
  }

  /// 当前上下文的全局 `customTags`。
  func customTags(contextID: String?) -> [String] {
    _ = revision
    return globalState(for: contextID).customTags
  }

  /// 兼容按模块查询的旧调用签名，统一返回当前上下文的全局预设标签。
  func customTags(for scope: ResourceTagScope, contextID: String?) -> [String] {
    _ = scope
    return customTags(contextID: contextID)
  }

  /// 返回应用全局 `tagOrder` 后的完整有序标签列表。
  /// - `includeCustomTags`: 模块列表与选择器可包含全局预设标签；归档页传 `false` 仅排序归档条目中实际存在的标签。
  func orderedTags(
    contextID: String?,
    discovered: [String],
    includeCustomTags: Bool = true
  ) -> [String] {
    _ = revision
    let state = globalState(for: contextID)
    return ResourceTags.orderedTags(
      discovered: discovered,
      customTags: includeCustomTags ? state.customTags : [],
      customOrder: state.order
    )
  }

  /// 兼容按模块签名的统一全局排序入口（所有模块共享全局 `tagOrder`）。
  func orderedTags(
    for scope: ResourceTagScope,
    contextID: String?,
    discovered: [String]
  ) -> [String] {
    _ = scope
    return orderedTags(contextID: contextID, discovered: discovered, includeCustomTags: true)
  }

  /// 当前上下文是否存在非空的全局自定义排序（且在给定集合下与默认顺序不同时显示重置入口）。
  func hasCustomOrder(
    contextID: String?,
    discovered: [String]? = nil,
    includeCustomTags: Bool = true
  ) -> Bool {
    _ = revision
    let state = globalState(for: contextID)
    guard !state.order.isEmpty else { return false }
    guard let discovered else { return true }
    let customs = includeCustomTags ? state.customTags : []
    let defaultOrder = orderedUniqueTags([discovered, customs])
    let currentOrder = ResourceTags.orderedTags(
      discovered: discovered,
      customTags: customs,
      customOrder: state.order
    )
    return currentOrder != defaultOrder
  }

  func hasCustomOrder(
    for scope: ResourceTagScope,
    contextID: String?,
    discovered: [String]
  ) -> Bool {
    _ = scope
    return hasCustomOrder(contextID: contextID, discovered: discovered, includeCustomTags: true)
  }

  /// 保存全局拖拽后的标签顺序（若仅拖拽某模块子集，则保留其他未出现在该子集中的全局排序标签相对顺序）。
  func saveOrder(_ tags: [String], contextID: String?) {
    var state = globalState(for: contextID)
    let normalized = orderedUniqueTags([tags])
    let normalizedSet = Set(normalized)
    let preservedOthers = state.order.filter { !normalizedSet.contains($0) }
    state.order = normalized + preservedOthers
    updateState(state, for: contextID)
  }

  func saveOrder(_ tags: [String], for scope: ResourceTagScope, contextID: String?) {
    _ = scope
    saveOrder(tags, contextID: contextID)
  }

  /// 直接替换完整的全局 `tagOrder`（全局标签管理页拖拽排序后使用）。
  func replaceGlobalOrder(_ tags: [String], contextID: String?) {
    var state = globalState(for: contextID)
    state.order = orderedUniqueTags([tags])
    updateState(state, for: contextID)
  }

  /// 恢复全局标签为默认顺序。
  func resetOrder(contextID: String?) {
    var state = globalState(for: contextID)
    guard !state.order.isEmpty else { return }
    state.order = []
    updateState(state, for: contextID)
  }

  func resetOrder(for scope: ResourceTagScope, contextID: String?) {
    _ = scope
    resetOrder(contextID: contextID)
  }

  /// 记录新建的全局预设标签；若当前已有自定义全局顺序则追加至末尾。
  func addCustomTag(_ rawTag: String, contextID: String?) {
    guard let tag = ResourceTags.normalizeSingle(rawTag) else { return }
    var state = globalState(for: contextID)
    var changed = false
    if !state.customTags.contains(tag) {
      state.customTags.append(tag)
      changed = true
    }
    if !state.order.isEmpty && !state.order.contains(tag) {
      state.order.append(tag)
      changed = true
    }
    if changed {
      updateState(state, for: contextID)
    }
  }

  func addCustomTag(_ rawTag: String, for scope: ResourceTagScope, contextID: String?) {
    _ = scope
    addCustomTag(rawTag, contextID: contextID)
  }

  /// 对本地全局 `tagOrder` 与 `customTags` 执行与后端语义一致的变更（供旧后端兜底或离线同步使用）。
  func applyMutation(_ mutation: TagMutation, contextID: String?) {
    var state = globalState(for: contextID)
    let nextOrder = ResourceTags.transform(state.order, mutation: mutation)
    let nextCustom = ResourceTags.transform(state.customTags, mutation: mutation)
    if nextOrder != state.order || nextCustom != state.customTags {
      state.order = nextOrder
      state.customTags = nextCustom
      updateState(state, for: contextID)
    }
  }

  /// 重命名（或合并）标签时同步维护全局自定义顺序与预设标签集合，保持标签原有槽位。
  func renameTag(
    from oldTag: String,
    to newTag: String,
    for scope: ResourceTagScope = .subscriptions,
    contextID: String?
  ) {
    _ = scope
    guard let normalizedNew = ResourceTags.normalizeSingle(newTag), oldTag != normalizedNew else {
      return
    }
    applyMutation(.rename(from: oldTag, to: normalizedNew), contextID: contextID)
  }

  /// 合并多个源标签到目标标签时同步维护全局自定义顺序与预设标签集合。
  func mergeTags(
    sources: [String],
    into target: String,
    contextID: String?
  ) {
    guard let normalizedTarget = ResourceTags.normalizeSingle(target) else { return }
    let normalizedSources = orderedUniqueTags([sources]).filter { $0 != normalizedTarget }
    guard !normalizedSources.isEmpty else { return }
    applyMutation(
      .merge(sources: normalizedSources, target: normalizedTarget), contextID: contextID)
  }

  /// 全局删除标签时，将其从全局自定义顺序与预设标签中一并清除。
  func removeTag(_ tag: String, for scope: ResourceTagScope = .subscriptions, contextID: String?) {
    _ = scope
    applyMutation(.delete(tags: [tag]), contextID: contextID)
  }

  /// 清理全部本地标签偏好缓存（主要用于测试或重置）。
  func clearAll() {
    cache = [:]
    defaults.removeObject(forKey: storageKey)
    revision &+= 1
  }

  private func key(for contextID: String?) -> String {
    let trimmed = contextID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? "default" : trimmed
  }

  private func globalState(for contextID: String?) -> GlobalState {
    cache[key(for: contextID)] ?? GlobalState()
  }

  private func updateState(_ state: GlobalState, for contextID: String?) {
    let storageEntryKey = key(for: contextID)
    if state.order.isEmpty && state.customTags.isEmpty {
      cache.removeValue(forKey: storageEntryKey)
    } else {
      cache[storageEntryKey] = state
    }
    if let data = try? JSONEncoder().encode(cache) {
      defaults.set(data, forKey: storageKey)
    }
    revision &+= 1
  }
}
