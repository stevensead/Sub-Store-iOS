import SwiftUI

// MARK: - 页面与骨架屏过渡修饰符

private struct SubStoreTabRevealModifier: ViewModifier {
  let isActive: Bool

  @State private var revealOpacity: Double = 1

  func body(content: Content) -> some View {
    content
      .opacity(revealOpacity)
      .onChange(of: isActive) { wasActive, nowActive in
        guard !wasActive, nowActive else { return }
        revealOpacity = 0.08
        withAnimation(SubStoreMetrics.Motion.pageFade) {
          revealOpacity = 1
        }
      }
  }
}

extension View {
  /// 骨架屏与真实内容之间的短时交叉淡入淡出过渡（0.26s `.easeOut`）。
  func subStoreContentReveal<V: Equatable>(value: V) -> some View {
    animation(SubStoreMetrics.Motion.contentReveal, value: value)
  }

  /// 页面/子分段切换时的柔和淡入淡出过渡（0.22s `.easeInOut`）。
  func subStorePageCrossFade<V: Equatable>(value: V) -> some View {
    animation(SubStoreMetrics.Motion.pageFade, value: value)
  }

  /// 供 `TabView` 各分栏在切入时执行短时淡入过渡，完整保留 iOS 26 Liquid Glass TabBar 原生渲染。
  func subStoreTabReveal(isActive: Bool) -> some View {
    modifier(SubStoreTabRevealModifier(isActive: isActive))
  }
}

// MARK: - 扫光骨架基元

/// 统一平滑扫光修饰符（遵循 `accessibilityReduceMotion`，关闭动画时回退为柔和静态占位）。
private struct SubStoreSkeletonShimmerModifier: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var phase: CGFloat = -1

  func body(content: Content) -> some View {
    if reduceMotion {
      content
    } else {
      content
        .overlay {
          GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            LinearGradient(
              colors: [
                Color.clear,
                SubStorePalette.skeletonHighlight,
                Color.clear,
              ],
              startPoint: .leading,
              endPoint: .trailing
            )
            .frame(width: max(90, width * 0.65))
            .offset(x: phase * (width + max(90, width * 0.65)))
          }
          .allowsHitTesting(false)
        }
        .clipped()
        .onAppear {
          phase = -1
          withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
            phase = 1
          }
        }
    }
  }
}

/// 单个骨架占位块（自动应用圆角与扫光动画；液态玻璃/流光下使用纯净中性透明占位，告别脏灰）。
struct SubStoreSkeletonBlock: View {
  var width: CGFloat?
  var height: CGFloat
  var cornerRadius: CGFloat = 6

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var usesVibrantFill: Bool {
    guard !reduceTransparency else { return false }
    let material = preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
    let backdrop = preferences?.backdropMode ?? SubStoreThemeRuntime.snapshot.backdrop
    return material != .solid || backdrop.isThemed
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let fill: Color =
      if usesVibrantFill {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
      } else {
        SubStorePalette.skeletonBase
      }
    shape
      .fill(fill)
      .frame(width: width, height: height)
      .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
      .modifier(SubStoreSkeletonShimmerModifier())
      .clipShape(shape)
      .accessibilityHidden(true)
  }
}

// MARK: - 1. 一级资源列表骨架屏（订阅 / 文件 / 分发 / 归档）

/// 统一一级资源列表骨架屏：匹配 `resourceListCard()` 的 14pt 圆角独立卡片与 8pt 间距。
struct SubStoreResourceListSkeleton<Header: View>: View {
  enum TrailingKind {
    case none
    case chevron
    case toggle
  }

  var showsSearchBar = true
  var showsChips = true
  var cardCount = 6
  var trailingKind: TrailingKind = .none
  var accessibilityLabelText: String = L10n.tr("正在加载列表")
  @ViewBuilder var header: Header

  private let titleWidths: [CGFloat] = [138, 114, 156, 126, 144, 108, 150]
  private let subtitleWidths: [CGFloat] = [208, 174, 192, 162, 184, 154, 198]

