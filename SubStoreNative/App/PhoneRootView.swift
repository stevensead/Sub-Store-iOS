import SwiftUI
import UIKit

struct PhoneRootView: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(NavigationCoordinator.self) private var coordinator
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// 记录各 Tab 对应 `NavigationStack` 是否已推入二级或更深页面，用于自动平滑隐藏悬浮底栏。
  @State private var pushedSections: Set<AppSection> = []

  init() {
    Self.configureTabBarAppearance()
  }

  private var nativeTabBarVisibility: Visibility {
    preferences.useMinimalIconTabBar ? .hidden : .automatic
  }

  private var isFloatingTabBarHidden: Bool {
    pushedSections.contains(coordinator.selectedSection)
  }

  var body: some View {
    let _ = preferences.themeRevision
    let activeTint = SubStorePalette.tabBarSelectionTint(
      for: colorScheme,
      palette: preferences.themePalette
    )
    let tabSelection = Binding<AppSection>(
      get: { coordinator.selectedSection },
      set: { next in
        if next == .search && coordinator.selectedSection == .search {
          coordinator.requestSearchFocus()
        }
        coordinator.selectedSection = next
      }
    )

    TabView(selection: tabSelection) {
      ForEach(AppSection.phoneTabs) { section in
        Tab(value: section) {
          NavigationStack {
            AppSectionView(section: section)
              .background {
                NavigationStackDepthObserver { isPushed in
                  updatePushedState(for: section, isPushed: isPushed)
                }
                .allowsHitTesting(false)
              }
              .toolbar(nativeTabBarVisibility, for: .tabBar)
          }
          .tint(activeTint)
          .toolbar(nativeTabBarVisibility, for: .tabBar)
        } label: {
          Label(section.title, systemImage: section.systemImage)
        }
        .badge(section == .settings && appState.hasAvailableUpdate ? Text("新") : nil)
      }

      if preferences.showTabBarSearch {
        if !preferences.useMinimalIconTabBar && preferences.separateTabBarSearchOrb {
          Tab(value: AppSection.search, role: .search) {
            searchTabContent(activeTint: activeTint)
          }
        } else {
          Tab(value: AppSection.search) {
            searchTabContent(activeTint: activeTint)
          } label: {
            Label(AppSection.search.title, systemImage: AppSection.search.systemImage)
          }
        }
      }
    }
    // 显式按当前 colorScheme 与 themePalette 提供静态高对比强调色，且外层不施加 foregroundStyle，
    // 完整保留 iOS 26 Liquid Glass TabBar 原生模板着色：选中态图标与文字均高亮清晰、未选中态自然降灰。
    .tint(activeTint)
    .subStoreTabBarMinimizeOnScrollDown(enabled: !preferences.useMinimalIconTabBar)
    .overlay {
      if preferences.useMinimalIconTabBar {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          FloatingIconTabBar(
            selectedSection: coordinator.selectedSection,
            showSearch: preferences.showTabBarSearch,
            separateSearchOrb: preferences.separateTabBarSearchOrb,
            hasSettingsUpdate: appState.hasAvailableUpdate,
            themePalette: preferences.themePalette,
            onSelect: handleMinimalTabSelection
          )
          .padding(.horizontal, 18)
          .padding(.bottom, 6)
          .opacity(isFloatingTabBarHidden ? 0 : 1)
          .offset(y: isFloatingTabBarHidden ? 28 : 0)
          .scaleEffect(isFloatingTabBarHidden && !reduceMotion ? 0.96 : 1)
          .allowsHitTesting(!isFloatingTabBarHidden)
          .accessibilityHidden(isFloatingTabBarHidden)
          .animation(
            reduceMotion
              ? .easeOut(duration: 0.16)
              : .spring(response: 0.30, dampingFraction: 0.86),
            value: isFloatingTabBarHidden
          )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
      }
    }
    .onAppear {
      Self.syncActiveTabBarTint(for: colorScheme, palette: preferences.themePalette)
    }
    .onChange(of: preferences.themePalette) { _, next in
      Self.syncActiveTabBarTint(for: colorScheme, palette: next)
    }
    .onChange(of: colorScheme) { _, next in
      Self.syncActiveTabBarTint(for: next, palette: preferences.themePalette)
    }
    .onChange(of: coordinator.selectedSection) { _, _ in
      Self.syncActiveTabBarTint(for: colorScheme, palette: preferences.themePalette)
    }
    .onChange(of: preferences.useMinimalIconTabBar) { _, _ in
      Self.syncActiveTabBarTint(for: colorScheme, palette: preferences.themePalette)
    }
    .onChange(of: preferences.showTabBarSearch) { _, showSearch in
      if !showSearch && coordinator.selectedSection == .search {
        coordinator.selectedSection = .subscriptions
      }
    }
    .background {
      SearchTabRetapObserver(
        isEnabled: !preferences.useMinimalIconTabBar && preferences.showTabBarSearch,
        isSearchSelected: coordinator.selectedSection == .search,
        onRetapSearch: {
          coordinator.requestSearchFocus()
        }
      )
      .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private func searchTabContent(activeTint: Color) -> some View {
    NavigationStack {
      GlobalSearchView()
        .background {
          NavigationStackDepthObserver { isPushed in
            updatePushedState(for: .search, isPushed: isPushed)
          }
          .allowsHitTesting(false)
        }
        .toolbar(nativeTabBarVisibility, for: .tabBar)
    }
    .tint(activeTint)
    .toolbar(nativeTabBarVisibility, for: .tabBar)
  }

  private func updatePushedState(for section: AppSection, isPushed: Bool) {
    if isPushed {
      pushedSections.insert(section)
    } else {
      pushedSections.remove(section)
    }
  }

  private func handleMinimalTabSelection(_ section: AppSection) {
    if section == .search && coordinator.selectedSection == .search {
      triggerSelectionFeedback()
      coordinator.requestSearchFocus()
      return
    }
    guard coordinator.selectedSection != section else { return }
    triggerSelectionFeedback()
    coordinator.selectedSection = section
  }

  private func triggerSelectionFeedback() {
    let generator = UISelectionFeedbackGenerator()
    generator.prepare()
    generator.selectionChanged()
  }

  /// 同步刷新当前窗口内活跃 `UITabBar` 实例的 `tintColor`（不触碰全局 `UITabBar.appearance()`），
  /// 彻底避免在隐藏 TabBar 的二级设置页切换主题配色返回首页时，底栏仍残留旧主题强调色。
  @MainActor
  static func syncActiveTabBarTint(for colorScheme: ColorScheme, palette: SubStoreThemePalette) {
    let tint = palette.resolvedControlUIColor(dark: colorScheme == .dark)
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      for window in scene.windows {
        updateTabBars(in: window, tintColor: tint)
      }
    }
  }

  @MainActor
  private static func updateTabBars(in view: UIView, tintColor: UIColor) {
    if let tabBar = view as? UITabBar {
      if tabBar.tintColor != tintColor {
        tabBar.tintColor = tintColor
      }
    }
    for subview in view.subviews {
      updateTabBars(in: subview, tintColor: tintColor)
    }
  }

  /// 仅为 iOS 18–25 配置 `UITabBarAppearance` 降灰样式；
  /// iOS 26+ 彻底交由 Liquid Glass 原生渲染，严禁覆写 `UITabBar.appearance()` / `UITabBarItem.appearance()` 避免深色 trait 冲突。
  private static func configureTabBarAppearance() {
    if #available(iOS 26.0, *) {
      return
    }
    let appearance = UITabBarAppearance()
    appearance.configureWithDefaultBackground()
    let layouts = [
      appearance.stackedLayoutAppearance,
      appearance.inlineLayoutAppearance,
      appearance.compactInlineLayoutAppearance,
    ]
    for layout in layouts {
      layout.normal.iconColor = SubStorePalette.uiIconInk
      layout.normal.titleTextAttributes = [.foregroundColor: SubStorePalette.uiInk3]
      layout.selected.iconColor = SubStorePalette.uiControl
      layout.selected.titleTextAttributes = [.foregroundColor: SubStorePalette.uiControl]
    }
    let tabBar = UITabBar.appearance()
    tabBar.standardAppearance = appearance
    tabBar.scrollEdgeAppearance = appearance
  }
}

