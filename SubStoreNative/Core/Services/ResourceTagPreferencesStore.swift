import Foundation
import Observation

/// 本地标签排序与预设标签持久化仓库：
/// Sub-Store 后端不提供独立标签实体或标签排序接口，本仓库按「后端连接上下文 × 模块作用域」
/// 持久化用户自定义的标签展示顺序与尚未绑定资源的本地预设标签。
@MainActor
@Observable
final class ResourceTagPreferencesStore {
  static let shared = ResourceTagPreferencesStore()

  struct ScopeState: Codable, Equatable, Sendable {
    var order: [String] = []
    var customTags: [String] = []
  }

  /// 每次变更递增，驱动观察本仓库的所有 Store / View 即时刷新标签顺序。
  private(set) var revision: Int = 0

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let storageKey: String
  @ObservationIgnored private var cache: [String: ScopeState]

  init(
    defaults: UserDefaults = .standard,
    storageKey: String = "substore.resource-tags.preferences.v1"
  ) {
    self.defaults = defaults
    self.storageKey = storageKey
    if let data = defaults.data(forKey: storageKey),
      let decoded = try? JSONDecoder().decode([String: ScopeState].self, from: data)
    {
      self.cache = decoded
    } else {
      self.cache = [:]
    }
  }

  /// 返回结合本地自定义排序与本地预设标签后的完整有序标签列表。
  func orderedTags(
    for scope: ResourceTagScope,
    contextID: String?,
    discovered: [String]
  ) -> [String] {
    _ = revision
    let state = scopeState(for: scope, contextID: contextID)
    return ResourceTags.orderedTags(
      discovered: discovered,
      customTags: state.customTags,
      customOrder: state.order
    )
  }

  /// 返回用户在该作用域下创建的本地预设标签列表。
  func customTags(for scope: ResourceTagScope, contextID: String?) -> [String] {
    _ = revision
    return scopeState(for: scope, contextID: contextID).customTags
  }

  /// 当前作用域是否设置了自定义标签顺序（且与默认顺序不同时可用于显示「恢复默认顺序」）。
  func hasCustomOrder(
    for scope: ResourceTagScope,
    contextID: String?,
    discovered: [String]
  ) -> Bool {
    _ = revision
    let state = scopeState(for: scope, contextID: contextID)
    guard !state.order.isEmpty else { return false }
    let defaultOrder = orderedUniqueTags([discovered, state.customTags])
    let currentOrder = ResourceTags.orderedTags(
      discovered: discovered,
      customTags: state.customTags,
      customOrder: state.order
    )
    return currentOrder != defaultOrder
  }

  /// 保存用户拖拽后的标签顺序。
  func saveOrder(_ tags: [String], for scope: ResourceTagScope, contextID: String?) {
    var state = scopeState(for: scope, contextID: contextID)
    state.order = orderedUniqueTags([tags])
    updateState(state, for: scope, contextID: contextID)
  }

  /// 恢复该作用域标签为默认顺序（按后端资源首次出现顺序）。
  func resetOrder(for scope: ResourceTagScope, contextID: String?) {
    var state = scopeState(for: scope, contextID: contextID)
    guard !state.order.isEmpty else { return }
    state.order = []
    updateState(state, for: scope, contextID: contextID)
  }

  /// 记录本地新建标签，使其即使暂未绑定任何资源也能持久展示在标签管理、筛选栏与编辑器候选中。
  func addCustomTag(_ rawTag: String, for scope: ResourceTagScope, contextID: String?) {
    guard let tag = ResourceTags.normalizeSingle(rawTag) else { return }
    var state = scopeState(for: scope, contextID: contextID)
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
      updateState(state, for: scope, contextID: contextID)
    }
  }

  /// 重命名（或合并）标签时同步维护本地自定义顺序与预设标签集合，保持标签原有槽位。
  func renameTag(
    from oldTag: String,
    to newTag: String,
    for scope: ResourceTagScope,
    contextID: String?
  ) {
    guard let normalizedNew = ResourceTags.normalizeSingle(newTag), oldTag != normalizedNew else {
      return
    }
    var state = scopeState(for: scope, contextID: contextID)
    let nextOrder = ResourceTags.replacing(oldTag, with: normalizedNew, in: state.order)
    let nextCustom = ResourceTags.replacing(oldTag, with: normalizedNew, in: state.customTags)
    if nextOrder != state.order || nextCustom != state.customTags {
      state.order = nextOrder
      state.customTags = nextCustom
      updateState(state, for: scope, contextID: contextID)
    }
  }

  /// 全局删除标签时，将其从本地自定义顺序与预设标签中一并清除。
  func removeTag(_ tag: String, for scope: ResourceTagScope, contextID: String?) {
    var state = scopeState(for: scope, contextID: contextID)
    let nextOrder = ResourceTags.removing(tag, from: state.order)
    let nextCustom = ResourceTags.removing(tag, from: state.customTags)
    if nextOrder != state.order || nextCustom != state.customTags {
      state.order = nextOrder
      state.customTags = nextCustom
      updateState(state, for: scope, contextID: contextID)
    }
  }

  /// 清理某上下文下的所有本地标签偏好（主要用于测试或重置）。
  func clearAll() {
    cache = [:]
    defaults.removeObject(forKey: storageKey)
    revision &+= 1
  }

  private func key(for scope: ResourceTagScope, contextID: String?) -> String {
    let trimmed = contextID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let bucket = trimmed.isEmpty ? "default" : trimmed
    return "\(bucket)::\(scope.rawValue)"
  }

  private func scopeState(for scope: ResourceTagScope, contextID: String?) -> ScopeState {
    cache[key(for: scope, contextID: contextID)] ?? ScopeState()
  }

  private func updateState(
    _ state: ScopeState,
    for scope: ResourceTagScope,
    contextID: String?
  ) {
    let storageEntryKey = key(for: scope, contextID: contextID)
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
