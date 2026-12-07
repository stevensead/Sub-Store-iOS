import SwiftUI

/// 液态玻璃在 iOS 18–25 或开启“降低透明度”时的回退外观分类。
enum SubStoreGlassFallback: Sendable {
  /// 常规页面上的悬浮按钮、胶囊、卡片与菜单：半透明磨砂 + 提亮层 + 0.5pt 发丝边 + 轻阴影。
  case surface
  /// 底部操作托盘与浮动容器：磨砂叠加 `SubStorePalette.tray`。
  case tray
  /// 深色全屏覆盖层（扫码/媒体预览底栏）：暗色磨砂与细白高光描边。
  case darkOverlay
}

extension View {
  /// 双轨玻璃材质：iOS 26+ 未开启降低透明度时使用原生 Liquid Glass；
  /// iOS 18–25 使用等价磨砂回退；开启降低透明度时退回纯色卡片 + `SubStoreRaise.card`。
  func subStoreGlass<S: InsettableShape>(
    _ fallback: SubStoreGlassFallback = .surface,
    in shape: S,
    interactive: Bool = false,
    tint: Color? = nil
  ) -> some View {
    modifier(
      SubStoreGlassModifier(
        fallback: fallback,
        shape: shape,
        interactive: interactive,
        tint: tint
      )
    )
  }

  /// 双轨玻璃按钮样式兼容封装：iOS 26+ 使用系统 `.glass` / `.glassProminent`，
  /// iOS 18–25 或开启降低透明度时回退为贴合 Sub-Store 视觉语言的磨砂/语义按钮。
  func subStoreGlassButton(prominent: Bool = false) -> some View {
    modifier(SubStoreGlassButtonModifier(prominent: prominent))
  }

  /// 兼容导航栏主副标题：iOS 26+ 使用原生 `navigationSubtitle`，iOS 18–25 回退为双行居中标题栏。
  @ViewBuilder
  func subStoreNavigationTitle(_ title: Text, subtitle: Text?) -> some View {
    if #available(iOS 26.0, *) {
      if let subtitle {
        navigationTitle(title)
          .navigationSubtitle(subtitle)
      } else {
        navigationTitle(title)
      }
    } else {
      navigationTitle(title)
        .toolbar {
          if let subtitle {
            ToolbarItem(placement: .principal) {
              SubStoreNavTitleStack(title: title) {
                subtitle
                  .font(SubStoreTypography.pill)
                  .foregroundStyle(SubStorePalette.ink3)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }
          }
        }
    }
  }

  /// 兼容 iOS 26 顶部硬边缘滚动过渡效果；iOS 18–25 透传系统默认导航栏磨砂。
  @ViewBuilder
  func subStoreScrollEdgeHardTop() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectStyle(.hard, for: .top)
    } else {
      self
    }
  }

  /// 兼容 iOS 26 顶部柔隐滚动边缘效果；与 `safeAreaBar(edge: .top)` 协同，避免主题渐变背景在滚动后出现白底遮罩。
  @ViewBuilder
  func subStoreScrollEdgeSoftTop() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectStyle(.soft, for: .top)
    } else {
      self
    }
  }

  /// 兼容 iOS 26 底部柔隐滚动边缘效果；消除滚动表单/列表内容穿透 Liquid Glass TabBar 产生的折射叠字。
  @ViewBuilder
  func subStoreScrollEdgeSoftBottom() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectStyle(.soft, for: .bottom)
    } else {
      self
    }
  }

  /// 导航栏主提交确认按钮强调样式：iOS 26 使用高对比实底主钮（适配纯白前景防深色默认外观发白），iOS 18–25 使用控制强调半粗体。
  @ViewBuilder
  func subStoreToolbarConfirmAction() -> some View {
    if #available(iOS 26.0, *) {
      fontWeight(.semibold)
        .buttonStyle(.borderedProminent)
        .tint(SubStorePalette.swipeControl)
    } else {
      fontWeight(.semibold)
        .foregroundStyle(SubStorePalette.control)
    }
  }

  /// 兼容 iOS 26 `safeAreaBar`；iOS 18–25 回退为无间距 `safeAreaInset`。
  @ViewBuilder
  func subStoreSafeAreaBar<Content: View>(
    edge: VerticalEdge = .top,
    @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    if #available(iOS 26.0, *) {
      safeAreaBar(edge: edge, content: content)
    } else {
      safeAreaInset(edge: edge, spacing: 0, content: content)
    }
  }

  /// 兼容 iOS 26/27 原生底栏滚动收起策略；iOS 18–25 透传。
  /// - `.systemMinimize`：应用系统原生 `.tabBarMinimizeBehavior(.onScrollDown)`；
  /// - `.compactShrink` / `.alwaysExpanded`：锁定 `.tabBarMinimizeBehavior(.never)`，由桥接器执行居中缩小或保持常驻展开。
  @ViewBuilder
  func subStoreTabBarScrollBehavior(_ behavior: TabBarScrollBehavior) -> some View {
    if #available(iOS 26.0, *) {
      switch behavior {
      case .systemMinimize:
        tabBarMinimizeBehavior(.onScrollDown)
      case .compactShrink, .alwaysExpanded:
        tabBarMinimizeBehavior(.never)
      }
    } else {
      self
    }
  }

  /// 兼容 iOS 26 向下滚动收起底栏；iOS 18–25 透传。
  @ViewBuilder
  func subStoreTabBarMinimizeOnScrollDown() -> some View {
    subStoreTabBarScrollBehavior(.systemMinimize)
  }
}

/// 兼容 iOS 26 `GlassEffectContainer`；iOS 18–25 直接渲染内容。
struct SubStoreGlassContainer<Content: View>: View {
  var spacing: CGFloat?
  @ViewBuilder var content: () -> Content