// MARK: - 定制流畅线性矢量图标体系（24×24 归一化画布）

/// 极简悬浮底栏定制几何线性矢量图标（基于 `24×24` 归一化画布等比缩放）。
nonisolated struct MinimalTabIconShape: Shape, Sendable {
  enum Kind: String, CaseIterable, Hashable, Sendable {
    case subscriptions
    case files
    case distribution
    case settings
    case search

    init?(section: AppSection) {
      switch section {
      case .subscriptions: self = .subscriptions
      case .files: self = .files
      case .distribution: self = .distribution
      case .settings: self = .settings
      case .search: self = .search
      case .sync, .shares, .archives: return nil
      }
    }
  }

  let kind: Kind

  func path(in rect: CGRect) -> Path {
    let side = min(rect.width, rect.height)
    guard side > 0 else { return Path() }
    let scale = side / 24.0
    let originX = rect.midX - side / 2.0
    let originY = rect.midY - side / 2.0

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: originX + x * scale, y: originY + y * scale)
    }

    func circleRect(cx: CGFloat, cy: CGFloat, r: CGFloat) -> CGRect {
      CGRect(
        x: originX + (cx - r) * scale,
        y: originY + (cy - r) * scale,
        width: r * 2.0 * scale,
        height: r * 2.0 * scale
      )
    }

    var path = Path()
    switch kind {
    case .subscriptions:
      // 圆润托盘框 roundedRect(3.5, 4.5, 17, 15, r: 4.8)
      path.addRoundedRect(
        in: CGRect(
          x: originX + 3.5 * scale,
          y: originY + 4.5 * scale,
          width: 17.0 * scale,
          height: 15.0 * scale
        ),
        cornerSize: CGSize(width: 4.8 * scale, height: 4.8 * scale)
      )
      // 居中下凹托盘线
      path.move(to: pt(3.5, 11.8))
      path.addLine(to: pt(8.3, 11.8))
      path.addCurve(
        to: pt(12.0, 13.7),
        control1: pt(9.0, 11.8),
        control2: pt(9.5, 13.7)
      )
      path.addCurve(
        to: pt(15.7, 11.8),
        control1: pt(14.5, 13.7),
        control2: pt(15.0, 11.8)
      )
      path.addLine(to: pt(20.5, 11.8))
      // 顶部订阅横条
      path.move(to: pt(9.0, 8.2))
      path.addLine(to: pt(15.0, 8.2))

    case .files:
      // 圆角折角文档轮廓
      path.move(to: pt(7.8, 3.5))
      path.addLine(to: pt(13.4, 3.5))
      path.addCurve(
        to: pt(15.3, 4.3),
        control1: pt(14.1, 3.5),
        control2: pt(14.8, 3.8)
      )
      path.addLine(to: pt(18.7, 7.7))
      path.addCurve(
        to: pt(19.5, 9.6),
        control1: pt(19.2, 8.2),
        control2: pt(19.5, 8.9)
      )
      path.addLine(to: pt(19.5, 16.6))
      path.addCurve(
        to: pt(15.6, 20.5),
        control1: pt(19.5, 18.8),
        control2: pt(17.8, 20.5)
      )
      path.addLine(to: pt(8.4, 20.5))
      path.addCurve(
        to: pt(4.5, 16.6),
        control1: pt(6.2, 20.5),
        control2: pt(4.5, 18.8)
      )
      path.addLine(to: pt(4.5, 7.4))
      path.addCurve(
        to: pt(7.8, 3.5),
        control1: pt(4.5, 5.2),
        control2: pt(5.9, 3.5)
      )
      path.closeSubpath()
      // 折角
      path.move(to: pt(13.8, 3.8))
      path.addLine(to: pt(13.8, 7.4))
      path.addCurve(
        to: pt(15.4, 9.0),
        control1: pt(13.8, 8.3),
        control2: pt(14.5, 9.0)
      )
      path.addLine(to: pt(19.2, 9.0))
      // 双行线
      path.move(to: pt(8.5, 13.0))
      path.addLine(to: pt(15.5, 13.0))
      path.move(to: pt(8.5, 16.4))
      path.addLine(to: pt(12.8, 16.4))

    case .distribution:
      // 流畅圆角纸飞机折痕线
      path.move(to: pt(19.8, 4.4))
      path.addLine(to: pt(10.6, 13.6))
      // 纸飞机外轮廓
      path.move(to: pt(19.8, 4.4))
      path.addLine(to: pt(13.7, 19.8))
      path.addCurve(
        to: pt(12.1, 19.7),
        control1: pt(13.4, 20.5),
        control2: pt(12.4, 20.4)
      )
      path.addLine(to: pt(9.9, 14.1))
      path.addLine(to: pt(4.3, 11.9))
      path.addCurve(
        to: pt(4.2, 10.3),
        control1: pt(3.6, 11.6),
        control2: pt(3.5, 10.6)
      )
      path.closeSubpath()

    case .settings:
      // 极简双轨滑块：上轨 + 圆钮
      path.move(to: pt(4.5, 8.2))
      path.addLine(to: pt(9.2, 8.2))
      path.move(to: pt(15.2, 8.2))
      path.addLine(to: pt(19.5, 8.2))
      path.addEllipse(in: circleRect(cx: 12.2, cy: 8.2, r: 2.7))
      // 下轨 + 圆钮
      path.move(to: pt(4.5, 15.8))
      path.addLine(to: pt(11.5, 15.8))
      path.move(to: pt(17.5, 15.8))
      path.addLine(to: pt(19.5, 15.8))
      path.addEllipse(in: circleRect(cx: 14.5, cy: 15.8, r: 2.7))

    case .search:
      // 光学放大镜
      path.addEllipse(in: circleRect(cx: 10.8, cy: 10.8, r: 6.6))
      path.move(to: pt(15.9, 15.9))
      path.addLine(to: pt(20.1, 20.1))
    }

    return path
  }
}

