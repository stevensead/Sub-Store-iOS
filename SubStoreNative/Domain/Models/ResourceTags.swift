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

/// 兼容后端历史逗号分隔字符串、普通字符串数组或包含非字符串脏元素的 `tag` / `subscriptionTags` 解码工具。
extension KeyedDecodingContainer {
  nonisolated func decodeFlexibleTagsIfPresent(forKey key: Key) throws -> [String]? {
    guard contains(key) else { return nil }
    if try decodeNil(forKey: key) {
      return nil
    }
    if let list = try? decode([String].self, forKey: key) {
      return orderedUniqueTags([list])
    }
    if let raw = try? decode(String.self, forKey: key) {
      return ResourceTags.parse(raw)
    }
    if let dynamicList = try? decode([JSONValue].self, forKey: key) {
      let strings = dynamicList.compactMap { item -> String? in
        if case .string(let text) = item { return text }
        return nil
      }
      return orderedUniqueTags([strings])
    }
    return nil
  }
}

/// 资源标签模块作用域，用于标签统计徽章、跨模块复用与单模块入口标识。
enum ResourceTagScope: String, CaseIterable, Codable, Hashable, Sendable {
  case subscriptions
  case shares
  case files
  case artifacts

  var title: String {
    switch self {
    case .subscriptions: L10n.tr("订阅")
    case .files: L10n.tr("文件")
    case .artifacts: L10n.tr("同步产物")
    case .shares: L10n.tr("分享")
    }
  }

  /// 紧凑徽章文案（与 Web 端 `tagManage.modules.*` 对齐）。
  var compactBadgeTitle: String {
    switch self {
    case .subscriptions: L10n.tr("订阅")
    case .shares: L10n.tr("分享")
    case .files: L10n.tr("文件")
    case .artifacts: L10n.tr("同步")
    }
  }
}

/// 后端 `/api/tags*` 路由使用的原始作用域标识（与 `backend/src/utils/tags.js` 的 `TAG_SCOPES` 严格一致）。
enum BackendTagScope: String, Codable, CaseIterable, Hashable, Sendable {
  case subs
  case collections
  case shares
  case files
  case artifacts

  var displayTitle: String {
    switch self {
    case .subs: L10n.tr("订阅")
    case .collections: L10n.tr("组合订阅")
    case .shares: L10n.tr("分享")
    case .files: L10n.tr("文件")
    case .artifacts: L10n.tr("同步")
    }
  }
}

/// 跨模块标签计数结构（与 Web 端 `TagModuleCounts` 对齐）。
struct GlobalTagModuleCounts: Equatable, Hashable, Sendable {
  var subs: Int = 0
  var collections: Int = 0
  var subscriptionTags: Int = 0
  var shares: Int = 0
  var files: Int = 0
  var artifacts: Int = 0

  var subCol: Int { subs + collections }
  var totalCount: Int { subs + collections + shares + files + artifacts }

  func count(for scope: ResourceTagScope) -> Int {
    switch scope {
    case .subscriptions: subCol
    case .shares: shares
    case .files: files
    case .artifacts: artifacts
    }
  }
}

/// 单个全局标签的聚合统计条目。
struct GlobalTagSummaryItem: Identifiable, Equatable, Hashable, Sendable {
  var id: String { name }
  let name: String
  var counts: GlobalTagModuleCounts

  var totalCount: Int { counts.totalCount }
  var isUnused: Bool { totalCount == 0 && counts.subscriptionTags == 0 }
}

/// 跨模块标签复用候选项（供 `ResourceTagPickerSheet` 展示来源模块徽章）。
struct CrossModuleTagOption: Identifiable, Equatable, Hashable, Sendable {
  var id: String { name }
  let name: String
  let scopes: [ResourceTagScope]
}

/// 全局标签原子变更操作定义（对应 `/api/tags/preview` 与 `/api/tags/{rename,merge,delete}`）。
enum TagMutation: Equatable, Hashable, Sendable {
  case rename(from: String, to: String)
  case merge(sources: [String], target: String)
  case delete(tags: [String])

