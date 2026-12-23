import SwiftUI
import UIKit

extension EnvironmentValues {
  /// 标记当前视图位于模态弹窗（Sheet）内；液态玻璃/磨砂模式下跳过绘制底层主题流光或实色工作台画布，保留弹窗原始无色透明液态玻璃背景。
  @Entry var subStoreInModalSheet = false
}

/// 按 Header 与 Content 实测高度自适应 Detent 的底部弹窗，短内容紧贴、超屏或接近 75% 屏高直接起于 `.large`。
struct FittedSheet<Header: View, Content: View>: View {
  var desk = false
  var prefersLarge = false
  @ViewBuilder var header: Header
  @ViewBuilder var content: Content

  @State private var headerHeight: CGFloat = 0
  @State private var contentHeight: CGFloat = 0
  @State private var detent: PresentationDetent

  init(
    desk: Bool = false,
    prefersLarge: Bool = false,
    @ViewBuilder header: () -> Header,
    @ViewBuilder content: () -> Content
  ) {
    self.desk = desk
    self.prefersLarge = prefersLarge
    self.header = header()
    self.content = content()
    _detent = State(initialValue: prefersLarge ? .large : .medium)
  }

  private var referenceScreenHeight: CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return activeScene?.keyWindow?.bounds.height ?? 844
  }

  private var fit: PresentationDetent {
    if prefersLarge { return .large }
    guard contentHeight > 0 else { return .medium }
    let measured = headerHeight + contentHeight + 16
    if measured >= referenceScreenHeight * 0.75 {
      return .large
    }
    return .height(measured)
  }

  private var availableDetents: Set<PresentationDetent> {
    fit == .large ? [.large] : [fit, .large]
  }

  var body: some View {
    VStack(spacing: 0) {
      header
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }

      ScrollView {
        content
          .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
      }
      .contentMargins(.bottom, 24, for: .scrollContent)
      .scrollBounceBehavior(.basedOnSize)
    }
    .presentationDetents(availableDetents, selection: $detent)
    .onChange(of: fit) { _, next in
      if next == .large || detent != .large {
        detent = next
      }
    }
    .subStoreSheet(desk: desk)
  }
}

/// 统一弹窗头部：主标题、可选副文与右侧操作区（默认 32pt 视觉 / 44pt 隐形热区关闭按钮）。
struct SheetHeader<Trail: View>: View {
  let title: Text
  var note: Text?
  var noteLines = 1
  @ViewBuilder var trail: Trail

  init(
    title: Text,
    note: Text? = nil,
    noteLines: Int = 1,
    @ViewBuilder trail: () -> Trail
  ) {
    self.title = title
    self.note = note
    self.noteLines = noteLines
    self.trail = trail()
  }

  var body: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        title
          .font(SubStoreTypography.navTitle)
          .foregroundStyle(SubStorePalette.ink)
          .lineLimit(1)
          .accessibilityAddTraits(.isHeader)
        if let note {
          note
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(noteLines)
            .fixedSize(horizontal: false, vertical: noteLines > 1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .layoutPriority(1)

      trail
    }
    .padding(.leading, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 10)
    .frame(minHeight: 52)
  }
}

extension SheetHeader where Trail == SheetCloseButton {
  init(title: Text, note: Text? = nil, noteLines: Int = 1) {
    self.init(title: title, note: note, noteLines: noteLines) {
      SheetCloseButton()
    }
  }

  init(_ title: String, note: String? = nil, noteLines: Int = 1) {
    self.init(
      title: Text(verbatim: title),
      note: note.map { Text(verbatim: $0) },
      noteLines: noteLines
    ) {
      SheetCloseButton()
    }
  }
}