struct MinimalTabIcon: View {
  let kind: MinimalTabIconShape.Kind
  let size: CGFloat
  let lineWidth: CGFloat
  let color: Color

  var body: some View {
    MinimalTabIconShape(kind: kind)
      .stroke(
        color,
        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
      )
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

// MARK: - 悬浮液态玻璃纯图标底栏

struct FloatingIconTabBar: View {
  let selectedSection: AppSection
  let showSearch: Bool
  let separateSearchOrb: Bool
  let hasSettingsUpdate: Bool
  let themePalette: SubStoreThemePalette
  let onSelect: (AppSection) -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @Namespace private var selectionNamespace

  private var mainCapsuleTabs: [AppSection] {
    if showSearch && !separateSearchOrb {
      return AppSection.phoneTabs + [.search]
    }
    return AppSection.phoneTabs
  }

  private var showsStandaloneSearchOrb: Bool {
    showSearch && separateSearchOrb
  }

  private var activeTint: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: themePalette)
  }

  private var selectedIconColor: Color {
    if themePalette == .system {
      return colorScheme == .dark ? Color(hex: 0xFFFFFF) : Color(hex: 0x18181B)
    }
    return activeTint
  }

  private var unselectedIconColor: Color {
    let base = colorScheme == .dark ? Color(hex: 0xFFFFFF) : Color(hex: 0x18181B)
    return base.opacity(0.74)
  }