  init(
    showsSearchBar: Bool = true,
    showsChips: Bool = true,
    cardCount: Int = 6,
    trailingKind: TrailingKind = .none,
    accessibilityLabel: String = L10n.tr("正在加载列表"),
    @ViewBuilder header: () -> Header
  ) {
    self.showsSearchBar = showsSearchBar
    self.showsChips = showsChips
    self.cardCount = cardCount
    self.trailingKind = trailingKind
    self.accessibilityLabelText = accessibilityLabel
    self.header = header()
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if Header.self != EmptyView.self {
          header
        }

        if showsSearchBar {
          SubStoreSkeletonBlock(height: SubStoreMetrics.Size.searchFieldHeight, cornerRadius: 12)
            .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        }

        if showsChips {
          HStack(spacing: 8) {
            SubStoreSkeletonBlock(width: 56, height: 30, cornerRadius: 15)
            SubStoreSkeletonBlock(width: 68, height: 30, cornerRadius: 15)
            SubStoreSkeletonBlock(width: 62, height: 30, cornerRadius: 15)
            SubStoreSkeletonBlock(width: 74, height: 30, cornerRadius: 15)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        }

        SubStoreSkeletonBlock(width: 84, height: 13, cornerRadius: 5)
          .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
          .padding(.top, 6)

        VStack(spacing: 0) {
          ForEach(0..<cardCount, id: \.self) { index in
            skeletonCard(index: index)
          }
        }
      }
      .padding(.top, Header.self == EmptyView.self ? 10 : 0)
      .padding(.bottom, SubStoreMetrics.Spacing.tabBottomClearance)
    }
    .scrollDisabled(true)
    .listGround()
    .subStoreScrollEdgeSoftBottom()
    .accessibilityElement(children: .contain)
    .accessibilityLabel(accessibilityLabelText)
  }

  private func skeletonCard(index: Int) -> some View {
    let titleWidth = titleWidths[index % titleWidths.count]
    let subtitleWidth = subtitleWidths[index % subtitleWidths.count]
    return HStack(alignment: .center, spacing: SubStoreMetrics.Spacing.rowIconGap) {
      SubStoreSkeletonBlock(
        width: SubStoreMetrics.Size.resourceIconRegular,
        height: SubStoreMetrics.Size.resourceIconRegular,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          SubStoreSkeletonBlock(width: titleWidth, height: 14, cornerRadius: 5)
          SubStoreSkeletonBlock(width: 40, height: 16, cornerRadius: 5)
        }
        SubStoreSkeletonBlock(width: subtitleWidth, height: 11, cornerRadius: 4)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      switch trailingKind {
      case .none:
        EmptyView()
      case .chevron:
        SubStoreSkeletonBlock(width: 10, height: 14, cornerRadius: 4)
      case .toggle:
        SubStoreSkeletonBlock(width: 42, height: 24, cornerRadius: 9)
      }
    }
    .resourceListCard()
  }
}

extension SubStoreResourceListSkeleton where Header == EmptyView {
  init(
    showsSearchBar: Bool = true,
    showsChips: Bool = true,
    cardCount: Int = 6,
    trailingKind: TrailingKind = .none,
    accessibilityLabel: String = L10n.tr("正在加载列表")
  ) {
    self.init(
      showsSearchBar: showsSearchBar,
      showsChips: showsChips,
      cardCount: cardCount,
      trailingKind: trailingKind,
      accessibilityLabel: accessibilityLabel
    ) {
      EmptyView()
    }
  }
}

/// 带真实大标题与骨架副标题的 TabHello 组合头。
struct SubStoreSkeletonTabHeader: View {
  let title: String
  var horizontalPadding: CGFloat = SubStoreMetrics.Spacing.flatListHorizontal

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(verbatim: title)
        .font(SubStoreTypography.hello)
        .foregroundStyle(SubStorePalette.ink)
        .accessibilityAddTraits(.isHeader)

      SubStoreSkeletonBlock(width: 144, height: 13, cornerRadius: 5)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, horizontalPadding)
    .padding(.top, 8)
  }
}

// MARK: - 2. 设置首页 Grouped Desk 骨架屏

/// 设置首页（Grouped Desk 风格）加载骨架屏：3 组 18pt 圆角卡片结构。
struct SubStoreSettingsDeskSkeleton: View {
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        TabHello(L10n.tr("设置"), horizontalPadding: SubStoreMetrics.Spacing.formSectionIndent)
          .padding(.bottom, 12)

