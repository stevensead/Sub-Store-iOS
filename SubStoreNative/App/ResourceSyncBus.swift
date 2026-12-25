import Foundation
import Observation

/// 触发跨 Tab 同步信号的发起模块标识：用于避免模块自身已完成本地内存更新后再自我标脏。
enum ResourceSyncSource: Equatable, Sendable {
  case subscriptions
  case files
  case artifacts
  case shares
}

/// 跨模块全局标签变更动作（用于通知各 Store 与已打开编辑器实时同步草稿与筛选器）。
enum TagMutationAction: Equatable, Sendable {
  case create(tag: String)
  case rename(from: String, to: String)
  case merge(sources: [String], target: String)
  case delete(tags: [String])
  case reorder(tagOrder: [String])

  /// 转换为对应的 `TagMutation`（`create` / `reorder` 不影响条目内标签，返回 `nil`）。
  var tagMutation: TagMutation? {
    switch self {
    case .rename(let from, let to):
      .rename(from: from, to: to)
    case .merge(let sources, let target):
      .merge(sources: sources, target: target)
    case .delete(let tags):
      .delete(tags: tags)
    case .create, .reorder:
      nil
    }
  }
}

/// 标签变更广播事件载荷。
struct TagMutationBroadcast: Equatable, Sendable {
  let revision: Int
  let action: TagMutationAction
  let scopes: Set<ResourceTagScope>
}

/// 跨 Tab 轻量级资源修订号总线：
/// 任一模块完成创建、编辑、重命名、克隆、删除、恢复或全局标签变更后递增对应 revision，
/// 其他模块（含已打开编辑器草稿、筛选器与分发来源列表）自动即时响应。
@MainActor
@Observable
final class ResourceSyncBus {
  private(set) var subscriptionsRevision: Int = 0
  private(set) var filesRevision: Int = 0
  private(set) var artifactsRevision: Int = 0
  private(set) var sharesRevision: Int = 0
  private(set) var tagMutationRevision: Int = 0

  private(set) var lastSubscriptionsSource: ResourceSyncSource?
  private(set) var lastFilesSource: ResourceSyncSource?
  private(set) var lastArtifactsSource: ResourceSyncSource?
  private(set) var lastSharesSource: ResourceSyncSource?
  private(set) var lastTagMutation: TagMutationBroadcast?

  func notifySubscriptionsChanged(source: ResourceSyncSource? = nil) {
    lastSubscriptionsSource = source
    subscriptionsRevision &+= 1
  }

  func notifyFilesChanged(source: ResourceSyncSource? = nil) {
    lastFilesSource = source
    filesRevision &+= 1
  }

  func notifyArtifactsChanged(source: ResourceSyncSource? = nil) {
    lastArtifactsSource = source
    artifactsRevision &+= 1
  }

  func notifySharesChanged(source: ResourceSyncSource? = nil) {
    lastSharesSource = source
    sharesRevision &+= 1
  }

  func notifyAllChanged() {
    lastSubscriptionsSource = nil
    lastFilesSource = nil
    lastArtifactsSource = nil
    lastSharesSource = nil
    subscriptionsRevision &+= 1
    filesRevision &+= 1
    artifactsRevision &+= 1
    sharesRevision &+= 1
  }

  /// 广播全局或局部标签变更事件，驱动所有监听方（含已打开编辑器草稿、各模块筛选器与 Store）实时同步。
  func notifyTagsMutated(
    _ action: TagMutationAction,
    scopes: Set<ResourceTagScope> = Set(ResourceTagScope.allCases)
  ) {
    tagMutationRevision &+= 1
    lastTagMutation = TagMutationBroadcast(
      revision: tagMutationRevision,
      action: action,
      scopes: scopes
    )
  }
}