  private var selectionPillFill: Color {
    if themePalette == .system {
      return colorScheme == .dark
        ? Color.white.opacity(0.14)
        : Color.primary.opacity(0.08)
    }
    return activeTint.opacity(colorScheme == .dark ? 0.22 : 0.13)
  }

  private var selectionAnimation: Animation {
    reduceMotion
      ? .easeInOut(duration: 0.16)
      : .spring(response: 0.32, dampingFraction: 0.82)
  }

  var body: some View {
    barContainer
      .animation(selectionAnimation, value: selectedSection)
      .animation(selectionAnimation, value: showSearch)
      .animation(selectionAnimation, value: separateSearchOrb)
  }

  @ViewBuilder
  private var barContainer: some View {
    if !reduceTransparency, #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: 11) {
        barRow
      }
    } else {
      barRow
    }
  }

  private var barRow: some View {
    HStack(spacing: 11) {
      mainCapsule

      if showsStandaloneSearchOrb {
        standaloneSearchOrb
          .transition(.scale(scale: 0.72).combined(with: .opacity))
      }
    }
  }

  private var mainCapsule: some View {
    HStack(spacing: 0) {
      ForEach(mainCapsuleTabs) { section in
        mainCapsuleButton(for: section)
      }
    }
    .padding(4)
    .frame(maxWidth: .infinity)
    .frame(height: 60)
    .floatingTabBarGlass(in: Capsule())
  }

  private func mainCapsuleButton(for section: AppSection) -> some View {
    let isSelected = selectedSection == section
    let showUpdateDot = section == .settings && hasSettingsUpdate
    let iconKind = MinimalTabIconShape.Kind(section: section) ?? .subscriptions

    return Button {
      onSelect(section)
    } label: {
      ZStack {
        if isSelected {
          Capsule()
            .fill(selectionPillFill)
            .frame(height: 52)
            .matchedGeometryEffect(id: "floatingActiveTab", in: selectionNamespace)
        }

        MinimalTabIcon(
          kind: iconKind,
          size: 28,
          lineWidth: 2.3,
          color: isSelected ? selectedIconColor : unselectedIconColor
        )
        .overlay(alignment: .topTrailing) {
          if showUpdateDot {
            Circle()
              .fill(SubStorePalette.attentionDot)
              .frame(width: 7.5, height: 7.5)
              .offset(x: 3, y: -1)
              .accessibilityHidden(true)
          }
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 52)
      .contentShape(Capsule())
    }
    .buttonStyle(FloatingTabItemButtonStyle())
    .accessibilityLabel(section.title)
    .accessibilityValue(showUpdateDot ? Text("新") : Text(""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("floating-tab-\(section.rawValue)")
  }

  private var standaloneSearchOrb: some View {
    let isSelected = selectedSection == .search
    return Button {
      onSelect(.search)
    } label: {
      ZStack {
        if isSelected {
          Circle()
            .fill(selectionPillFill)
            .frame(width: 52, height: 52)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }

        MinimalTabIcon(
          kind: .search,
          size: 27,
          lineWidth: 2.35,
          color: isSelected ? selectedIconColor : unselectedIconColor
        )
      }
      .frame(width: 60, height: 60)
      .contentShape(Circle())
    }
    .buttonStyle(FloatingTabItemButtonStyle())
    .floatingTabBarGlass(in: Circle())
    .accessibilityLabel(AppSection.search.title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("floating-tab-search-orb")
  }
}

private struct FloatingTabItemButtonStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
      .animation(
        reduceMotion ? nil : .easeOut(duration: 0.12),
        value: configuration.isPressed
      )
  }
}

extension View {
  fileprivate func floatingTabBarGlass<S: InsettableShape>(in shape: S) -> some View {
    modifier(FloatingTabBarGlassModifier(shape: shape))
  }
}

private struct FloatingTabBarGlassModifier<S: InsettableShape>: ViewModifier {
  let shape: S

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    if reduceTransparency {
      content
        .background {
          shape
            .fill(SubStorePalette.card)
            .overlay {
              shape.strokeBorder(SubStorePalette.lineStrong, lineWidth: 0.75)
            }
            .shadow(
              color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.10),
              radius: 14,
              y: 6
            )
        }
        .contentShape(shape)
    } else if #available(iOS 26.0, *) {
      content
        .glassEffect(.regular.interactive(), in: shape)
    } else {
      content
        .background {
          ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(
              colorScheme == .dark
                ? Color.white.opacity(0.05)
                : Color.white.opacity(0.45)
            )
          }
          .overlay {
            shape.strokeBorder(
              LinearGradient(
                colors: colorScheme == .dark
                  ? [Color.white.opacity(0.24), Color.white.opacity(0.08)]
                  : [Color.white.opacity(0.85), Color.black.opacity(0.08)],
                startPoint: .top,
                endPoint: .bottom
              ),
              lineWidth: 0.75
            )
          }
          .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.11),
            radius: 16,
            y: 7
          )
        }
        .contentShape(shape)
    }
  }
}

