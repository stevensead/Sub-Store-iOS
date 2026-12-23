import Foundation

/// 按后端返回数组首次出现顺序保序去重并过滤空字符串，严格对齐官方 Web 前端 JS `Set` 语义，不做字母重排。
nonisolated func orderedUniqueTags(_ lists: [[String]]) -> [String] {
  var seen = Set<String>()
  var result: [String] = []
  for list in lists {
    for tag in list {
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if seen.insert(trimmed).inserted {
        result.append(trimmed)
      }
    }
  }
  return result
}

/// 资源标签模块作用域，用于按模块隔离本地标签排序与预设标签。
enum ResourceTagScope: String, CaseIterable, Codable, Hashable, Sendable {
  case subscriptions
  case files
  case artifacts
  case shares

  var title: String {
    switch self {
    case .subscriptions: L10n.tr("订阅")
    case .files: L10n.tr("文件")
    case .artifacts: L10n.tr("同步产物")
    case .shares: L10n.tr("分享")
    }
  }
}

/// 单个可被标签关联的资源摘要，供全局标签管理弹窗展示与批量绑定。
struct ResourceTagBindableResource: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let subtitle: String?
  let systemImage: String
  let tags: [String]
  /// 组合订阅通过 `subscriptionTags` 动态关联单条订阅的标签列表（非组合订阅为空）。
  let linkedSubscriptionTags: [String]

  init(
    id: String,
    title: String,
    subtitle: String? = nil,
    systemImage: String,
    tags: [String],
    linkedSubscriptionTags: [String] = []
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.systemImage = systemImage
    self.tags = tags
    self.linkedSubscriptionTags = linkedSubscriptionTags
  }
}

/// 全局标签批量操作结果摘要。
struct ResourceTagMutationResult: Equatable, Sendable {
  let succeededCount: Int
  let failedCount: Int
  let message: String

  var isSuccess: Bool { failedCount == 0 }
}

/// 各资源模块 Store 实现的统一标签管理协议，供 `ResourceTagManagementSheet` 复用。
@MainActor
protocol ResourceTagManageable: AnyObject {
  var tagScope: ResourceTagScope { get }
  var tags: [String] { get }
  var hasCustomTagOrder: Bool { get }
  var tagBindableResources: [ResourceTagBindableResource] { get }

  func selectTagFilter(_ tag: String)
  func reorderTags(from offsets: IndexSet, to destination: Int)
  func resetTagOrder()
  func createTag(_ rawTag: String, assigningTo resourceIDs: Set<String>) async -> ResourceTagMutationResult
  func renameTag(from oldTag: String, to rawNewTag: String) async -> ResourceTagMutationResult
  func deleteTag(_ tag: String) async -> ResourceTagMutationResult
  func updateTagAssignments(for tag: String, assignedResourceIDs: Set<String>) async -> ResourceTagMutationResult
}

/// 轻量仅更新 `tag` 的 PATCH 请求体。
struct ResourceTagsPatchPayload: Encodable, Sendable {
  let tag: [String]
}

/// 组合订阅轻量 PATCH 请求体：仅在 `subscriptionTags` 非空参数传入时才编码该键，避免覆盖未修改字段。
struct CollectionTagsPatchPayload: Encodable, Sendable {
  let tag: [String]
  let subscriptionTags: [String]?

  private enum CodingKeys: String, CodingKey {
    case tag
    case subscriptionTags
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(tag, forKey: .tag)
    if let subscriptionTags {
      try container.encode(subscriptionTags, forKey: .subscriptionTags)
    }
  }
}

enum ResourceTags {
  static let maxLength = 30

  nonisolated static func normalizeSingle(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.count <= maxLength, !value.contains(",") else {
      return nil
    }
    return value
  }

  nonisolated static func parse(_ value: String) -> [String] {
    var seen = Set<String>()
    return value.split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  nonisolated static func format(_ tags: [String]) -> String {
    var seen = Set<String>()

    return
      tags
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
      .joined(separator: ", ")
  }

  nonisolated static func merged(_ suggestions: [String], selected: [String]) -> [String] {
    var seen = Set<String>()

    return (selected + suggestions)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  /// 在单个资源的标签数组中将 `oldTag` 替换为 `newTag`，保序并自动去重（支持合并到已有标签）。
  nonisolated static func replacing(_ oldTag: String, with newTag: String, in tags: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for raw in tags {
      let candidate = raw == oldTag ? newTag : raw
      let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if seen.insert(trimmed).inserted {
        result.append(trimmed)
      }
    }
    return result
  }

  /// 在单个资源的标签数组中移除 `target`，保序去重。
  nonisolated static func removing(_ target: String, from tags: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for raw in tags {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, trimmed != target else { continue }
      if seen.insert(trimmed).inserted {
        result.append(trimmed)
      }
    }
    return result
  }

  /// 在单个资源的标签数组中追加 `target`（若已存在则保持原顺序不变）。
  nonisolated static func adding(_ target: String, to tags: [String]) -> [String] {
    guard let normalized = normalizeSingle(target) else {
      return orderedUniqueTags([tags])
    }
    var result = orderedUniqueTags([tags])
    if !result.contains(normalized) {
      result.append(normalized)
    }
    return result
  }

  /// 合并后端发现的标签与本地预设标签，并应用用户的自定义排序：
  /// - `customOrder` 中仍存在的标签排在最前，严格遵循用户拖拽顺序；
  /// - 其余新出现或未排过序的标签按 `discovered` → `customTags` 原顺序追加在后。
  nonisolated static func orderedTags(
    discovered: [String],
    customTags: [String],
    customOrder: [String]
  ) -> [String] {
    let all = orderedUniqueTags([discovered, customTags])
    guard !customOrder.isEmpty else { return all }
    let validSet = Set(all)
    var seen = Set<String>()
    var result: [String] = []
    for tag in customOrder where validSet.contains(tag) {
      if seen.insert(tag).inserted {
        result.append(tag)
      }
    }
    for tag in all where seen.insert(tag).inserted {
      result.append(tag)
    }
    return result
  }
}
