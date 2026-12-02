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

  func body(content: Content) -> some View {
    content
      .toolbar(.hidden, for: .navigationBar)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top > 4
      } action: { _, now in
        scrolled = now
      }
      .overlay(alignment: .bottom) {
        LinearGradient(
          stops: [
            .init(color: bottomFadeColor.opacity(0), location: 0.0),
            .init(color: bottomFadeColor.opacity(0.72), location: 0.34),
            .init(color: bottomFadeColor.opacity(0.95), location: 0.66),
            .init(color: bottomFadeColor, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 84)
        .frame(maxWidth: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        SubStoreTabTopBar(trailing: trailing)
          .background {
            // 仅在滚动超过 4pt 时挂载 .bar 材质与渐变遮罩，静止顶部完全不占离屏模糊合成开销。
            if scrolled {
              Rectangle()
                .fill(.bar)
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