// MARK: - 导航栈深度监听（进入二级页自动平滑隐藏悬浮底栏）

/// 轻量无侵入监听当前 Tab 所在 `UINavigationController` 的视图栈深度，
/// 精准处理常规 push/pop 及交互式侧滑返回中途取消与完成，避免悬浮底栏遮挡二级页底部内容。
private struct NavigationStackDepthObserver: UIViewControllerRepresentable {
  let onPushedChange: @MainActor (Bool) -> Void

  func makeUIViewController(context: Context) -> ObserverController {
    let controller = ObserverController()
    controller.onPushedChange = onPushedChange
    return controller
  }

  func updateUIViewController(_ uiViewController: ObserverController, context: Context) {
    uiViewController.onPushedChange = onPushedChange
  }

  final class ObserverController: UIViewController {
    var onPushedChange: (@MainActor (Bool) -> Void)?

    private var desiredIsPushed: Bool?
    private var lastDeliveredIsPushed: Bool?

    override func didMove(toParent parent: UIViewController?) {
      super.didMove(toParent: parent)
      syncDepth()
    }

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      syncDepth()
      observeTransitionCoordinator(isAppearing: true)
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      syncDepth()
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      syncDepth()
      observeTransitionCoordinator(isAppearing: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
      super.viewDidDisappear(animated)
      syncDepth()
    }

    private func observeTransitionCoordinator(isAppearing: Bool) {
      guard let coordinator = transitionCoordinator else { return }
      coordinator.notifyWhenInteractionChanges { [weak self] context in
        guard let self else { return }
        if context.isCancelled {
          self.report(isPushed: isAppearing)
        } else {
          self.syncDepth()
        }
      }
      coordinator.animate(alongsideTransition: nil) { [weak self] _ in
        self?.syncDepth()
      }
    }

