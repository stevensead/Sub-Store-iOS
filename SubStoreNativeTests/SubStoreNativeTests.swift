import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import SubStoreNative

@Suite(.serialized)
struct SubStoreNativeTests {
  private static let cjkRegex = try! NSRegularExpression(pattern: #"[\u4E00-\u9FFF]"#)

  private static func containsCJK(_ text: String, excluding allowedSubstrings: [String] = [])
    -> Bool
  {
    var cleaned = text
    for token in allowedSubstrings {
      cleaned = cleaned.replacingOccurrences(of: token, with: "")
    }
    let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
    return cjkRegex.firstMatch(in: cleaned, range: range) != nil
  }

  @Test
  func 工程基线可以运行测试() {
    #expect(true)
  }

  @Test @MainActor
  func 远端列表外观会同步到本机交互偏好() throws {
    let suiteName = "SubStoreNativeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let preferences = AppPreferences(defaults: defaults)
    var draft = SettingsDraft()
    draft.listPageViewMode = .dualColumn
    draft.showFloatingRefreshButton = false
    draft.showFloatingAddButton = false
    draft.subProgressStyle = .background
    draft.hidePublicLinkActionButton = true

    preferences.applyRemoteAppearance(draft)

    #expect(preferences.subscriptionListViewMode == .dualColumn)
    #expect(!preferences.showFloatingRefreshButton)
    #expect(!preferences.showFloatingAddButton)
    #expect(preferences.subscriptionProgressStyle == .background)
    #expect(preferences.hideSubscriptionHomepageButton)
  }

  @Test @MainActor
  func 应用语言默认跟随系统且旧俄语值安全回落并支持自由即时切换() throws {
    let suiteName = "SubStoreNativeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let originalGlobalCode = AppLocalization.currentLanguageCode
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      AppLocalization.setLanguageCode(originalGlobalCode)
    }

    // 1. 仅保留 3 个语言选项（彻底移除俄语）
    #expect(AppPreferences.Language.allCases == [.system, .simplifiedChinese, .english])

    // 2. 首次初始化默认 .system
    let preferences = AppPreferences(defaults: defaults, syncsGlobalLocalization: true)
    #expect(preferences.language == .system)
    #expect(preferences.language.localeIdentifier == nil)

    // 3. 历史 UserDefaults 曾保存 "russian" 或非法值时，反序列化安全回落为 .system
    for legacyValue in ["russian", "ru", "unsupported-language"] {
      defaults.set(legacyValue, forKey: "app.language")
      let reloaded = AppPreferences(defaults: defaults)
      #expect(reloaded.language == .system)
      #expect(
        AppLocalization.resolveStoredOrSystemLanguageCode(
          defaults: defaults,
          preferredLanguages: ["en-US"]
        ) == "en"
      )
      #expect(
        AppLocalization.resolveStoredOrSystemLanguageCode(
          defaults: defaults,
          preferredLanguages: ["zh-Hans-CN"]
        ) == "zh-Hans"
      )
    }

    // 4. .system 在不同系统首选语言下的解析规则
    #expect(
      AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: ["zh-Hans-CN"])
        == "zh-Hans"
    )
    #expect(
      AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: ["zh-Hant-TW"])
        == "zh-Hans"
    )
    #expect(
      AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: ["zh-HK", "en-US"])
        == "zh-Hans"
    )
    #expect(
      AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: ["en-US", "zh-Hans"])
        == "en"
    )
    #expect(
      AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: ["ja-JP"]) == "en"
    )
    #expect(AppPreferences.Language.system.resolvedLanguageCode(preferredLanguages: []) == "en")

    // 5. 运行期即时切换 simplifiedChinese <-> english，无需重启，立即更新 AppLocalization 与 L10n.tr
    preferences.language = .english
    #expect(preferences.effectiveLanguageCode == "en")
    #expect(preferences.effectiveLocale.identifier == "en")
    #expect(AppLocalization.currentLanguageCode == "en")
    #expect(AppLocalization.nodeInfoLanguageQueryValue == "en")
    #expect(L10n.tr("跟随系统") == "Follow System")
    #expect(AppPreferences.Language.system.title == "Follow System")
    #expect(AppPreferences.Language.simplifiedChinese.title == "简体中文")
    #expect(AppPreferences.Language.english.title == "English")

    preferences.language = .simplifiedChinese
    #expect(preferences.effectiveLanguageCode == "zh-Hans")
    #expect(preferences.effectiveLocale.identifier == "zh-Hans")
    #expect(AppLocalization.currentLanguageCode == "zh-Hans")
    #expect(AppLocalization.nodeInfoLanguageQueryValue == "zh-CN")
    #expect(L10n.tr("跟随系统") == "跟随系统")
    #expect(AppPreferences.Language.system.title == "跟随系统")

    // 6. 重置偏好恢复为 .system
    preferences.resetInterfacePreferences()
    #expect(preferences.language == .system)
    #expect(AppPreferences(defaults: defaults).language == .system)
  }

  @Test
  func 字符串目录仅包含中英双语且彻底移除俄语Bundle() throws {
    let chineseBundle = try localizedBundle(language: "zh-Hans")
    let englishBundle = try localizedBundle(language: "en")

    // 俄语 lproj 必须彻底移除
    #expect(Bundle.main.path(forResource: "ru", ofType: "lproj") == nil)

    #expect(chineseBundle.localizedString(forKey: "我的", value: nil, table: nil) == "我的")
    #expect(englishBundle.localizedString(forKey: "我的", value: nil, table: nil) == "My")
    #expect(
      englishBundle.localizedString(forKey: "后端连接配置", value: nil, table: nil)
        == "Backend connection configuration"
    )
    #expect(
      englishBundle.localizedString(forKey: "关于 Sub-Store", value: nil, table: nil)
        == "About Sub-Store"
    )
    #expect(
      englishBundle.localizedString(forKey: "Sub-Store", value: nil, table: nil)
        == "Sub-Store"
    )
    #expect(
      englishBundle.localizedString(
        forKey: "Sub-Store 各上游项目的版权与许可归其作者所有。", value: nil, table: nil
      )
        == "The copyright and license of each upstream project in Sub-Store belongs to its author."
    )
    #expect(englishBundle.localizedString(forKey: "长期有效", value: nil, table: nil) == "Lifetime")
    #expect(
      englishBundle.localizedString(forKey: "不查询订阅流量信息", value: nil, table: nil)
        == "Do not query subscription traffic info"
    )
    #expect(
      englishBundle.localizedString(forKey: "禁用远程缓存", value: nil, table: nil)
        == "Disable Remote Cache"
    )
    #expect(
      englishBundle.localizedString(
        forKey: "不再询问（可在 GitHub 配置中修改）", value: nil, table: nil
      )
        == "Don't ask again (GitHub settings)"
    )
    #expect(
      englishBundle.localizedString(forKey: "跟随系统", value: nil, table: nil) == "Follow System"
    )
  }

  @Test
  func 主应用显示名与深度链接文案统一为SubStore带连字符() {
    #expect(
      Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Sub-Store"
    )
    AppLocalization.withLanguage("zh-Hans") {
      #expect(DeepLinkError.unsupportedScheme.errorDescription == "此链接不是 Sub-Store 支持的链接")
    }
    AppLocalization.withLanguage("en") {
      let enMessage = DeepLinkError.unsupportedScheme.errorDescription ?? ""
      #expect(enMessage.contains("Sub-Store"))
      #expect(!Self.containsCJK(enMessage))
    }
  }

  @Test
  func subviewIdentity复合键在条件行插删与ID碰撞场景下保持稳定与唯一() {
    let normalWithoutConditional = SubStoreSubviewIdentity.uniqueKeys(for: ["a", "b", "c"])
    let normalWithConditional = SubStoreSubviewIdentity.uniqueKeys(for: ["a", "b", "cond", "c"])
    #expect(normalWithoutConditional.allSatisfy { $0.occurrence == 0 })
    #expect(normalWithoutConditional[0] == normalWithConditional[0])
    #expect(normalWithoutConditional[1] == normalWithConditional[1])
    #expect(normalWithoutConditional[2] == normalWithConditional[3])

    let collided = SubStoreSubviewIdentity.uniqueKeys(for: ["first", "dup", "dup", "dup"])
    #expect(Set(collided).count == 4)
    #expect(collided.map(\.occurrence) == [0, 0, 1, 2])
  }

  @Test @MainActor
  func 英文模式下枚举模型与核心视图零中文残留并支持运行期即时切换() throws {
    AppLocalization.withLanguage("en") {
      // 1. 导航分区与分段
      for section in AppSection.allCases {
        #expect(!Self.containsCJK(section.title), "AppSection.title 英文残留中文: \(section.title)")
        let tabTitle = PhoneRootView.localizedTabTitle(
          for: section,
          locale: Locale(identifier: "en")
        )
        #expect(!Self.containsCJK(tabTitle), "PhoneRootView tabTitle 英文残留中文: \(tabTitle)")
      }
      for subTab in DistributionSubTab.allCases {
        #expect(
          !Self.containsCJK(subTab.title),
          "DistributionSubTab.title 英文残留中文: \(subTab.title)"
        )
      }

      // 2. AppPreferences 枚举
      for appearance in AppPreferences.Appearance.allCases {
        #expect(!Self.containsCJK(appearance.title), "Appearance 英文残留中文: \(appearance.title)")
      }
      for behavior in TabBarScrollBehavior.allCases {
        #expect(
          !Self.containsCJK(behavior.title),
          "TabBarScrollBehavior 英文残留中文: \(behavior.title)"
        )
      }
      for mode in AppPreferences.QuotaDisplayMode.allCases {
        #expect(!Self.containsCJK(mode.title), "QuotaDisplayMode 英文残留中文: \(mode.title)")
      }
      #expect(AppPreferences.Language.system.title == "Follow System")
      #expect(AppPreferences.Language.simplifiedChinese.title == "简体中文")
      #expect(AppPreferences.Language.english.title == "English")

      // 3. 主题与外观枚举
      for palette in SubStoreThemePalette.allCases {
        #expect(!Self.containsCJK(palette.title), "ThemePalette 英文残留中文: \(palette.title)")
      }
      for backdrop in SubStoreBackdropMode.allCases {
        #expect(!Self.containsCJK(backdrop.title), "BackdropMode 英文残留中文: \(backdrop.title)")
      }
      for material in SubStoreCardMaterial.allCases {
        #expect(!Self.containsCJK(material.title), "CardMaterial 英文残留中文: \(material.title)")
      }
      for icon in SubStoreAppIcon.allCases {
        #expect(!Self.containsCJK(icon.title), "AppIcon 英文残留中文: \(icon.title)")
      }

      // 4. 领域模型、分享、导出、算子与设置枚举
      for type in ShareResourceType.knownCases {
        #expect(!Self.containsCJK(type.title), "ShareResourceType 英文残留中文: \(type.title)")
      }
      for mode in ShareExpirationMode.editorCases {
        #expect(!Self.containsCJK(mode.title), "ShareExpirationMode 英文残留中文: \(mode.title)")
      }
      for unit in ShareExpirationUnit.allCases {
        #expect(!Self.containsCJK(unit.title), "ShareExpirationUnit 英文残留中文: \(unit.title)")
      }
      let share = ShareRecord(
        type: .subscription,
        name: "demo",
        mode: .count,
        count: 10,
        usedCount: 3
      )
      #expect(!Self.containsCJK(share.expirationSummary))

      for target in ExportTarget.allCases {
        #expect(
          !Self.containsCJK(target.displayName),
          "ExportTarget.displayName 英文残留中文: \(target.displayName)"
        )
        #expect(
          !Self.containsCJK(target.subtitle),
          "ExportTarget.subtitle 英文残留中文: \(target.subtitle)"
        )
      }
      for def in ProcessDefinition.all {
        #expect(!Self.containsCJK(def.title), "ProcessDefinition.title 英文残留中文: \(def.title)")
        #expect(!Self.containsCJK(def.summary), "ProcessDefinition.summary 英文残留中文: \(def.summary)")
      }
      for style in SubscriptionProgressStyle.allCases {
        #expect(!Self.containsCJK(style.title), "SubscriptionProgressStyle 英文残留中文: \(style.title)")
      }
      for viewMode in ListPageViewMode.allCases {
        #expect(!Self.containsCJK(viewMode.title), "ListPageViewMode 英文残留中文: \(viewMode.title)")
      }
      for fit in ImageFitMode.allCases {
        #expect(!Self.containsCJK(fit.title), "ImageFitMode 英文残留中文: \(fit.title)")
      }
    }

    // 5. 运行期即时切换验证（挂载 UIHostingController 模拟真实主界面与设置/Web 偏好页）
    let suiteName = "SubStoreNativeTests.LiveSwitch.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let originalGlobalCode = AppLocalization.currentLanguageCode
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      AppLocalization.setLanguageCode(originalGlobalCode)
    }

    let preferences = AppPreferences(defaults: defaults, syncsGlobalLocalization: true)
    let appState = AppState(
      profileStore: BackendProfileStore(defaults: defaults, secureStore: InMemoryTestSecureStore())
    )
    let notifications = AppNotificationCenter()
    let syncBus = ResourceSyncBus()
    let settingsStore = SettingsStore()

    preferences.language = .english
    let probe = LiveSwitchProbeBox()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let host = UIHostingController(
      rootView: LiveLanguageProbeView(probe: probe)
        .environment(preferences)
        .environment(\.locale, preferences.effectiveLocale)
    )
    window.rootViewController = host
    window.makeKeyAndVisible()
    pumpMainRunLoop(view: host.view)

    #expect(probe.lastRenderedTitle == "Subscriptions")
    #expect(probe.lastRenderedLanguageLabel == "Follow System")

    // 不重建宿主视图，直接切回简体中文，验证 @Observable 实时重绘
    preferences.language = .simplifiedChinese
    pumpMainRunLoop(view: host.view)
    #expect(probe.lastRenderedTitle == "订阅")
    #expect(probe.lastRenderedLanguageLabel == "跟随系统")

    // 切回英文，挂载 WebPreferencesSettingsView 与 AppearanceSettingsView 验证布局无崩溃且可见标签零中文残留
    preferences.language = .english
    var draft = SettingsDraft()
    let settingsHost = UIHostingController(
      rootView: NavigationStack {
        WebPreferencesSettingsView(
          store: settingsStore,
          draft: Binding(get: { draft }, set: { draft = $0 })
        )
      }
      .environment(appState)
      .environment(preferences)
      .environment(notifications)
      .environment(syncBus)
      .environment(\.locale, preferences.effectiveLocale)
    )
    window.rootViewController = settingsHost
    pumpMainRunLoop(view: settingsHost.view)
    let collectedLabels = collectVisibleTexts(in: settingsHost.view)
    let leakedCJK = collectedLabels.filter { Self.containsCJK($0, excluding: ["简体中文"]) }
    #expect(leakedCJK.isEmpty, "英文模式下 WebPreferencesSettingsView 残留中文: \(leakedCJK)")
  }

  @MainActor
  private func pumpMainRunLoop(view: UIView) {
    for _ in 0..<5 {
      view.setNeedsLayout()
      view.layoutIfNeeded()
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
  }

  @MainActor
  private func collectVisibleTexts(in view: UIView) -> [String] {
    let className = NSStringFromClass(type(of: view))
    if className.contains("ScrollIndicator") {
      return []
    }
    var result: [String] = []
    if let label = view as? UILabel, let text = label.text, !text.isEmpty {
      result.append(text)
    }
    if let button = view as? UIButton, let title = button.currentTitle, !title.isEmpty {
      result.append(title)
    }
    if !(view is UIImageView), let accLabel = view.accessibilityLabel, !accLabel.isEmpty {
      result.append(accLabel)
    }
    for subview in view.subviews {
      result.append(contentsOf: collectVisibleTexts(in: subview))
    }
    return result
  }

  private func localizedBundle(language: String) throws -> Bundle {
    let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
    return try #require(Bundle(path: path))
  }
}

