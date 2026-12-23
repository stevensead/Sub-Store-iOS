import Foundation

/// 全局搜索范围筛选：全部、订阅（单条+组合）、文件、分发（分享+同步产物）。
enum GlobalSearchScope: String, CaseIterable, Identifiable, Sendable {
  case all
  case subscriptions
  case files
  case distribution

  var id: Self { self }

  var title: String {
    switch self {
    case .all: L10n.tr("全部")
    case .subscriptions: L10n.tr("订阅")
    case .files: L10n.tr("文件")
    case .distribution: L10n.tr("分发")
    }
  }
}

/// 跨模块全局搜索纯匹配器（覆盖订阅、组合订阅、文件、分享与同步产物）。
enum GlobalSearchMatcher {
  nonisolated static func normalizedQuery(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  nonisolated static func filterSubscriptions(
    _ items: [Subscription],
    query: String
  ) -> [Subscription] {
    let keyword = normalizedQuery(query)
    guard !keyword.isEmpty else { return [] }
    return items.filter { sub in
      sub.name.localizedCaseInsensitiveContains(keyword)
        || (sub.displayName?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (sub.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (sub.url?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (sub.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
  }

  nonisolated static func filterCollections(
    _ items: [Collection],
    query: String
  ) -> [Collection] {
    let keyword = normalizedQuery(query)
    guard !keyword.isEmpty else { return [] }
    return items.filter { col in
      col.name.localizedCaseInsensitiveContains(keyword)
        || (col.displayName?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (col.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (col.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
        || col.subscriptions.contains { $0.localizedCaseInsensitiveContains(keyword) }
        || (col.subscriptionTags ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
  }

  nonisolated static func filterFiles(
    _ items: [FileDefinition],
    query: String
  ) -> [FileDefinition] {
    let keyword = normalizedQuery(query)
    guard !keyword.isEmpty else { return [] }
    return items.filter { file in
      file.name.localizedCaseInsensitiveContains(keyword)
        || file.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (file.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (file.sourceName?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (file.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
  }

  nonisolated static func filterShares(
    _ items: [ShareRecord],
    query: String
  ) -> [ShareRecord] {
    let keyword = normalizedQuery(query)
    guard !keyword.isEmpty else { return [] }
    return items.filter { share in
      share.name.localizedCaseInsensitiveContains(keyword)
        || share.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (share.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (share.token?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (share.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
  }

  nonisolated static func filterArtifacts(
    _ items: [Artifact],
    query: String
  ) -> [Artifact] {
    let keyword = normalizedQuery(query)
    guard !keyword.isEmpty else { return [] }
    return items.filter { artifact in
      artifact.name.localizedCaseInsensitiveContains(keyword)
        || artifact.displayTitle.localizedCaseInsensitiveContains(keyword)
        || (artifact.remark?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (artifact.source?.localizedCaseInsensitiveContains(keyword) ?? false)
        || (artifact.platform?.title.localizedCaseInsensitiveContains(keyword) ?? false)
        || (artifact.platform?.rawValue.localizedCaseInsensitiveContains(keyword) ?? false)
        || (artifact.tag ?? []).contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
  }

  /// 汇总全模块可用标签，供搜索空态展示一键按标签搜索建议。
  nonisolated static func suggestedTags(
    subscriptions: [Subscription],
    collections: [Collection],
    files: [FileDefinition],
    shares: [ShareRecord],
    artifacts: [Artifact],
    limit: Int = 16
  ) -> [String] {
    let merged = orderedUniqueTags(
      subscriptions.map { $0.tag ?? [] }
        + collections.map { $0.tag ?? [] }
        + files.map { $0.tag ?? [] }
        + shares.map { $0.tag ?? [] }
        + artifacts.map { $0.tag ?? [] }
    )
    return Array(merged.prefix(max(0, limit)))
  }
}