  init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.spacing = spacing
    self.content = content
  }

  var body: some View {
    if #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: spacing) {
        content()
      }
    } else {
      content()
    }
  }
}

/// 兼容 iOS 26 `ToolbarSpacer(.fixed, ...)`；iOS 18–25 自动省略。
struct SubStoreToolbarSpacer: ToolbarContent {
  var placement: ToolbarItemPlacement = .topBarTrailing

  var body: some ToolbarContent {
    if #available(iOS 26.0, *) {
      ToolbarSpacer(.fixed, placement: placement)
    }
  }
}

// MARK: - 内部实现

private struct SubStoreGlassModifier<S: InsettableShape>: ViewModifier {
  let fallback: SubStoreGlassFallback
  let shape: S
  let interactive: Bool
  let tint: Color?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    if reduceTransparency {
      content
        .background {
          SubStoreReducedTransparencyBackdrop(shape: shape, tint: tint, fallback: fallback)
        }
        .contentShape(shape)
    } else if #available(iOS 26.0, *) {
      let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
      content.glassEffect(interactive ? base.interactive() : base, in: shape)
    } else {
      content
        .background {
          SubStoreGlassFallbackBackdrop(shape: shape, tint: tint, fallback: fallback)
        }
        .contentShape(shape)
    }
  }
}

private struct SubStoreGlassButtonModifier: ViewModifier {
  let prominent: Bool
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    if !reduceTransparency, #available(iOS 26.0, *) {
      if prominent {
        content.buttonStyle(.glassProminent)
      } else {
        content.buttonStyle(.glass)
      }
    } else {
      content.buttonStyle(SubStoreCompatGlassButtonStyle(prominent: prominent))
    }
  }
}

/// iOS 18–25 或降低透明度下的玻璃按钮回退样式。
private struct SubStoreCompatGlassButtonStyle: ButtonStyle {
  let prominent: Bool
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  func makeBody(configuration: Configuration) -> some View {
    let shape = Capsule()
    configuration.label
      .font(SubStoreTypography.button)
      .foregroundStyle(prominent ? SubStorePalette.primaryInk : SubStorePalette.ink)
      .padding(.horizontal, 14)
      .frame(minHeight: SubStoreMetrics.Size.buttonRegularHeight)
      .background {
        if prominent {
          shape.fill(SubStorePalette.primaryBg)
            .overlay(shape.strokeBorder(SubStorePalette.control.opacity(0.24), lineWidth: 0.5))
        } else if reduceTransparency {
          Color.clear.raised(.control, in: shape)
        } else {
          SubStoreGlassFallbackBackdrop(shape: shape, tint: nil, fallback: .surface)
        }
      }
      .contentShape(shape)
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .opacity(configuration.isPressed ? 0.78 : isEnabled ? 1 : 0.45)
      .animation(reduceMotion ? nil : SubStoreMetrics.Motion.pressEaseOut, value: configuration.isPressed)
  }
}

private struct SubStoreReducedTransparencyBackdrop<S: InsettableShape>: View {
  let shape: S
  let tint: Color?
  let fallback: SubStoreGlassFallback

  var body: some View {
    let baseFill: Color =
      switch fallback {
      case .surface: SubStorePalette.card
      case .tray: SubStorePalette.tray
      case .darkOverlay: SubStorePalette.toast
      }
    Color.clear
      .raised(.card, in: shape, fill: baseFill)
      .overlay {
        if let tint {
          shape.fill(tint)
        }
      }
  }
}

private struct SubStoreGlassFallbackBackdrop<S: InsettableShape>: View {
  let shape: S
  let tint: Color?
  let fallback: SubStoreGlassFallback

  var body: some View {
    ZStack {
      switch fallback {
      case .surface:
        shape.fill(.regularMaterial)
        shape.fill(SubStorePalette.glassSurfaceHighlight)
      case .tray:
        shape.fill(.regularMaterial)
        shape.fill(SubStorePalette.tray.opacity(0.76))
      case .darkOverlay:
        shape.fill(.ultraThinMaterial)
        shape.fill(SubStorePalette.glassDarkOverlayFill)
      }
      if let tint {
        shape.fill(tint)
      }
    }
    .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
    .overlay {
      shape.strokeBorder(borderColor, lineWidth: SubStoreMetrics.Size.hairline)
    }
  }

  private var borderColor: Color {
    switch fallback {
    case .surface: SubStorePalette.glassSurfaceBorder
    case .tray: SubStorePalette.line
    case .darkOverlay: SubStorePalette.glassDarkOverlayBorder
    }
  }

  private var shadowColor: Color {
    switch fallback {
    case .surface: SubStorePalette.glassSurfaceShadow
    case .tray: SubStorePalette.glassTrayShadow
    case .darkOverlay: SubStorePalette.glassDarkOverlayShadow
    }
  }

  private var shadowRadius: CGFloat {
    switch fallback {
    case .surface: 5
    case .darkOverlay: 8
    case .tray: 10
    }
  }

  private var shadowY: CGFloat {
    switch fallback {
    case .surface: 2
    case .darkOverlay: 3
    case .tray: 4
    }
  }
}

private struct SubStoreNavTitleStack<Subtitle: View>: View {
  let title: Text
  @ViewBuilder let subtitle: () -> Subtitle

  var body: some View {
    VStack(spacing: 1) {
      title
        .font(SubStoreTypography.navTitle)
        .foregroundStyle(SubStorePalette.ink)
        .lineLimit(1)
        .truncationMode(.middle)
      subtitle()
    }
    .accessibilityElement(children: .combine)
  }
}
