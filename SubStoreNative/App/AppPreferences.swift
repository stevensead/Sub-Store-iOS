import Foundation
import Observation
import SwiftUI
import UIKit

/// 原生底栏在内容滚动时的收起交互策略。
nonisolated enum TabBarScrollBehavior: String, CaseIterable, Identifiable, Sendable {
  case compactShrink
  case systemMinimize
  case alwaysExpanded

  var id: Self { self }

  var title: String {
    switch self {
    case .compactShrink: L10n.tr("居中缩小")
    case .systemMinimize: L10n.tr("系统折叠")
    case .alwaysExpanded: L10n.tr("始终展开")
    }
  }
}

@MainActor
@Observable
final class AppPreferences {
  /// 当前运行期实际生效的语言码（`"zh-Hans"` 或 `"en"`）。
  var effectiveLanguageCode: String {
    language.resolvedLanguageCode()
  }

  /// 当前运行期实际生效的 `Locale`（始终解析为 `zh-Hans` 或 `en`，与 `AppLocalization` 保持严格一致）。
  var effectiveLocale: Locale {
    Locale(identifier: effectiveLanguageCode)
  }

  /// 语言修订号，每次语言变更递增，便于依赖语言切换的界面或测试显式感知变化。
  var languageRevision: Int = 0

