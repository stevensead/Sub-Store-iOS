import CoreGraphics
import Foundation
import Testing

@testable import SubStoreNative

struct SubStoreNativeTests {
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
  func 应用语言支持系统中文英文俄文并持久化() throws {
    let suiteName = "SubStoreNativeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let preferences = AppPreferences(defaults: defaults)
    #expect(preferences.language == .system)
    #expect(preferences.language.localeIdentifier == nil)

    preferences.language = .simplifiedChinese
    #expect(preferences.language.locale.identifier == "zh-Hans")
    #expect(AppPreferences(defaults: defaults).language == .simplifiedChinese)

    preferences.language = .english
    #expect(preferences.language.locale.identifier == "en")
    #expect(AppPreferences(defaults: defaults).language == .english)

    preferences.language = .russian
    #expect(preferences.language.locale.identifier == "ru")
    #expect(AppPreferences(defaults: defaults).language == .russian)

    defaults.set("unsupported-language", forKey: "app.language")
    #expect(AppPreferences(defaults: defaults).language == .system)
  }

  @Test
  func 字符串目录可以解析中英俄关键文案() throws {
    let chineseBundle = try localizedBundle(language: "zh-Hans")
    let englishBundle = try localizedBundle(language: "en")
    let russianBundle = try localizedBundle(language: "ru")

    #expect(chineseBundle.localizedString(forKey: "我的", value: nil, table: nil) == "我的")
    #expect(englishBundle.localizedString(forKey: "我的", value: nil, table: nil) == "My")
    #expect(russianBundle.localizedString(forKey: "我的", value: nil, table: nil) == "Мой")
    #expect(
      englishBundle.localizedString(forKey: "后端连接配置", value: nil, table: nil)
        == "Backend connection configuration"
    )
    #expect(
      russianBundle.localizedString(forKey: "选择语言", value: nil, table: nil)
        == "Выбор языка"
    )
    #expect(
      englishBundle.localizedString(forKey: "关于 Sub-Store", value: nil, table: nil)
        == "About Sub-Store"
    )
    #expect(
      russianBundle.localizedString(forKey: "关于 Sub-Store", value: nil, table: nil)
        == "О Sub-Store"
    )
    #expect(
      russianBundle.localizedString(forKey: "Sub-Store", value: nil, table: nil)
        == "Sub-Store"
    )
    #expect(
      englishBundle.localizedString(
        forKey: "Sub-Store 各上游项目的版权与许可归其作者所有。", value: nil, table: nil
      )
        == "The copyright and license of each upstream project in Sub-Store belongs to its author."
    )
    #expect(englishBundle.localizedString(forKey: "长期有效", value: nil, table: nil) == "Lifetime")
    #expect(russianBundle.localizedString(forKey: "长期有效", value: nil, table: nil) == "Бессрочно")
    #expect(
      englishBundle.localizedString(forKey: "不查询订阅流量信息", value: nil, table: nil)
        == "Do not query subscription traffic info"
    )
    #expect(
      russianBundle.localizedString(forKey: "不查询订阅流量信息", value: nil, table: nil)
        == "Не запрашивать информацию о трафике"
    )
    #expect(
      englishBundle.localizedString(forKey: "禁用远程缓存", value: nil, table: nil)
        == "Disable Remote Cache"
    )
    #expect(
      russianBundle.localizedString(forKey: "禁用远程缓存", value: nil, table: nil)
        == "Отключить удалённый кэш"
    )
    #expect(
      englishBundle.localizedString(
        forKey: "不再询问（可在 GitHub 配置中修改）", value: nil, table: nil
      )
        == "Don't ask again (GitHub settings)"
    )
    #expect(
      russianBundle.localizedString(
        forKey: "不再询问（可在 GitHub 配置中修改）", value: nil, table: nil
      )
        == "Не спрашивать (настройки GitHub)"
    )
  }

  @Test
  func 主应用显示名与深度链接文案统一为SubStore带连字符() {
    #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Sub-Store")
    #expect(DeepLinkError.unsupportedScheme.errorDescription == "此链接不是 Sub-Store 支持的链接")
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
    #expect(ListQuickScrubberMath.positionText(index: 0, total: 12) == "第 1 个，共 12 个")
    #expect(ListQuickScrubberMath.positionText(index: 5, total: 12) == "第 6 个，共 12 个")
    #expect(ListQuickScrubberMath.positionText(index: 11, total: 12) == "第 12 个，共 12 个")
    #expect(ListQuickScrubberMath.positionText(index: -3, total: 12) == "第 1 个，共 12 个")
    #expect(ListQuickScrubberMath.positionText(index: 88, total: 12) == "第 12 个，共 12 个")
    #expect(ListQuickScrubberMath.positionText(index: 0, total: 0) == "第 0 个，共 0 个")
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
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 3, isScrubbingActive: false).width == 7)
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 0, isScrubbingActive: false).width == 11)

    // 拖划激活态刻度：20 / 15 / 13 / 11 波浪渐长
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 0, isScrubbingActive: true).width == 20)
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 1, isScrubbingActive: true).width == 15)
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 2, isScrubbingActive: true).width == 13)
    #expect(ListQuickScrubberMath.tickStyle(distanceFromActive: 4, isScrubbingActive: true).width == 11)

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