  var actionKey: String {
    switch self {
    case .rename: "rename"
    case .merge: "merge"
    case .delete: "delete"
    }
  }
}

/// 影响预览中的单条受影响资源记录（必须严格对齐后端 `getTagImpact` 返回字段，便于 `expectedImpact` 精确比对）。
struct TagImpactItem: Codable, Equatable, Hashable, Sendable, Identifiable {
  let scope: BackendTagScope
  let name: String
  let subscriptionTags: Bool?

  var id: String {
    "\(scope.rawValue)|\(name)|\(subscriptionTags == true ? "subTags" : "tag")"
  }

  init(scope: BackendTagScope, name: String, subscriptionTags: Bool? = nil) {
    self.scope = scope
    self.name = name
    self.subscriptionTags = subscriptionTags == true ? true : nil
  }

  private enum CodingKeys: String, CodingKey {
    case scope
    case name
    case subscriptionTags
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(scope, forKey: .scope)
    try container.encode(name, forKey: .name)
    // 后端仅在 subscriptionTags 为 true 时包含此键；encode 必须保持完全一致以通过 lodash isEqual 校验
    if subscriptionTags == true {
      try container.encode(true, forKey: .subscriptionTags)
    }
  }
}

/// 影响预览中的组合订阅成员变动与联动受影响分享清单。
struct TagCollectionImpact: Codable, Equatable, Hashable, Sendable, Identifiable {
  let name: String
  let added: [String]
  let removed: [String]
  let shares: [String]

  var id: String { name }
}

/// `/api/tags/preview` 返回的完整影响范围，同时作为提交时的 `expectedImpact` 透传给后端。
struct TagMutationImpact: Codable, Equatable, Hashable, Sendable {
  let items: [TagImpactItem]
  let collections: [TagCollectionImpact]

  var subscriptionTagRefCount: Int {
    items.filter { $0.subscriptionTags == true }.count
  }

  var groupedItems: [(scope: BackendTagScope, names: [String])] {
    var buckets: [BackendTagScope: [String]] = [:]
    var order: [BackendTagScope] = []
    for item in items {
      if buckets[item.scope] == nil {
        order.append(item.scope)
        buckets[item.scope] = []
      }
      buckets[item.scope]?.append(item.name)
    }
    return order.compactMap { scope in
      guard let names = buckets[scope] else { return nil }
      return (scope: scope, names: names)
    }
  }
}

/// `GET /api/tags` 响应模型。
struct RemoteTagsSummaryResponse: Decodable, Equatable, Sendable {
  let tags: [RemoteTagSummaryItem]
  let tagOrder: [String]
  let customTags: [String]

  private enum CodingKeys: String, CodingKey {
    case tags
    case tagOrder
    case customTags
  }

  init(tags: [RemoteTagSummaryItem], tagOrder: [String], customTags: [String]) {
    self.tags = tags
    self.tagOrder = tagOrder
    self.customTags = customTags
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    tags = (try? container.decode([RemoteTagSummaryItem].self, forKey: .tags)) ?? []
    tagOrder = (try container.decodeFlexibleTagsIfPresent(forKey: .tagOrder)) ?? []
    customTags = (try container.decodeFlexibleTagsIfPresent(forKey: .customTags)) ?? []
  }

  var globalSummaries: [GlobalTagSummaryItem] {
    tags.map { item in
      GlobalTagSummaryItem(
        name: item.name,
        counts: GlobalTagModuleCounts(
          subs: item.modules.subs,
          collections: item.modules.collections,
          subscriptionTags: item.subscriptionTagRefs,
          shares: item.modules.shares,
          files: item.modules.files,
          artifacts: item.modules.artifacts
        )
      )
    }
  }
}

struct RemoteTagSummaryItem: Decodable, Equatable, Sendable {
  let name: String
  let count: Int
  let modules: RemoteTagModuleCounts
  let subscriptionTagRefs: Int
}

