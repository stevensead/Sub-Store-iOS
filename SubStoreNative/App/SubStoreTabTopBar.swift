import SwiftUI

/// 根 Tab 固定 52pt 顶栏：左侧多后端滑选胶囊，右侧最多 2 枚 `42×42pt GlassCircleButton`。
struct SubStoreTabTopBar<Trailing: View>: View {
  @ViewBuilder var trailing: Trailing

  init(@ViewBuilder trailing: () -> Trailing) {
    self.trailing = trailing()
  }

  var body: some View {
    HStack(spacing: 10) {
      BackendScopeButton()
      Spacer(minLength: 0)
      trailing
    }
    .padding(.horizontal, 16)
    .frame(height: 52)
  }
}

extension SubStoreTabTopBar where Trailing == EmptyView {
  init() {
    self.init { EmptyView() }
  }
}

extension View {
  /// 为根 Tab 页面挂载固定 52pt 顶栏与底部渐隐柔化层：
  /// 隐藏系统导航栏，滚动超过 4pt 后按需挂载 `.bar` 渐隐背景；底部叠加与页面底色一致的柔和渐隐，消除内容穿透 Liquid Glass TabBar 的尖锐叠字。
  func subStoreTabTopBar<Trailing: View>(
    bottomFadeColor: Color = SubStorePalette.app,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) -> some View {
    modifier(SubStoreTabTopBarModifier(bottomFadeColor: bottomFadeColor, trailing: trailing))
  }

  /// 仅含多后端滑选胶囊的固定 52pt 顶栏。
  func subStoreTabTopBar(bottomFadeColor: Color = SubStorePalette.app) -> some View {
    modifier(SubStoreTabTopBarModifier(bottomFadeColor: bottomFadeColor) { EmptyView() })
  }
}

private struct SubStoreTabTopBarModifier<Trailing: View>: ViewModifier {
  let bottomFadeColor: Color
  @ViewBuilder let trailing: () -> Trailing
  @State private var scrolled = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(AppPreferences.self) private var preferences: AppPreferences?

  private var isThemedBackdrop: Bool {
    (preferences?.backdropMode ?? SubStoreThemeRuntime.snapshot.backdrop).isThemed
  }

  private var effectiveBottomFadeColor: Color {
    let material: SubStoreCardMaterial =
      reduceTransparency ? .solid : (preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material)
    return material == .solid ? SubStorePalette.desk : bottomFadeColor
  }

  func body(content: Content) -> some View {
    let fadeColor = effectiveBottomFadeColor
    let base = content
      .toolbar(.hidden, for: .navigationBar)
      .overlay(alignment: .bottom) {
        if !isThemedBackdrop {
          LinearGradient(
            stops: [
              .init(color: fadeColor.opacity(0), location: 0.0),
              .init(color: fadeColor.opacity(0.72), location: 0.34),
              .init(color: fadeColor.opacity(0.95), location: 0.66),
              .init(color: fadeColor, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 84)
          .frame(maxWidth: .infinity)
          .ignoresSafeArea(edges: .bottom)
          .allowsHitTesting(false)
        }
      }

    if !reduceTransparency, #available(iOS 26.0, *) {
      // iOS 26 原生 Liquid Glass 顶栏：使用 safeAreaBar + soft 顶部渐进柔隐，
      // 滚动后文字在胶囊与状态栏背后自然柔化，彻底消除 .bar 材质导致的白色不透明遮罩。
      base
        .subStoreScrollEdgeSoftTop()
        .safeAreaBar(edge: .top, spacing: 0) {
          SubStoreTabTopBar(trailing: trailing)
        }
    } else {
      base
        .onScrollGeometryChange(for: Bool.self) { geometry in
          geometry.contentOffset.y + geometry.contentInsets.top > 4
        } action: { _, now in
          scrolled = now
        }
        .safeAreaInset(edge: .top, spacing: 0) {
          SubStoreTabTopBar(trailing: trailing)
            .background {
              // iOS 18–25 或降低透明度回退：仅在滚动超过 4pt 时挂载顶栏过渡底板；
              // 主题渐变画布下采用更通透的 .ultraThinMaterial，避免白底盖住流光背景。
              if scrolled {
                topBarFallbackBackground
                  .mask {
                    LinearGradient(
                      stops: [
                        .init(color: .black, location: 0.82),
                        .init(color: .clear, location: 1.0),
                      ],
                      startPoint: .top,
                      endPoint: .bottom
                    )
                  }
                  .ignoresSafeArea(edges: .top)
                  .transition(.opacity)
                  .allowsHitTesting(false)
              }
            }
            .animation(
              reduceMotion ? nil : .easeOut(duration: SubStoreMetrics.Motion.barFadeDuration),
              value: scrolled
            )
        }
    }
  }

  @ViewBuilder
  private var topBarFallbackBackground: some View {
    if reduceTransparency {
      Rectangle().fill(effectiveBottomFadeColor)
    } else if isThemedBackdrop {
      Rectangle().fill(.ultraThinMaterial)
    } else {
      Rectangle().fill(.bar)
    }
  }
}