    private func syncDepth() {
      let depth = enclosingNavigationController?.viewControllers.count ?? 1
      report(isPushed: depth > 1)
    }

    private func report(isPushed: Bool) {
      desiredIsPushed = isPushed
      guard isPushed != lastDeliveredIsPushed else { return }
      Task { @MainActor [weak self] in
        guard let self, let target = self.desiredIsPushed else { return }
        guard target != self.lastDeliveredIsPushed else { return }
        self.lastDeliveredIsPushed = target
        self.onPushedChange?(target)
      }
    }

    private var enclosingNavigationController: UINavigationController? {
      if let nav = navigationController {
        return nav
      }
      var responder: UIResponder? = view.next
      while let current = responder {
        if let nav = current as? UINavigationController {
          return nav
        }
        if let vc = current as? UIViewController, let nav = vc.navigationController {
          return nav
        }
        responder = current.next
      }
      return nil
    }
  }
}

// MARK: - 经典原生 TabBar 二次点击搜索监听

/// 监听已处于「搜索」Tab 时再次点击底栏右侧搜索按钮（包括从其他 Tab 双击搜索按钮的第二下），
/// 使用非拦截（`cancelsTouchesInView = false`）并存手势识别，零侵入 `UITabBarController.delegate`。
private struct SearchTabRetapObserver: UIViewControllerRepresentable {
  let isEnabled: Bool
  let isSearchSelected: Bool
  let onRetapSearch: @MainActor () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      isEnabled: isEnabled,
      isSearchSelected: isSearchSelected,
      onRetapSearch: onRetapSearch
    )
  }

  func makeUIViewController(context: Context) -> ObserverController {
    let controller = ObserverController()
    controller.onAttach = { [weak coordinator = context.coordinator] tabBar in
      coordinator?.attach(to: tabBar)
    }
    return controller
  }

  func updateUIViewController(_ uiViewController: ObserverController, context: Context) {
    context.coordinator.isEnabled = isEnabled
    context.coordinator.isSearchSelected = isSearchSelected
    context.coordinator.onRetapSearch = onRetapSearch
    uiViewController.attachTabBarIfAvailable()
  }

  final class ObserverController: UIViewController {
    var onAttach: ((UITabBar) -> Void)?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      attachTabBarIfAvailable()
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      attachTabBarIfAvailable()
    }

    func attachTabBarIfAvailable() {
      if let tabBar = tabBarController?.tabBar {
        onAttach?(tabBar)
        return
      }
      if let window = view.window, let tabBar = Self.findTabBar(in: window) {
        onAttach?(tabBar)
      }
    }

    private static func findTabBar(in view: UIView) -> UITabBar? {
      if let tabBar = view as? UITabBar { return tabBar }
      for subview in view.subviews {
        if let found = findTabBar(in: subview) { return found }
      }
      return nil
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var isEnabled: Bool
    var isSearchSelected: Bool
    var onRetapSearch: @MainActor () -> Void

    private weak var attachedTabBar: UITabBar?
    private weak var recognizer: UITapGestureRecognizer?

    init(
      isEnabled: Bool,
      isSearchSelected: Bool,
      onRetapSearch: @MainActor @escaping () -> Void
    ) {
      self.isEnabled = isEnabled
      self.isSearchSelected = isSearchSelected
      self.onRetapSearch = onRetapSearch
    }

    func attach(to tabBar: UITabBar) {
      guard attachedTabBar !== tabBar else { return }
      if let existing = recognizer, let oldBar = attachedTabBar {
        oldBar.removeGestureRecognizer(existing)
      }
      let tap = UITapGestureRecognizer(target: self, action: #selector(handleTabBarTap(_:)))
      tap.cancelsTouchesInView = false
      tap.delaysTouchesBegan = false
      tap.delaysTouchesEnded = false
      tap.delegate = self
      tabBar.addGestureRecognizer(tap)
      attachedTabBar = tabBar
      recognizer = tap
    }

    @objc
    private func handleTabBarTap(_ sender: UITapGestureRecognizer) {
      guard isEnabled, isSearchSelected, let tabBar = attachedTabBar else { return }
      let location = sender.location(in: tabBar)
      guard tabBar.bounds.width > 0 else { return }
      // 搜索入口固定位于底栏最右侧（iOS 26 独立搜索圆钮或 iOS 18 第 5 个 Tab 槽位）。
      if location.x >= tabBar.bounds.width * 0.78 {
        onRetapSearch()
      }
    }

    nonisolated func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      true
    }
  }
}