struct RemoteTagModuleCounts: Decodable, Equatable, Sendable {
  let subs: Int
  let collections: Int
  let shares: Int
  let files: Int
  let artifacts: Int
}

/// `POST /api/tags` 响应模型。
struct TagCreateResponse: Decodable, Equatable, Sendable {
  let tag: String
  let customTags: [String]
  let tagOrder: [String]

  private enum CodingKeys: String, CodingKey {
    case tag
    case customTags
    case tagOrder
  }

  init(tag: String, customTags: [String], tagOrder: [String]) {
    self.tag = tag
    self.customTags = customTags
    self.tagOrder = tagOrder
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    tag = try container.decode(String.self, forKey: .tag)
    customTags = (try container.decodeFlexibleTagsIfPresent(forKey: .customTags)) ?? []
    tagOrder = (try container.decodeFlexibleTagsIfPresent(forKey: .tagOrder)) ?? []
  }
}

/// `POST /api/tags/{rename,merge,delete}` 响应中的分模块更新计数。
struct TagMutationUpdatedCounts: Decodable, Equatable, Sendable {
  let subs: Int
  let collections: Int
  let subscriptionTags: Int
  let shares: Int
  let files: Int
  let artifacts: Int
}

/// `POST /api/tags/{rename,merge,delete}` 响应模型。
struct TagMutationResponse: Decodable, Equatable, Sendable {
  let action: String
  let from: String?
  let to: String?
  let sources: [String]?
  let target: String?
  let tags: [String]?
  let scopes: [BackendTagScope]
  let updatedCounts: TagMutationUpdatedCounts
  let totalUpdated: Int
  let tagOrder: [String]
  let customTags: [String]

  private enum CodingKeys: String, CodingKey {
    case action, from, to, sources, target, tags, scopes, updatedCounts, totalUpdated
    case tagOrder, customTags
  }

  init(
    action: String,
    from: String? = nil,
    to: String? = nil,
    sources: [String]? = nil,
    target: String? = nil,
    tags: [String]? = nil,
    scopes: [BackendTagScope] = BackendTagScope.allCases,
    updatedCounts: TagMutationUpdatedCounts = TagMutationUpdatedCounts(
      subs: 0,
      collections: 0,
      subscriptionTags: 0,
      shares: 0,
      files: 0,
      artifacts: 0
    ),
    totalUpdated: Int = 0,
    tagOrder: [String] = [],
    customTags: [String] = []
  ) {
    self.action = action
    self.from = from
    self.to = to
    self.sources = sources
    self.target = target
    self.tags = tags
    self.scopes = scopes
    self.updatedCounts = updatedCounts
    self.totalUpdated = totalUpdated
    self.tagOrder = tagOrder
    self.customTags = customTags
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    action = try container.decode(String.self, forKey: .action)
    from = try container.decodeIfPresent(String.self, forKey: .from)
    to = try container.decodeIfPresent(String.self, forKey: .to)
    sources = try container.decodeFlexibleTagsIfPresent(forKey: .sources)
    target = try container.decodeIfPresent(String.self, forKey: .target)
    tags = try container.decodeFlexibleTagsIfPresent(forKey: .tags)
    scopes =
      (try? container.decode([BackendTagScope].self, forKey: .scopes)) ?? BackendTagScope.allCases
    updatedCounts =
      (try? container.decode(TagMutationUpdatedCounts.self, forKey: .updatedCounts))
      ?? TagMutationUpdatedCounts(
        subs: 0,
        collections: 0,
        subscriptionTags: 0,
        shares: 0,
        files: 0,
        artifacts: 0
      )
    totalUpdated = (try? container.decode(Int.self, forKey: .totalUpdated)) ?? 0
    tagOrder = (try container.decodeFlexibleTagsIfPresent(forKey: .tagOrder)) ?? []
    customTags = (try container.decodeFlexibleTagsIfPresent(forKey: .customTags)) ?? []
  }
}