        skeletonFormGroup(titleWidth: 74, rowWidths: [118, 102], showsIcon: true, showsTrailingValue: true)
        skeletonFormGroup(titleWidth: 96, rowWidths: [134, 112, 126], showsIcon: true, showsTrailingValue: false)
        skeletonFormGroup(titleWidth: 68, rowWidths: [122, 98], showsIcon: true, showsTrailingValue: false)
      }
      .padding(.bottom, SubStoreMetrics.Spacing.tabBottomClearance)
    }
    .scrollDisabled(true)
    .deskGround()
    .subStoreScrollEdgeSoftBottom()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.tr("正在加载设置"))
  }
}

// MARK: - 3. 编辑器与表单页 Grouped Desk 骨架屏

/// 订阅 / 文件 / Artifact / 分享编辑器加载态 Grouped Desk 骨架屏。
struct SubStoreFormDeskSkeleton: View {
  var showsSegmented = true
  var showsIconCard = true
  var accessibilityLabelText: String = L10n.tr("正在加载表单")

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if showsSegmented {
          SubStoreSkeletonBlock(height: 36, cornerRadius: SubStoreMetrics.Radius.segmentedTrack)
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }

        if showsIconCard {
          skeletonIconPreviewGroup
        }

        skeletonFormGroup(titleWidth: 78, rowWidths: [148, 116, 168], showsIcon: false, showsTrailingValue: false)
        skeletonFormGroup(titleWidth: 88, rowWidths: [132, 160], showsIcon: false, showsTrailingValue: true)
      }
      .padding(.bottom, 32)
    }
    .scrollDisabled(true)
    .deskGround()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabelText)
  }

  private var skeletonIconPreviewGroup: some View {
    VStack(alignment: .leading, spacing: 0) {
      SubStoreSkeletonBlock(width: 72, height: 12, cornerRadius: 5)
        .padding(.leading, SubStoreMetrics.Spacing.formSectionIndent)
        .padding(.top, 18)
        .padding(.bottom, 8)

      VStack(spacing: 0) {
        HStack(spacing: 14) {
          SubStoreSkeletonBlock(width: 56, height: 56, cornerRadius: 15)
          VStack(alignment: .leading, spacing: 8) {
            SubStoreSkeletonBlock(width: 124, height: 15, cornerRadius: 5)
            SubStoreSkeletonBlock(width: 186, height: 12, cornerRadius: 4)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
          Rectangle()
            .fill(SubStorePalette.line)
            .frame(height: SubStoreMetrics.Size.hairline)
            .padding(.leading, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        }

        skeletonRowLine(width: 156, showsIcon: false, showsTrailingValue: false, isLast: false)
        skeletonRowLine(width: 112, showsIcon: false, showsTrailingValue: true, isLast: true)
      }
      .background(
        Color.clear.raised(
          .card,
          in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.formGroup, style: .continuous)
        )
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
    }
  }
}

// MARK: - 4. 代码块 / 日志 / 图标网格 / 弹窗列表骨架屏

/// 代码快照、后端日志或 GeoIP 卡片骨架屏。
struct SubStoreCodeLinesSkeleton: View {
  var lineCount = 10
  var cardStyle = false
  var accessibilityLabelText: String = L10n.tr("正在加载内容")

  private let fractions: [CGFloat] = [0.72, 0.88, 0.56, 0.94, 0.64, 0.82, 0.48, 0.90, 0.68, 0.78]

  var body: some View {
    let linesView = VStack(alignment: .leading, spacing: 11) {
      ForEach(0..<lineCount, id: \.self) { index in
        GeometryReader { proxy in
          let ratio = fractions[index % fractions.count]
          HStack(spacing: 10) {
            SubStoreSkeletonBlock(width: 24, height: 11, cornerRadius: 4)
            SubStoreSkeletonBlock(width: max(60, (proxy.size.width - 34) * ratio), height: 12, cornerRadius: 4)
            Spacer(minLength: 0)
          }
        }
        .frame(height: 14)
      }
    }

    if cardStyle {
      linesView
        .frame(maxWidth: .infinity, alignment: .leading)
        .subStoreCard(padding: 16, radius: SubStoreMetrics.Radius.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
    } else {
      ScrollView {
        linesView
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          .padding(.vertical, 14)
      }
      .scrollDisabled(true)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityLabelText)
    }
  }
}

/// 图标仓库 4 列图标网格骨架屏。
struct SubStoreIconGridSkeleton: View {
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

  var body: some View {
    ScrollView {
      LazyVGrid(columns: columns, spacing: 10) {
        ForEach(0..<16, id: \.self) { _ in
          VStack(spacing: 8) {
            SubStoreSkeletonBlock(width: 44, height: 44, cornerRadius: 12)
            SubStoreSkeletonBlock(width: 52, height: 10, cornerRadius: 4)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
          .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.option)
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.vertical, 12)
    }
    .scrollDisabled(true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.tr("正在加载图标"))
  }
}

/// FittedSheet 内的分组列表骨架屏（如来源选择器、节点 GeoIP 字段）。
struct SubStoreSheetRowsSkeleton: View {
  var rowCount = 4
  var accessibilityLabelText: String = L10n.tr("正在加载选项")

  private let widths: [CGFloat] = [132, 158, 118, 146, 124]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<rowCount, id: \.self) { index in
        let isFirst = index == 0
        let isLast = index == rowCount - 1
        VStack(alignment: .leading, spacing: 6) {
          SubStoreSkeletonBlock(width: widths[index % widths.count], height: 14, cornerRadius: 5)
          SubStoreSkeletonBlock(width: widths[index % widths.count] * 0.68, height: 11, cornerRadius: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        .padding(.vertical, 12)
        .background(FormCardSlice(first: isFirst, last: isLast))
        .overlay(alignment: .bottom) {
          if !isLast {
            Rectangle()
              .fill(SubStorePalette.line)
              .frame(height: SubStoreMetrics.Size.hairline)
              .padding(.leading, SubStoreMetrics.Spacing.formCardInnerHorizontal)
          }
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabelText)
  }
}

// MARK: - 内部表单卡片组骨架构建器

@MainActor
private func skeletonFormGroup(
  titleWidth: CGFloat,
  rowWidths: [CGFloat],
  showsIcon: Bool,
  showsTrailingValue: Bool
) -> some View {
  VStack(alignment: .leading, spacing: 0) {
    SubStoreSkeletonBlock(width: titleWidth, height: 12, cornerRadius: 5)
      .padding(.leading, SubStoreMetrics.Spacing.formSectionIndent)
      .padding(.top, 20)
      .padding(.bottom, 8)

    VStack(spacing: 0) {
      ForEach(Array(rowWidths.enumerated()), id: \.offset) { index, width in
        skeletonRowLine(
          width: width,
          showsIcon: showsIcon,
          showsTrailingValue: showsTrailingValue,
          isLast: index == rowWidths.count - 1
        )
      }
    }
    .background(
      Color.clear.raised(
        .card,
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.formGroup, style: .continuous)
      )
    )
    .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
  }
}

@MainActor
private func skeletonRowLine(
  width: CGFloat,
  showsIcon: Bool,
  showsTrailingValue: Bool,
  isLast: Bool
) -> some View {
  HStack(spacing: SubStoreMetrics.Spacing.rowIconGap) {
    if showsIcon {
      SubStoreSkeletonBlock(width: 24, height: 24, cornerRadius: 7)
    }
    SubStoreSkeletonBlock(width: width, height: 14, cornerRadius: 5)
    Spacer(minLength: 12)
    if showsTrailingValue {
      SubStoreSkeletonBlock(width: 52, height: 12, cornerRadius: 4)
    }
  }
  .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
  .frame(minHeight: SubStoreMetrics.Size.formRegularRowHeight)
  .overlay(alignment: .bottom) {
    if !isLast {
      Rectangle()
        .fill(SubStorePalette.line)
        .frame(height: SubStoreMetrics.Size.hairline)
        .padding(.leading, showsIcon ? 50 : SubStoreMetrics.Spacing.formCardInnerHorizontal)
    }
  }
}

// MARK: - 列表 Store 加载态阶段映射（仅在骨架屏 ↔ 内容/错误间触发淡入淡出，避免刷新态闪烁）

extension SubscriptionsStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension FilesStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension SharesStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension ArtifactsStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension SettingsStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension ArchivesStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    default: 2
    }
  }
}

extension LogsStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    case .empty: 2
    case .loaded: 3
    }
  }
}

extension IconLibraryStore.LoadState {
  var skeletonVisualStage: Int {
    switch self {
    case .idle, .loading: 0
    case .failed: 1
    case .empty: 2
    case .loaded: 3
    }
  }
}