/// 弹窗圆形关闭钮：视觉 32pt 下沉灰圆底，外部包裹 44×44pt 隐形触控热区。
struct SheetCloseButton: View {
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Button {
      dismiss()
    } label: {
      SubStoreRoundIcon(systemImage: "xmark", size: SubStoreMetrics.Size.sheetCloseVisual)
        .frame(
          width: SubStoreMetrics.Size.minHitTarget,
          height: SubStoreMetrics.Size.minHitTarget
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .padding(-6)
    .accessibilityLabel(L10n.tr("关闭"))
  }
}

/// 圆形浅灰底小图标徽章（液态玻璃下升级为纯净无掺色玻璃圆钮）。
struct SubStoreRoundIcon: View {
  let systemImage: String
  var size: CGFloat = SubStoreMetrics.Size.sheetCloseVisual

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  var body: some View {
    let icon = Image(systemName: systemImage)
      .font(SubStoreTypography.icon(size * 0.44, .semibold))
      .foregroundStyle(SubStorePalette.ink2)
      .frame(width: size, height: size)

    switch effectiveMaterial {
    case .liquidGlass:
      if #available(iOS 26.0, *) {
        icon
          .glassEffect(Glass.regular.interactive(), in: Circle())
          .overlay {
            Circle()
              .strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.76),
                lineWidth: 0.75
              )
              .allowsHitTesting(false)
          }
      } else {
        icon
          .background(.ultraThinMaterial, in: Circle())
          .overlay {
            Circle()
              .strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.70),
                lineWidth: 0.75
              )
              .allowsHitTesting(false)
          }
      }
    case .acrylic:
      icon
        .background(.regularMaterial, in: Circle())
        .overlay {
          Circle()
            .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
            .allowsHitTesting(false)
        }
    case .solid:
      icon
        .background(SubStorePalette.subtle, in: Circle())
    }
  }
}

/// 弹窗底部操作区：可选顶部 0.5pt 发丝分割线，承载主次操作按钮；液态玻璃模式下启用纯净悬浮玻璃按钮。
struct SheetFooter<Content: View>: View {
  var showsTopDivider = false
  @ViewBuilder var content: Content

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  init(showsTopDivider: Bool = false, @ViewBuilder content: () -> Content) {
    self.showsTopDivider = showsTopDivider
    self.content = content()
  }

  private var isLiquidGlass: Bool {
    guard !reduceTransparency else { return false }
    return (preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material) == .liquidGlass
  }

  var body: some View {
    Group {
      if isLiquidGlass {
        SubStoreGlassContainer(spacing: 8) {
          HStack(spacing: 8) {
            content
          }
          .environment(\.subStoreGlassButtons, true)
        }
      } else {
        HStack(spacing: 8) {
          content
        }
      }
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
    .padding(.top, 10)
    .padding(.bottom, 8)
    .frame(maxWidth: .infinity)
    .overlay(alignment: .top) {
      if showsTopDivider {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
      }
    }
  }
}

/// 弹窗容器材质修饰符：
/// - 液态玻璃模式：使用原始无色透明液态玻璃背景（iOS 26 原生系统 Liquid Glass Sheet，iOS 18–25 为 `.ultraThinMaterial`），绝不混入主题色或流光；
/// - 轻度磨砂模式：使用中性 `.regularMaterial`；
/// - 纯色实底 / 降低透明度模式：使用中性实底（`SubStorePalette.desk` / `SubStorePalette.card`），同样不掺入主题流光。
private struct SubStoreSheetPresentationModifier: ViewModifier {
  let desk: Bool

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  @ViewBuilder
  func body(content: Content) -> some View {
    let base = content
      .environment(\.subStoreInModalSheet, true)
      .environment(\.locale, preferences?.effectiveLocale ?? AppLocalization.currentLocale)
      .presentationDragIndicator(.visible)
      .presentationCornerRadius(SubStoreMetrics.Radius.adaptiveSheet)

    switch effectiveMaterial {
    case .liquidGlass:
      if #available(iOS 26.0, *) {
        // 不覆盖 iOS 26 原生 Sheet 材质，保留系统原始无色透明 Liquid Glass 玻璃外壳。
        base
      } else {
        base.presentationBackground(.ultraThinMaterial)
      }
    case .acrylic:
      base.presentationBackground(.regularMaterial)
    case .solid:
      base.presentationBackground(desk ? SubStorePalette.desk : SubStorePalette.card)
    }
  }
}

extension View {
  /// Sub-Store 统一弹窗容器外观：液态玻璃下采用原始无色透明玻璃背景（不加主题色），并标记弹窗环境以阻止内部表单重复绘制流光底板。
  func subStoreSheet(desk: Bool = false) -> some View {
    modifier(SubStoreSheetPresentationModifier(desk: desk))
  }
}