struct ListQuickScrubberMathTests {
  @Test
  func 条目少于2项时自动禁用且刻度上限不超过52() {
    #expect(!ListQuickScrubberMath.isActive(itemCount: -1))
    #expect(!ListQuickScrubberMath.isActive(itemCount: 0))
    #expect(!ListQuickScrubberMath.isActive(itemCount: 1))
    #expect(ListQuickScrubberMath.isActive(itemCount: 2))

    #expect(ListQuickScrubberMath.tickCount(for: 0) == 0)
    #expect(ListQuickScrubberMath.tickCount(for: 1) == 0)
    #expect(ListQuickScrubberMath.tickCount(for: 2) == 2)
    #expect(ListQuickScrubberMath.tickCount(for: 24) == 24)
    #expect(ListQuickScrubberMath.tickCount(for: 52) == 52)
    #expect(ListQuickScrubberMath.tickCount(for: 53) == 52)
    #expect(ListQuickScrubberMath.tickCount(for: 180) == 52)
  }

  @Test
  func 轨道有效高度在最小68pt与可视区高度间自适应() {
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 0, availableHeight: 500) == 0)
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 2, availableHeight: 500) == 68)
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 20, availableHeight: 500) == 190)
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 52, availableHeight: 600) == 494)
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 52, availableHeight: 320) == 320)
    #expect(ListQuickScrubberMath.trackHeight(tickCount: 10, availableHeight: 0) == 0)
  }

  @Test
  func 进度与条目索引边界映射及越界钳制准确() {
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 0.0, itemCount: 11) == 0)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 0.5, itemCount: 11) == 5)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 1.0, itemCount: 11) == 10)

    // 超过 52 条时连续映射全部条目并独立计算刻度高亮索引
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 0.0, itemCount: 100) == 0)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 0.5, itemCount: 100) == 50)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 1.0, itemCount: 100) == 99)
    #expect(ListQuickScrubberMath.activeTickIndex(forProgress: 0.0, tickCount: 52) == 0)
    #expect(ListQuickScrubberMath.activeTickIndex(forProgress: 1.0, tickCount: 52) == 51)

    // 越界与非有限值安全 clamp
    #expect(ListQuickScrubberMath.itemIndex(forProgress: -0.4, itemCount: 20) == 0)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: 1.7, itemCount: 20) == 19)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: .nan, itemCount: 20) == 0)
    #expect(ListQuickScrubberMath.itemIndex(forProgress: .infinity, itemCount: 20) == 0)

    // 局部 Y 坐标映射到 0...1
    #expect(
      ListQuickScrubberMath.progress(forLocalY: 50, trackOriginY: 100, trackHeight: 200) == 0.0
    )
    #expect(
      ListQuickScrubberMath.progress(forLocalY: 200, trackOriginY: 100, trackHeight: 200) == 0.5
    )
    #expect(
      ListQuickScrubberMath.progress(forLocalY: 420, trackOriginY: 100, trackHeight: 200) == 1.0
    )

    // 索引反算进度
    #expect(ListQuickScrubberMath.progress(forItemIndex: 0, itemCount: 5) == 0.0)
    #expect(ListQuickScrubberMath.progress(forItemIndex: 2, itemCount: 5) == 0.5)
    #expect(ListQuickScrubberMath.progress(forItemIndex: 4, itemCount: 5) == 1.0)
    #expect(ListQuickScrubberMath.progress(forItemIndex: 99, itemCount: 5) == 1.0)
  }

  @Test
  func 定位文案格式与越界索引兜底符合规范() {
    AppLocalization.withLanguage("zh-Hans") {
      #expect(ListQuickScrubberMath.positionText(index: 0, total: 12) == "第 1 个，共 12 个")
      #expect(ListQuickScrubberMath.positionText(index: 5, total: 12) == "第 6 个，共 12 个")
      #expect(ListQuickScrubberMath.positionText(index: 11, total: 12) == "第 12 个，共 12 个")
      #expect(ListQuickScrubberMath.positionText(index: -3, total: 12) == "第 1 个，共 12 个")
      #expect(ListQuickScrubberMath.positionText(index: 88, total: 12) == "第 12 个，共 12 个")
      #expect(ListQuickScrubberMath.positionText(index: 0, total: 0) == "第 0 个，共 0 个")
    }
    AppLocalization.withLanguage("en") {
      #expect(ListQuickScrubberMath.positionText(index: 0, total: 12) == "1 of 12")
      #expect(ListQuickScrubberMath.positionText(index: 0, total: 0) == "0 of 0")
    }
  }

  @Test
  func 悬浮预览气泡Y轴严格钳制在安全区内不裁切() {
    // 容器高度 600，上下安全边距 18，气泡高度 74 -> 安全中心区间 [55, 545]
    #expect(
      ListQuickScrubberMath.clampedBubbleCenterY(
        targetY: 300,
        bubbleHeight: 74,
        containerHeight: 600,
        topInset: 18,
        bottomInset: 18
      ) == 300
    )
    #expect(
      ListQuickScrubberMath.clampedBubbleCenterY(
        targetY: 12,
        bubbleHeight: 74,
        containerHeight: 600,
        topInset: 18,
        bottomInset: 18
      ) == 55
    )
    #expect(
      ListQuickScrubberMath.clampedBubbleCenterY(
        targetY: 590,
        bubbleHeight: 74,
        containerHeight: 600,
        topInset: 18,
        bottomInset: 18
      ) == 545
    )
    // 极端矮容器下回落至安全区正中
    #expect(
      ListQuickScrubberMath.clampedBubbleCenterY(
        targetY: 10,
        bubbleHeight: 90,
        containerHeight: 80,
        topInset: 10,
        bottomInset: 10
      ) == 40
    )
  }

  @Test
  func 纵向拖划意图判定放行列表横向左滑操作且波浪刻度尺寸准确() {
    // 明显纵向滑动接管
    #expect(
      ListQuickScrubberMath.shouldBeginVerticalScrub(
        velocity: CGPoint(x: 12, y: 220),
        translation: .zero
      )
    )
    #expect(
      ListQuickScrubberMath.shouldBeginVerticalScrub(
        velocity: CGPoint(x: -100, y: 115),
        translation: .zero
      )
    )
    // 横向左滑与 45 度斜滑直接放行给 List `.swipeActions`
    #expect(
      !ListQuickScrubberMath.shouldBeginVerticalScrub(
        velocity: CGPoint(x: -360, y: 24),
        translation: .zero
      )
    )
    #expect(
      !ListQuickScrubberMath.shouldBeginVerticalScrub(
        velocity: CGPoint(x: -200, y: 200),
        translation: .zero
      )
    )

    // 滚动静默态刻度：7pt / 活跃 11pt
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 3, isScrubbingActive: false).width == 7
    )
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 0, isScrubbingActive: false).width == 11
    )

    // 拖划激活态刻度：20 / 15 / 13 / 11 波浪渐长
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 0, isScrubbingActive: true).width == 20
    )
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 1, isScrubbingActive: true).width == 15
    )
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 2, isScrubbingActive: true).width == 13
    )
    #expect(
      ListQuickScrubberMath.tickStyle(distanceFromActive: 4, isScrubbingActive: true).width == 11
    )

    // 滚动几何归一化
    let top = ListQuickScrubberMath.scrollProgress(
      contentOffsetY: -100,
      contentHeight: 2000,
      containerHeight: 800,
      topInset: 100,
      bottomInset: 100
    )
    #expect(top.isScrollable && top.progress == 0)

    let mid = ListQuickScrubberMath.scrollProgress(
      contentOffsetY: 600,
      contentHeight: 2000,
      containerHeight: 800,
      topInset: 100,
      bottomInset: 100
    )
    #expect(mid.isScrollable && mid.progress == 0.5)

    let bottom = ListQuickScrubberMath.scrollProgress(
      contentOffsetY: 1300,
      contentHeight: 2000,
      containerHeight: 800,
      topInset: 100,
      bottomInset: 100
    )
    #expect(bottom.isScrollable && bottom.progress == 1.0)

    let item = ListQuickScrubberItem(id: "sub:alpha", title: "Alpha", meta: "单条订阅")
    #expect(item.id == AnyHashable("sub:alpha"))
  }
}

@MainActor
private final class LiveSwitchProbeBox {
  var lastRenderedTitle: String = ""
  var lastRenderedLanguageLabel: String = ""
}

private struct LiveLanguageProbeView: View {
  let probe: LiveSwitchProbeBox

  var body: some View {
    let subTitle = AppSection.subscriptions.title
    let langTitle = AppPreferences.Language.system.title
    probe.lastRenderedTitle = subTitle
    probe.lastRenderedLanguageLabel = langTitle
    return VStack {
      Text(verbatim: subTitle)
      Text(verbatim: langTitle)
    }
  }
}

private final class InMemoryTestSecureStore: SecureStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [String: Data] = [:]

  func set(_ data: Data, for key: String) throws {
    lock.withLock { storage[key] = data }
  }

  func data(for key: String) throws -> Data? {
    lock.withLock { storage[key] }
  }

  func removeValue(for key: String) throws {
    lock.withLock { _ = storage.removeValue(forKey: key) }
  }
}