  enum Appearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }
    var title: String {
      switch self {
      case .system: L10n.tr("跟随系统")
      case .light: L10n.tr("浅色")
      case .dark: L10n.tr("深色")
      }
    }

    var colorScheme: ColorScheme? {
      switch self {
      case .system: nil
      case .light: .light
      case .dark: .dark
      }
    }
  }

  enum Language: String, CaseIterable, Identifiable {
    case system
    case simplifiedChinese
    case english

    var id: Self { self }
    var title: String {
      switch self {
      case .system: L10n.tr("跟随系统")
      case .simplifiedChinese: "简体中文"
      case .english: "English"
      }
    }

    var locale: Locale {
      Locale(identifier: resolvedLanguageCode())
    }

    var localeIdentifier: String? {
      switch self {
      case .system: nil
      case .simplifiedChinese: AppLocalization.simplifiedChineseCode
      case .english: AppLocalization.englishCode
      }
    }

    nonisolated func resolvedLanguageCode(
      preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
      switch self {
      case .system:
        AppLocalization.resolveSystemLanguageCode(preferredLanguages: preferredLanguages)
      case .simplifiedChinese:
        AppLocalization.simplifiedChineseCode
      case .english:
        AppLocalization.englishCode
      }
    }
  }

  enum QuotaDisplayMode: String, CaseIterable, Identifiable {
    case progressBackground
    case ringAndText
    case textOnly
    case hidden

    var id: Self { self }

    var title: String {
      switch self {
      case .progressBackground: L10n.tr("卡片进度背景")
      case .ringAndText: L10n.tr("配额环 + 摘要")
      case .textOnly: L10n.tr("仅文字摘要")
      case .hidden: L10n.tr("隐藏")
      }
    }
  }

  var appearance: Appearance {
    didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
  }
  /// 15 套主题配色（默认外观极简黑白 + ClashSurf 同源 14 套标准双色）。
  var themePalette: SubStoreThemePalette {
    didSet {
      defaults.set(themePalette.rawValue, forKey: Keys.themePalette)
      syncThemeRuntime(bumpRevision: true)
    }
  }
  /// 画布背景模式（纯色默认 / 静谧渐变 / 缓流渐变）。
  var backdropMode: SubStoreBackdropMode {
    didSet {
      defaults.set(backdropMode.rawValue, forKey: Keys.backdropMode)
      syncThemeRuntime(bumpRevision: true)
    }
  }
  /// 缓流渐变流动速度倍率（0.5×–2.0×，修改时不重建视图树，实时丝滑变速）。
  var flowSpeed: Double {
    didSet {
      let clamped = SubStoreThemeRuntime.clampedFlowSpeed(flowSpeed)
      if abs(clamped - flowSpeed) > 1e-9 || !flowSpeed.isFinite {
        flowSpeed = clamped
        return
      }
      defaults.set(flowSpeed, forKey: Keys.flowSpeed)
      syncThemeRuntime(bumpRevision: false)
    }
  }
  /// 卡片材质（纯色实底 / 轻度磨砂 / 液态玻璃）。
  var cardMaterial: SubStoreCardMaterial {
    didSet {
      defaults.set(cardMaterial.rawValue, forKey: Keys.cardMaterial)
      syncThemeRuntime(bumpRevision: true)
    }
  }
  /// 当前选中的应用图标（与系统 `UIApplication.shared.alternateIconName` 同步）。
  var selectedAppIcon: SubStoreAppIcon {
    didSet {
      defaults.set(selectedAppIcon.rawValue, forKey: Keys.selectedAppIcon)
    }
  }
  /// 应用内启动页与关于页标志是否跟随所选应用图标。
  var brandFollowsIcon: Bool {
    didSet {
      defaults.set(brandFollowsIcon, forKey: Keys.brandFollowsIcon)
    }
  }
  /// 主题色变更触发的版本号，用于驱动 `SubStorePalette` 动态强调色即时刷新。
  private(set) var themeRevision = 0

  var language: Language {
    didSet {
      defaults.set(language.rawValue, forKey: Keys.language)
      languageRevision &+= 1
      if syncsGlobalLocalization {
        AppLocalization.setLanguageCode(effectiveLanguageCode)
      }
    }
  }
  var subscriptionListViewMode: ListPageViewMode {
    didSet {
      defaults.set(subscriptionListViewMode.rawValue, forKey: Keys.subscriptionListViewMode)
    }
  }
  var showFloatingRefreshButton: Bool {
    didSet { defaults.set(showFloatingRefreshButton, forKey: Keys.showFloatingRefreshButton) }
  }
  var showFloatingAddButton: Bool {
    didSet { defaults.set(showFloatingAddButton, forKey: Keys.showFloatingAddButton) }
  }
  var subscriptionProgressStyle: SubscriptionProgressStyle {
    didSet {
      defaults.set(subscriptionProgressStyle.rawValue, forKey: Keys.subscriptionProgressStyle)
    }
  }
  var hideSubscriptionHomepageButton: Bool {
    didSet {
      defaults.set(hideSubscriptionHomepageButton, forKey: Keys.hideSubscriptionHomepageButton)
    }
  }
  var subscriptionsSectionCollapsed: Bool {
    didSet {
      defaults.set(subscriptionsSectionCollapsed, forKey: Keys.subscriptionsSectionCollapsed)
    }
  }
  var collectionsSectionCollapsed: Bool {
    didSet {
      defaults.set(collectionsSectionCollapsed, forKey: Keys.collectionsSectionCollapsed)
    }
  }
  var exportIncludeUnsupportedProxy: Bool {
    didSet {
      defaults.set(exportIncludeUnsupportedProxy, forKey: Keys.exportIncludeUnsupportedProxy)
    }
  }
  var exportPrettyYaml: Bool {
    didSet {
      defaults.set(exportPrettyYaml, forKey: Keys.exportPrettyYaml)
    }
  }
  var exportNoFlow: Bool {
    didSet {
      defaults.set(exportNoFlow, forKey: Keys.exportNoFlow)
    }
  }
  var showResourceIcons: Bool {
    didSet {
      defaults.set(showResourceIcons, forKey: Keys.showResourceIcons)
    }
  }
  /// 是否启用系统原生底栏极简纯图标模式（隐藏文字标签、使用更大比例定制线性图标）；关闭后显示文字标签。默认开启。
  var useMinimalIconTabBar: Bool {
    didSet {
      defaults.set(useMinimalIconTabBar, forKey: Keys.useMinimalIconTabBar)
    }
  }
  /// 是否在底栏 TabBar（及 iPad 侧栏）显示全局搜索入口（默认开启，并入主底栏胶囊末尾；可按需切换为右侧独立单列圆钮）。
  var showTabBarSearch: Bool {
    didSet {
      defaults.set(showTabBarSearch, forKey: Keys.showTabBarSearch)
    }
  }
  /// 当开启底栏全局搜索时，是否将搜索按钮以系统原生 `.search` 角色独立单列在右侧；默认关闭（并入主胶囊末尾，与居中缩小 75% 单胶囊视觉对称）。
  var separateTabBarSearchOrb: Bool {
    didSet {
      defaults.set(separateTabBarSearchOrb, forKey: Keys.separateTabBarSearchOrb)
    }
  }
  /// 底栏在页面滚动时的收起策略（默认居中缩小至 75% 并保留全部 Tab）。
  var tabBarScrollBehavior: TabBarScrollBehavior {
    didSet {
      defaults.set(tabBarScrollBehavior.rawValue, forKey: Keys.tabBarScrollBehavior)
    }
  }
  var defaultResourceIconColor: Bool {
    didSet {
      defaults.set(defaultResourceIconColor, forKey: Keys.defaultResourceIconColor)
    }
  }
  var defaultResourceIconFit: ImageFitMode {
    didSet {
      defaults.set(defaultResourceIconFit.rawValue, forKey: Keys.defaultResourceIconFit)
    }
  }
  var quotaDisplayMode: QuotaDisplayMode {
    didSet {
      defaults.set(quotaDisplayMode.rawValue, forKey: Keys.quotaDisplayMode)
      if !isSyncingRemoteQuotaDisplayMode {
        hasExplicitQuotaDisplayModeOverride = true
        defaults.set(true, forKey: Keys.quotaDisplayModeExplicitOverride)
      }
    }
  }

  var subscriptionDownloadOptions: SubscriptionDownloadOptions {
    SubscriptionDownloadOptions(
      includeUnsupportedProxy: exportIncludeUnsupportedProxy,
      prettyYaml: exportPrettyYaml,
      noFlow: exportNoFlow
    )
  }

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let syncsGlobalLocalization: Bool
  @ObservationIgnored private var hasExplicitQuotaDisplayModeOverride: Bool
  @ObservationIgnored private var isSyncingRemoteQuotaDisplayMode = false
  @ObservationIgnored private var pendingAlternateIconRestore: SubStoreAppIcon?
  @ObservationIgnored private var hasAttemptedAlternateIconRestore = false

  /// 启动时根据持久化偏好与系统桌面图标状态，决定应用内生效图标以及是否需要自动恢复系统桌面图标。
  nonisolated static func resolveLaunchAppIcon(
    stored: SubStoreAppIcon,
    systemAlternateIconName: String?,
    supportsAlternateIcons: Bool
  ) -> (effectiveIcon: SubStoreAppIcon, needsSystemRestore: Bool) {
    guard supportsAlternateIcons else {
      return (stored, false)
    }
    if let systemAlternateIconName, !systemAlternateIconName.isEmpty {
      return (SubStoreAppIcon.from(alternateIconName: systemAlternateIconName), false)
    }
    if stored != .original {
      return (stored, true)
    }
    return (.original, false)
  }

  init(defaults: UserDefaults = .standard, syncsGlobalLocalization: Bool? = nil) {
    self.defaults = defaults
    self.syncsGlobalLocalization = syncsGlobalLocalization ?? (defaults === UserDefaults.standard)
    appearance =
      Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
    themePalette =
      SubStoreThemePalette(rawValue: defaults.string(forKey: Keys.themePalette) ?? "") ?? .system
    backdropMode =
      SubStoreBackdropMode(rawValue: defaults.string(forKey: Keys.backdropMode) ?? "") ?? .standard
    let savedSpeed = (defaults.object(forKey: Keys.flowSpeed) as? NSNumber)?.doubleValue
      ?? SubStoreThemeRuntime.defaultFlowSpeed
    flowSpeed = SubStoreThemeRuntime.clampedFlowSpeed(savedSpeed)
    cardMaterial =
      SubStoreCardMaterial(rawValue: defaults.string(forKey: Keys.cardMaterial) ?? "") ?? .liquidGlass
    let storedIcon =
      SubStoreAppIcon(rawValue: defaults.string(forKey: Keys.selectedAppIcon) ?? "") ?? .original
    if defaults === UserDefaults.standard {
      let supportsAlternateIcons = UIApplication.shared.supportsAlternateIcons
      let resolution = Self.resolveLaunchAppIcon(
        stored: storedIcon,
        systemAlternateIconName: supportsAlternateIcons ? UIApplication.shared.alternateIconName : nil,
        supportsAlternateIcons: supportsAlternateIcons
      )
      selectedAppIcon = resolution.effectiveIcon
      pendingAlternateIconRestore = resolution.needsSystemRestore ? resolution.effectiveIcon : nil
    } else {
      selectedAppIcon = storedIcon
      pendingAlternateIconRestore = nil
    }
    brandFollowsIcon =
      defaults.object(forKey: Keys.brandFollowsIcon) as? Bool ?? true
    // 未设置、历史遗留 "russian" 或未知值均安全回落为 .system（跟随系统）
    language =
      Language(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .system
    subscriptionListViewMode =
      ListPageViewMode(rawValue: defaults.string(forKey: Keys.subscriptionListViewMode) ?? "")
      ?? .singleColumn
    showFloatingRefreshButton =
      defaults.object(forKey: Keys.showFloatingRefreshButton) as? Bool ?? true
    showFloatingAddButton =
      defaults.object(forKey: Keys.showFloatingAddButton) as? Bool ?? true
    let resolvedProgressStyle =
      SubscriptionProgressStyle(
        rawValue: defaults.string(forKey: Keys.subscriptionProgressStyle) ?? ""
      ) ?? .hidden
    subscriptionProgressStyle = resolvedProgressStyle
    hideSubscriptionHomepageButton =
      defaults.object(forKey: Keys.hideSubscriptionHomepageButton) as? Bool ?? false
    subscriptionsSectionCollapsed =
      defaults.object(forKey: Keys.subscriptionsSectionCollapsed) as? Bool ?? false
    collectionsSectionCollapsed =
      defaults.object(forKey: Keys.collectionsSectionCollapsed) as? Bool ?? false
    exportIncludeUnsupportedProxy =
      defaults.object(forKey: Keys.exportIncludeUnsupportedProxy) as? Bool ?? false
    exportPrettyYaml =
      defaults.object(forKey: Keys.exportPrettyYaml) as? Bool ?? false
    exportNoFlow =
      defaults.object(forKey: Keys.exportNoFlow) as? Bool ?? false
    showResourceIcons =
      defaults.object(forKey: Keys.showResourceIcons) as? Bool ?? true
    useMinimalIconTabBar =
      defaults.object(forKey: Keys.useMinimalIconTabBar) as? Bool ?? true
    showTabBarSearch =
      defaults.object(forKey: Keys.showTabBarSearch) as? Bool ?? true
    separateTabBarSearchOrb =
      defaults.object(forKey: Keys.separateTabBarSearchOrb) as? Bool ?? false
    tabBarScrollBehavior =
      TabBarScrollBehavior(rawValue: defaults.string(forKey: Keys.tabBarScrollBehavior) ?? "")
      ?? .compactShrink
    defaultResourceIconColor =
      defaults.object(forKey: Keys.defaultResourceIconColor) as? Bool ?? true
    defaultResourceIconFit =
      ImageFitMode(rawValue: defaults.string(forKey: Keys.defaultResourceIconFit) ?? "") ?? .contain
    if let explicit = defaults.object(forKey: Keys.quotaDisplayModeExplicitOverride) as? Bool {
      hasExplicitQuotaDisplayModeOverride = explicit
    } else {
      hasExplicitQuotaDisplayModeOverride = defaults.string(forKey: Keys.quotaDisplayMode) != nil
    }
    if let rawQuota = defaults.string(forKey: Keys.quotaDisplayMode),
      let mode = QuotaDisplayMode(rawValue: rawQuota)
    {
      quotaDisplayMode = mode
    } else {
      quotaDisplayMode = resolvedProgressStyle == .background ? .progressBackground : .ringAndText
    }
    syncThemeRuntime(bumpRevision: false)
    if self.syncsGlobalLocalization {
      syncLocalization()
    }
  }

  /// 将当前语言偏好显式同步到全局运行时本地化引擎 `AppLocalization`。
  func syncLocalization() {
    AppLocalization.setLanguageCode(effectiveLanguageCode)
  }

  /// 点选主题配色预设：仅更新主题配色并刷新强调色/流光色系，完整保留用户上一次选定的画布背景与卡片材质。
  func applyThemePalette(_ palette: SubStoreThemePalette) {
    themePalette = palette
  }

  /// 切换 iOS 系统桌面图标并持久化偏好；返回 `nil` 表示成功，否则返回错误原因。
  func applyAppIcon(_ icon: SubStoreAppIcon) async -> String? {
    guard UIApplication.shared.supportsAlternateIcons else {
      pendingAlternateIconRestore = nil
      selectedAppIcon = icon
      return L10n.tr("当前设备暂不支持切换桌面图标，已同步应用内预览图标")
    }
    do {
      try await UIApplication.shared.setAlternateIconName(icon.alternateIconName)
      pendingAlternateIconRestore = nil
      selectedAppIcon = icon
      return nil
    } catch {
      return L10n.tr("切换图标失败：%@", error.localizedDescription)
    }
  }

  /// 前台就绪后，将自签/侧载覆盖更新时被系统重置的桌面图标自动恢复为用户上次选中的图标。
  @MainActor
  func restoreAlternateIconIfNeeded() async {
    guard !hasAttemptedAlternateIconRestore,
      let target = pendingAlternateIconRestore,
      UIApplication.shared.supportsAlternateIcons
    else {
      return
    }
    guard UIApplication.shared.alternateIconName != target.alternateIconName else {
      pendingAlternateIconRestore = nil
      return
    }

    hasAttemptedAlternateIconRestore = true
    do {
      try await Task.sleep(for: .milliseconds(600))
    } catch {
      hasAttemptedAlternateIconRestore = false
      return
    }

    guard pendingAlternateIconRestore == target,
      UIApplication.shared.supportsAlternateIcons
    else {
      return
    }
    guard UIApplication.shared.applicationState == .active else {
      hasAttemptedAlternateIconRestore = false
      return
    }
    guard UIApplication.shared.alternateIconName != target.alternateIconName else {
      pendingAlternateIconRestore = nil
      return
    }

    do {
      try await UIApplication.shared.setAlternateIconName(target.alternateIconName)
      if pendingAlternateIconRestore == target {
        pendingAlternateIconRestore = nil
      }
    } catch {
      // 本次启动仅静默尝试一次，失败时保留应用内 selectedAppIcon 与持久化偏好。
    }
  }

  private func syncThemeRuntime(bumpRevision: Bool) {
    SubStoreThemeRuntime.update(
      palette: themePalette,
      backdrop: backdropMode,
      material: cardMaterial,
      flowSpeed: flowSpeed
    )
    if bumpRevision {
      themeRevision &+= 1
    }
  }

  func resetInterfacePreferences() {
    appearance = .system
    themePalette = .system
    backdropMode = .standard
    flowSpeed = SubStoreThemeRuntime.defaultFlowSpeed
    cardMaterial = .liquidGlass
    brandFollowsIcon = true
    language = .system
    subscriptionListViewMode = .singleColumn
    showFloatingRefreshButton = true
    showFloatingAddButton = true
    subscriptionProgressStyle = .hidden
    hideSubscriptionHomepageButton = false
    subscriptionsSectionCollapsed = false
    collectionsSectionCollapsed = false
    showResourceIcons = true
    useMinimalIconTabBar = true
    showTabBarSearch = true
    separateTabBarSearchOrb = false
    tabBarScrollBehavior = .compactShrink
    defaultResourceIconColor = true
    defaultResourceIconFit = .contain
    hasExplicitQuotaDisplayModeOverride = false
    defaults.removeObject(forKey: Keys.quotaDisplayModeExplicitOverride)
    isSyncingRemoteQuotaDisplayMode = true
    quotaDisplayMode = .ringAndText
    isSyncingRemoteQuotaDisplayMode = false
    defaults.removeObject(forKey: Keys.quotaDisplayMode)
  }

  func applyRemoteAppearance(_ draft: SettingsDraft) {
    subscriptionListViewMode = draft.listPageViewMode
    showFloatingRefreshButton = draft.showFloatingRefreshButton
    showFloatingAddButton = draft.showFloatingAddButton
    subscriptionProgressStyle = draft.subProgressStyle
    hideSubscriptionHomepageButton = draft.hidePublicLinkActionButton
    showResourceIcons = draft.isShowIcon
    defaultResourceIconColor = draft.isIconColor
    defaultResourceIconFit = draft.iconFit
    if draft.subProgressStyle == .background, !hasExplicitQuotaDisplayModeOverride {
      isSyncingRemoteQuotaDisplayMode = true
      quotaDisplayMode = .progressBackground
      isSyncingRemoteQuotaDisplayMode = false
    }
  }

  private enum Keys {
    static let appearance = "app.appearance"
    static let themePalette = "app.theme-palette"
    static let backdropMode = "app.backdrop-mode"
    static let flowSpeed = "app.flow-speed"
    static let cardMaterial = "app.card-material"
    static let selectedAppIcon = "app.selected-app-icon"
    static let brandFollowsIcon = "app.brand-follows-icon"
    static let language = "app.language"
    static let subscriptionListViewMode = "app.subscription-list-view-mode"
    static let showFloatingRefreshButton = "app.show-floating-refresh-button"
    static let showFloatingAddButton = "app.show-floating-add-button"
    static let subscriptionProgressStyle = "app.subscription-progress-style"
    static let hideSubscriptionHomepageButton = "app.hide-subscription-homepage-button"
    static let subscriptionsSectionCollapsed = "app.subscriptions-section-collapsed"
    static let collectionsSectionCollapsed = "app.collections-section-collapsed"
    static let exportIncludeUnsupportedProxy = "app.export.include-unsupported-proxy"
    static let exportPrettyYaml = "app.export.pretty-yaml"
    static let exportNoFlow = "app.export.no-flow"
    static let showResourceIcons = "app.show-resource-icons"
    static let useMinimalIconTabBar = "app.use-minimal-icon-tab-bar"
    static let showTabBarSearch = "app.show-tab-bar-search"
    static let separateTabBarSearchOrb = "app.separate-tab-bar-search-orb"
    static let tabBarScrollBehavior = "app.tab-bar-scroll-behavior"
    static let defaultResourceIconColor = "app.default-resource-icon-color"
    static let defaultResourceIconFit = "app.default-resource-icon-fit"
    static let quotaDisplayMode = "app.quota-display-mode"
    static let quotaDisplayModeExplicitOverride = "app.quota-display-mode.explicit-override"
  }
}