/// `POST /api/tags/order` 响应模型。
struct TagOrderResponse: Decodable, Equatable, Sendable {
  let tagOrder: [String]

  private enum CodingKeys: String, CodingKey {
    case tagOrder
  }

  init(tagOrder: [String]) {
    self.tagOrder = tagOrder
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    tagOrder = (try container.decodeFlexibleTagsIfPresent(forKey: .tagOrder)) ?? []
  }
}

/// 单个可被标签关联的资源摘要，供标签详情关联绑定视图展示与批量勾选。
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

/// 各资源模块 Store 实现的统一标签管理协议，供 `ResourceTagManagementSheet` 复用与旧后端兜底。
@MainActor
protocol ResourceTagManageable: AnyObject {
  var tagScope: ResourceTagScope { get }
  var tags: [String] { get }
  var hasCustomTagOrder: Bool { get }
  var tagBindableResources: [ResourceTagBindableResource] { get }

  func selectTagFilter(_ tag: String)
  func reorderTags(from offsets: IndexSet, to destination: Int)
  func resetTagOrder()
  func createTag(_ rawTag: String, assigningTo resourceIDs: Set<String>) async
    -> ResourceTagMutationResult
  func renameTag(from oldTag: String, to rawNewTag: String) async -> ResourceTagMutationResult
  func mergeTags(sources: [String], into target: String) async -> ResourceTagMutationResult
  func deleteTag(_ tag: String) async -> ResourceTagMutationResult
  func updateTagAssignments(for tag: String, assignedResourceIDs: Set<String>) async
    -> ResourceTagMutationResult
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
  nonisolated static func replacing(_ oldTag: String, with newTag: String, in tags: [String])
    -> [String]
  {
    replacing(sources: [oldTag], with: newTag, in: tags)
  }

