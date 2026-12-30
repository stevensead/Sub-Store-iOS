import Foundation

/// What's New 特性分组类别。
nonisolated enum AppWhatsNewCategory: String, CaseIterable, Sendable {
  case added
  case improved
  case fixed

  var title: String {
    switch self {
    case .added: L10n.tr("新增")
    case .improved: L10n.tr("优化")
    case .fixed: L10n.tr("修复")
    }
  }
}

/// 单条版本新功能介绍。
nonisolated struct AppWhatsNewFeature: Identifiable, Equatable, Sendable {
  let id: String
  let systemImage: String
  let title: String
  let description: String
}

/// 按类别组织的 What's New 分组。
nonisolated struct AppWhatsNewSection: Identifiable, Equatable, Sendable {
  let id: String
  let category: AppWhatsNewCategory
  let items: [AppWhatsNewFeature]
}

/// 单个版本的 What's New 结构化说明。
nonisolated struct AppWhatsNewRelease: Identifiable, Equatable, Sendable {
  let version: String
  let sections: [AppWhatsNewSection]

  var id: String { version }
}

/// 本地内置双语 What's New 结构化目录（纯本地静态结构，离线秒开，全部文案接入 `L10n.tr`）。
nonisolated enum AppWhatsNewCatalog {
  /// 所有已收录版本（按版本号由新到旧排列）。
  static var allReleases: [AppWhatsNewRelease] {
    [
      releaseV1016,
      releaseV1015,
      releaseV1014,
      releaseV1013,
      releaseV1012,
    ]
  }

  /// 按版本号精确查找目录项（自动兼容 `v` 前缀与前后空白）。
  static func release(for rawVersion: String) -> AppWhatsNewRelease? {
    let normalized = SemanticVersionComparator.normalizedVersion(from: rawVersion)
    return allReleases.first {
      SemanticVersionComparator.normalizedVersion(from: $0.version) == normalized
    }
  }

  /// 解析指定版本的 What's New；若当前版本尚未单独收录，则回落到最新已收录条目，确保「本版本新功能」入口永不空白。
  static func resolvedRelease(for rawVersion: String) -> AppWhatsNewRelease {
    release(for: rawVersion) ?? releaseV1016
  }

  private static var releaseV1016: AppWhatsNewRelease {
    AppWhatsNewRelease(
      version: "1.0.16",
      sections: [
        AppWhatsNewSection(
          id: "1.0.16-improved",
          category: .improved,
          items: [
            AppWhatsNewFeature(
              id: "1.0.16-backend-env-autosync",
              systemImage: "arrow.triangle.2.circlepath.circle.fill",
              title: L10n.tr("自动同步后端版本与能力"),
              description: L10n.tr(
                "在刷新后端缓存或应用从后台唤醒回前台时，自动静默重新探测当前后端版本与能力标志，后端升级后无需重启客户端即可实时同步版本号。"
              )
            ),
            AppWhatsNewFeature(
              id: "1.0.16-tag-capability-refresh",
              systemImage: "tag.circle",
              title: L10n.tr("标签管理能力实时解锁"),
              description: L10n.tr(
                "检测到后端升级并新增远程标签能力后，自动加载远程标签摘要并即时启用标签管理入口，同时测试当前后端连接也会同步最新环境信息。"
              )
            ),
          ]
        )
      ]
    )
  }

  private static var releaseV1015: AppWhatsNewRelease {
    AppWhatsNewRelease(
      version: "1.0.15",
      sections: [
        AppWhatsNewSection(
          id: "1.0.15-added",
          category: .added,
          items: [
            AppWhatsNewFeature(
              id: "1.0.15-tsubasa-protocol",
              systemImage: "line.3.horizontal.decrease.circle.fill",
              title: L10n.tr("新增 Tsubasa 代理协议过滤"),
              description: L10n.tr(
                "对齐上游 Sub-Store-Front-End 2.35.1 与 Sub-Store 2.46.2，类型过滤器新增 Tsubasa 协议支持，协议总数增至 31 种并严格保持上游排序。"
              )
            )
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.15-improved",
          category: .improved,
          items: [
            AppWhatsNewFeature(
              id: "1.0.15-dynamic-protocol-count",
              systemImage: "number.circle",
              title: L10n.tr("协议数量动态计数"),
              description: L10n.tr(
                "类型过滤搜索提示与全部协议分组标题升级为动态统计当前受支持协议总数，后续跟随上游新增协议时自动同步，避免计数文案漂移。"
              )
            )
          ]
        ),
      ]
    )
  }

  private static var releaseV1014: AppWhatsNewRelease {
    AppWhatsNewRelease(
      version: "1.0.14",
      sections: [
        AppWhatsNewSection(
          id: "1.0.14-added",
          category: .added,
          items: [
            AppWhatsNewFeature(
              id: "1.0.14-tag-management",
              systemImage: "tag.fill",
              title: L10n.tr("标签集中管理"),
              description: L10n.tr(
                "对齐上游 2.35.0 与 2.46.1 规范，在「设置 → 标签管理」及各资源列表入口统一新建、重命名、合并与删除标签，变更跨模块实时同步。"
              )
            ),
            AppWhatsNewFeature(
              id: "1.0.14-tag-order-preview",
              systemImage: "arrow.up.arrow.down.circle",
              title: L10n.tr("全局排序与影响预览"),
              description: L10n.tr(
                "支持在标签中心自定义全局展示顺序并同步至全部视图；执行重命名、合并或删除前自动预览受影响的订阅、组合、文件、同步与分享数量。"
              )
            ),
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.14-improved",
          category: .improved,
          items: [
            AppWhatsNewFeature(
              id: "1.0.14-tag-reuse-draft",
              systemImage: "arrow.triangle.2.circlepath",
              title: L10n.tr("跨模块标签复用与草稿同步"),
              description: L10n.tr(
                "订阅、组合订阅、文件、云端同步与分享共享统一的标签候选与排序，打开中的编辑草稿也能自动同步标签重命名或删除，避免脏数据提交。"
              )
            ),
            AppWhatsNewFeature(
              id: "1.0.14-tag-legacy-fallback",
              systemImage: "shield.checkered",
              title: L10n.tr("旧后端兼容兜底"),
              description: L10n.tr(
                "自动检测后端 /api/tags 接口支持情况，连接旧版 Sub-Store 后端时平滑回退至本地兼容方案，保证标签编辑与筛选依然稳定可用。"
              )
            ),
          ]
        ),
      ]
    )
  }

  private static var releaseV1013: AppWhatsNewRelease {
    AppWhatsNewRelease(
      version: "1.0.13",
      sections: [
        AppWhatsNewSection(
          id: "1.0.13-added",
          category: .added,
          items: [
            AppWhatsNewFeature(
              id: "1.0.13-github-token",
              systemImage: "key.fill",
              title: L10n.tr("GitHub 更新令牌"),
              description: L10n.tr(
                "支持在「关于 → GitHub 令牌」配置独立个人访问令牌或一键复用当前后端的 GitHub Gist 令牌，将更新检查配额从每小时 60 次提升至 5,000 次，并可随时查看剩余配额与重置时间。"
              )
            ),
            AppWhatsNewFeature(
              id: "1.0.13-update-sheets",
              systemImage: "sparkles",
              title: L10n.tr("新版更新与新功能弹窗"),
              description: L10n.tr(
                "发现新版本与升级后首次打开时，以更清晰的分级说明展示改动内容，并支持在弹窗内直接下载 IPA 安装或前往 GitHub 更新。"
              )
            ),
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.13-improved",
          category: .improved,
          items: [
            AppWhatsNewFeature(
              id: "1.0.13-etag-check",
              systemImage: "bolt.horizontal.circle",
              title: L10n.tr("ETag 零配额更新检查"),
              description: L10n.tr(
                "检查更新自动携带条件请求头，无新版本时命中 304 缓存不消耗 GitHub API 配额，并在触发限流或令牌失效时清晰提示重置时间与配置入口。"
              )
            )
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.13-fixed",
          category: .fixed,
          items: [
            AppWhatsNewFeature(
              id: "1.0.13-platform-form-hardening",
              systemImage: "checkmark.shield",
              title: L10n.tr("平台与表单细节加固"),
              description: L10n.tr(
                "自动拦截 GitLab 令牌避免误发至 GitHub，并加固设置表单行标识防止跨版本视图复用异常。"
              )
            )
          ]
        ),
      ]
    )
  }

  private static var releaseV1012: AppWhatsNewRelease {
    AppWhatsNewRelease(
      version: "1.0.12",
      sections: [
        AppWhatsNewSection(
          id: "1.0.12-added",
          category: .added,
          items: [
            AppWhatsNewFeature(
              id: "1.0.12-bilingual",
              systemImage: "globe",
              title: L10n.tr("全量中英双语即时切换"),
              description: L10n.tr(
                "支持在应用内实时切换简体中文与 English，无需重启即可同步刷新全部页面与弹窗文案。"
              )
            )
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.12-improved",
          category: .improved,
          items: [
            AppWhatsNewFeature(
              id: "1.0.12-language-cleanup",
              systemImage: "textformat.abc",
              title: L10n.tr("精简语言与品牌体验"),
              description: L10n.tr(
                "移除未维护的俄语选项，全仓统一中英双语术语与 Sub-Store 品牌文案，阅读更一致。"
              )
            )
          ]
        ),
        AppWhatsNewSection(
          id: "1.0.12-fixed",
          category: .fixed,
          items: [
            AppWhatsNewFeature(
              id: "1.0.12-form-identity",
              systemImage: "rectangle.stack.badge.checkmark",
              title: L10n.tr("设置表单标识加固"),
              description: L10n.tr(
                "加固分组表单容器的复合行标识，避免跨版本视图复用引发的显示异常。"
              )
            )
          ]
        ),
      ]
    )
  }
}

/// What's New 首次升级展示状态管理与持久化存储（可注入 `UserDefaults` 以支持离线单测）。
nonisolated final class AppWhatsNewStore: @unchecked Sendable {
  static let lastSeenVersionKey = "app.whatsNew.lastSeenVersion"

  /// 历史版本（1.0.12 及更早）留下的常见持久化键，用于识别从旧版升级上来的老用户。
  static let legacyTraceKeys: [String] = [
    "backendProfiles",
    "currentBackendProfileID",
    "app.appearance",
    "app.theme-palette",
    "app.backdrop-mode",
    "app.card-material",
    "app.selected-app-icon",
    "app.language",
    "app.update.last-checked-at",
    "app.update.cached-latest-release",
  ]

  private let defaults: UserDefaults
  private let bypassTestingGuard: Bool

  init(
    defaults: UserDefaults = .standard,
    bypassTestingGuard: Bool = false
  ) {
    self.defaults = defaults
    self.bypassTestingGuard = bypassTestingGuard
  }

  /// 当前是否运行在 XCTest 或 `--ui-testing-*` 自动化测试环境中。
  static var isTestingEnvironment: Bool {
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      return true
    }
    return ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-testing") }
  }

  /// 已看过的新功能版本号。
  var lastSeenVersion: String? {
    let raw = defaults.string(forKey: Self.lastSeenVersionKey)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw, !raw.isEmpty else { return nil }
    return SemanticVersionComparator.normalizedVersion(from: raw)
  }

  /// 检测本机是否存在旧版本使用痕迹（后端配置或历史偏好键）。
  func hasLegacyUsageTrace(hasExistingProfiles: Bool) -> Bool {
    if hasExistingProfiles {
      return true
    }
    return Self.legacyTraceKeys.contains { defaults.object(forKey: $0) != nil }
  }

  /// 在应用冷启动时评估是否应弹出 What's New：
  /// - 已有 `lastSeenVersion` 且当前版本严格更新 → 若目录有该版本内容则返回它；
  /// - 尚无 `lastSeenVersion` 但本机已有历史使用痕迹（旧版升级老用户）→ 若目录有该版本内容则返回它；
  /// - 全新安装（无 `lastSeenVersion` 且无历史痕迹）→ 立即静默写入 `lastSeenVersion = currentVersion` 并返回 `nil`，不打扰首次引导。
  func evaluateLaunch(
    currentVersion: String,
    hasExistingProfiles: Bool
  ) -> AppWhatsNewRelease? {
    if !bypassTestingGuard, Self.isTestingEnvironment {
      return nil
    }

    let normalizedCurrent = SemanticVersionComparator.normalizedVersion(from: currentVersion)
    let catalogRelease = AppWhatsNewCatalog.release(for: normalizedCurrent)

    if let lastSeen = lastSeenVersion {
      guard SemanticVersionComparator.isNewer(normalizedCurrent, than: lastSeen) else {
        return nil
      }
      if let catalogRelease {
        return catalogRelease
      }
      markSeen(version: normalizedCurrent)
      return nil
    }

    if hasLegacyUsageTrace(hasExistingProfiles: hasExistingProfiles) {
      if let catalogRelease {
        return catalogRelease
      }
      markSeen(version: normalizedCurrent)
      return nil
    }

    // 全新安装：静默记录当前版本，不打扰首次引导
    markSeen(version: normalizedCurrent)
    return nil
  }

  /// 记录指定版本已阅，后续同版本启动不再重复弹出。
  func markSeen(version: String) {
    let normalized = SemanticVersionComparator.normalizedVersion(from: version)
    guard !normalized.isEmpty else { return }
    defaults.set(normalized, forKey: Self.lastSeenVersionKey)
  }
}