  /// 在单个资源的标签数组中将多个 `sources` 替换为 `target`，保序并自动去重。
  nonisolated static func replacing(
    sources: [String],
    with target: String,
    in tags: [String]
  ) -> [String] {
    let sourceSet = Set(sources)
    var seen = Set<String>()
    var result: [String] = []
    for raw in tags {
      let candidate = sourceSet.contains(raw) ? target : raw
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
    removing(tags: [target], from: tags)
  }

  /// 在单个资源的标签数组中批量移除 `targets`，保序去重。
  nonisolated static func removing(tags targets: [String], from tags: [String]) -> [String] {
    let targetSet = Set(targets)
    var seen = Set<String>()
    var result: [String] = []
    for raw in tags {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, !targetSet.contains(trimmed) else { continue }
      if seen.insert(trimmed).inserted {
        result.append(trimmed)
      }
    }
    return result
  }

  /// 根据 `TagMutation` 对标签数组执行本地等价转换（与后端/前端 `transformTags` 完全一致）。
  nonisolated static func transform(_ tags: [String], mutation: TagMutation) -> [String] {
    switch mutation {
    case .rename(let from, let to):
      replacing(from, with: to, in: tags)
    case .merge(let sources, let target):
      replacing(sources: sources, with: target, in: tags)
    case .delete(let removed):
      removing(tags: removed, from: tags)
    }
  }

  /// 根据 `TagMutation` 对逗号分隔的编辑器草稿标签文本执行等价转换。
  nonisolated static func transformString(_ text: String, mutation: TagMutation) -> String {
    let current = parse(text)
    guard !current.isEmpty else { return text }
    let next = transform(current, mutation: mutation)
    guard next != current else { return text }
    return format(next)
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

  /// 合并发现的标签与预设标签，并应用全局自定义排序：
  /// - `customOrder` 中仍存在的标签排在最前，严格遵循全局顺序；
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

  /// 聚合全模块资源标签统计并应用全局 `tagOrder`（对齐 Web `buildTagSummaries`）。
  nonisolated static func buildGlobalSummaries(
    subscriptions: [Subscription],
    collections: [Collection],
    shares: [ShareRecord],
    files: [FileDefinition],
    artifacts: [Artifact],
    tagOrder: [String],
    customTags: [String],
    includeShares: Bool = true
  ) -> [GlobalTagSummaryItem] {
    var map: [String: GlobalTagSummaryItem] = [:]
    var discoveredOrder: [String] = []

    func ensureEntry(_ raw: String) -> String? {
      let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !tag.isEmpty else { return nil }
      if map[tag] == nil {
        discoveredOrder.append(tag)
        map[tag] = GlobalTagSummaryItem(name: tag, counts: GlobalTagModuleCounts())
      }
      return tag
    }

    for sub in subscriptions {
      for tag in orderedUniqueTags([sub.tag ?? []]) {
        guard let key = ensureEntry(tag) else { continue }
        map[key]?.counts.subs += 1
      }
    }

    for col in collections {
      for tag in orderedUniqueTags([col.tag ?? []]) {
        guard let key = ensureEntry(tag) else { continue }
        map[key]?.counts.collections += 1
      }
      for subTag in orderedUniqueTags([col.subscriptionTags ?? []]) {
        guard let key = ensureEntry(subTag) else { continue }
        map[key]?.counts.subscriptionTags += 1
      }
    }

    if includeShares || !shares.isEmpty {
      for share in shares {
        for tag in orderedUniqueTags([share.tag ?? []]) {
          guard let key = ensureEntry(tag) else { continue }
          map[key]?.counts.shares += 1
        }
      }
    }

    for file in files {
      for tag in orderedUniqueTags([file.tag ?? []]) {
        guard let key = ensureEntry(tag) else { continue }
        map[key]?.counts.files += 1
      }
    }

    for artifact in artifacts {
      for tag in orderedUniqueTags([artifact.tag ?? []]) {
        guard let key = ensureEntry(tag) else { continue }
        map[key]?.counts.artifacts += 1
      }
    }

    for custom in orderedUniqueTags([customTags]) {
      _ = ensureEntry(custom)
    }

    let sortedNames = orderedTags(
      discovered: discoveredOrder,
      customTags: [],
      customOrder: tagOrder
    )
    return sortedNames.compactMap { map[$0] }
  }

  /// 基于全局摘要拆分「当前模块标签」与「其他模块已有标签」（对齐 Web `collectCrossModuleTags`）。
  nonisolated static func collectCrossModuleTags(
    currentScope: ResourceTagScope,
    summaries: [GlobalTagSummaryItem],
    includeShares: Bool = true,
    includeOtherModules: Bool = true
  ) -> (currentTags: [String], otherTags: [CrossModuleTagOption], allOrderedTags: [String]) {
    var currentTags: [String] = []
    var otherTags: [CrossModuleTagOption] = []

    for summary in summaries {
      let inCurrent: Bool =
        switch currentScope {
        case .subscriptions:
          summary.counts.subCol > 0 || summary.counts.subscriptionTags > 0
        case .shares:
          summary.counts.shares > 0
        case .files:
          summary.counts.files > 0
        case .artifacts:
          summary.counts.artifacts > 0
        }

      if inCurrent || (summary.isUnused && includeOtherModules) {
        currentTags.append(summary.name)
        continue
      }

      guard includeOtherModules else { continue }

      var scopes: [ResourceTagScope] = []
      if summary.counts.subCol > 0 || summary.counts.subscriptionTags > 0 {
        scopes.append(.subscriptions)
      }
      if (includeShares || summary.counts.shares > 0) && summary.counts.shares > 0 {
        scopes.append(.shares)
      }
      if summary.counts.files > 0 {
        scopes.append(.files)
      }
      if summary.counts.artifacts > 0 {
        scopes.append(.artifacts)
      }

      if !scopes.isEmpty {
        otherTags.append(CrossModuleTagOption(name: summary.name, scopes: scopes))
      }
    }

    return (
      currentTags: currentTags,
      otherTags: otherTags,
      allOrderedTags: summaries.map(\.name)
    )
  }
}
