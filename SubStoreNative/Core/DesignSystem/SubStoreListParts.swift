import SwiftUI
import UIKit

// MARK: - Flat App 列表修饰符

extension View {
  /// Flat App 列表平铺底色（未开流光且使用纯色实底卡片时切为微灰 `SubStorePalette.desk` 以衬托纯白卡片，开启流光后渲染 4×4 曲面丝绸渐变）。
  func listGround() -> some View {
    background {
      SubStoreListBackdropView()
    }
  }

  /// 带 0.5pt 发丝描边与轻投影的白卡（默认圆角 18pt）。
  func hairlineCard(radius: CGFloat = SubStoreMetrics.Radius.card) -> some View {
    raised(.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
  }

  /// 无分割线平铺 `List`，由每行自行控制内边距，完整保留原生 `.swipeActions` 与 `.onMove`。
  func plainList(bottomMargin: CGFloat = SubStoreMetrics.Spacing.listBottomClearance) -> some View {
    listStyle(.plain)
      .listSectionSpacing(0)
      .scrollContentBackground(.hidden)
      .environment(\.defaultMinListRowHeight, 1)
      .contentMargins(.bottom, bottomMargin, for: .scrollContent)
      .listGround()
      .subStoreScrollEdgeSoftBottom()
  }

  /// 平铺列表行：隐藏系统分割线、清零系统内边距与背景。
  func plainRow() -> some View {
    listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
  }

  /// 一级资源列表卡片统一连续圆角几何（14pt），供卡片材质、长按预览与拖拽预览共享。
  private static var resourceListCardShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: 14, style: .continuous)
  }

  /// 一级资源列表卡片纯视觉表面（14pt 连续圆角 + 14/11 内边距 + 当前卡片材质），不含外层列表透明间距。
  /// 供外部需要在卡片本体上直接挂载 `Button` / `.contextMenu` / `.draggable` 的列表行使用，
  /// 随后配合 `.resourceListCardContextMenu(...)` 或 `.resourceListCardRowPadding()` 施加外层列表间距。
  func resourceListCardSurface<TintLayer: View>(
    @ViewBuilder background tintLayer: () -> TintLayer
  ) -> some View {
    let cardShape = Self.resourceListCardShape
    return self
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .background {
        tintLayer()
          .clipShape(cardShape)
      }
      .subStoreCardMaterial(
        in: cardShape,
        solidFill: SubStorePalette.card,
        allowsNativeGlass: true
      )
      .contentShape(cardShape)
  }

  /// 一级资源列表卡片纯视觉表面（无额外叠加进度层，不含外层列表透明间距）。
  func resourceListCardSurface() -> some View {
    resourceListCardSurface {
      Color.clear
    }
  }

  /// 一级资源列表卡片外层列表透明间距（16pt 水平外边距 + 4pt 垂直外边距，相邻卡片 8pt 间距）。
  /// 必须位于 `.contextMenu` 与 `.contentShape(.contextMenuPreview, ...)` 外侧，防止透明留白被卷入长按预览造成双层阴影。
  func resourceListCardRowPadding() -> some View {
    self
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.vertical, 4)
  }

  /// 为 `resourceListCardSurface` 挂接长按上下文菜单，并在外层施加 16pt / 4pt 列表透明间距。
  /// `.contentShape(.contextMenuPreview, cardShape)` 与 `.contextMenu` 直接附着在 14pt 圆角卡片本体，
  /// 确保系统抬起预览贴合卡片圆角、无双层阴影，且外层 `.swipeActions` / `.onMove` / `.plainRow()` 保持不变。
  func resourceListCardContextMenu<MenuItems: View>(
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    self
      .contentShape(.contextMenuPreview, Self.resourceListCardShape)
      .contextMenu(menuItems: menuItems)
      .resourceListCardRowPadding()
  }

  /// 为 `resourceListCardSurface` 挂接长按上下文菜单与系统拖拽载荷，并在外层施加 16pt / 4pt 列表透明间距。
  /// 长按菜单预览与拖拽预览均严格贴合 14pt 圆角卡片本体，不包含外层透明留白。
  func resourceListCardContextMenu<Payload: Transferable & Sendable, MenuItems: View>(
    draggable payload: Payload,
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    let cardShape = Self.resourceListCardShape
    return self
      .contentShape(.contextMenuPreview, cardShape)
      .contextMenu(menuItems: menuItems)
      .contentShape(.dragPreview, cardShape)
      .draggable(payload)
      .resourceListCardRowPadding()
  }

  /// 一级资源列表统一圆角卡片容器（订阅、文件、分享、同步产物、归档共享）：
  /// 14pt 连续圆角 + 16pt 水平外边距 + 8pt 卡片间距，外层统一承载当前卡片材质（纯色 / 轻度磨砂 / iOS 26 原生液态玻璃），
  /// 可选 `background` 叠加在玻璃内部（如订阅剩余流量彩色进度条），完整保留 `List` 滑动/拖拽手势。
  func resourceListCard<TintLayer: View>(
    @ViewBuilder background tintLayer: () -> TintLayer
  ) -> some View {
    resourceListCardSurface(background: tintLayer)
      .resourceListCardRowPadding()
      .contentShape(Rectangle())
  }

  /// 一级资源列表统一圆角卡片容器（自动响应当前卡片材质：纯色白卡 / 轻度磨砂 / iOS 26 原生液态玻璃）。
  func resourceListCard() -> some View {
    resourceListCard(background: {
      Color.clear
    })
  }

  /// 一级资源列表统一圆角卡片容器（带长按上下文菜单）：
  /// `.contentShape(.contextMenuPreview, cardShape)` 与 `.contextMenu` 直接挂在 14pt 圆角卡片本体，位于外层 16pt/4pt 间距之前。
  func resourceListCard<TintLayer: View, MenuItems: View>(
    @ViewBuilder background tintLayer: () -> TintLayer,
    @ViewBuilder contextMenu menuItems: () -> MenuItems
  ) -> some View {
    resourceListCardSurface(background: tintLayer)
      .resourceListCardContextMenu(menuItems: menuItems)
  }

  /// 一级资源列表统一圆角卡片容器（无额外背景层，带长按上下文菜单）。
  func resourceListCard<MenuItems: View>(
    @ViewBuilder contextMenu menuItems: () -> MenuItems
  ) -> some View {
    resourceListCard(background: { Color.clear }, contextMenu: menuItems)
  }
}

/// 一级资源列表底层画布：纯色实底卡片模式下搭配极淡微灰工作台底衬托纯净白卡，其余材质保持纯净平铺或流光曲面画布。
private struct SubStoreListBackdropView: View {
  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var fallbackColor: Color {
    let material: SubStoreCardMaterial =
      reduceTransparency ? .solid : (preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material)
    return material == .solid ? SubStorePalette.desk : SubStorePalette.app
  }

  var body: some View {
    SubStorePageBackdrop(fallbackColor: fallbackColor)
  }
}

// MARK: - 分组标题（非大写）

/// Flat 列表灰色分组标题（13.5pt `.medium`，严禁自动全大写），可选尾部计数、顶部间距与操作区。
struct SubStoreSectionTitle<Trail: View>: View {
  let text: Text
  let count: Int?
  let topPadding: CGFloat
  @ViewBuilder var trail: Trail

  init(
    text: Text,
    count: Int? = nil,
    topPadding: CGFloat = SubStoreMetrics.Spacing.sectionTopFirst,
    @ViewBuilder trail: () -> Trail
  ) {
    self.text = text
    self.count = count
    self.topPadding = topPadding
    self.trail = trail()
  }

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let count {
          Text(
            "\(text)  \(Text(count, format: .number).monospacedDigit().foregroundStyle(SubStorePalette.faint).fontWeight(.regular))"
          )
        } else {
          text
        }
      }
      .textCase(nil)
      .accessibilityAddTraits(.isHeader)
      // 1.38x 行高呼吸感微距补偿
      .padding(.vertical, SubStoreMetrics.Spacing.lineHeightSectionPad)

      Spacer(minLength: 0)
      trail
    }
    .font(SubStoreTypography.section)
    .foregroundStyle(SubStorePalette.ink3)
    .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.top, topPadding)
    .padding(.bottom, SubStoreMetrics.Spacing.sectionBottom)
    .listRowInsets(EdgeInsets())
  }
}

extension SubStoreSectionTitle where Trail == EmptyView {
  init(
    _ title: String,
    count: Int? = nil,
    topPadding: CGFloat = SubStoreMetrics.Spacing.sectionTopFirst
  ) {
    self.init(text: Text(verbatim: title), count: count, topPadding: topPadding) { EmptyView() }
  }

  init(
    verbatim title: String,
    count: Int? = nil,
    topPadding: CGFloat = SubStoreMetrics.Spacing.sectionTopFirst
  ) {
    self.init(text: Text(verbatim: title), count: count, topPadding: topPadding) { EmptyView() }
  }
}

// MARK: - 无分割线列表行

/// Flat App 无分割线两行列表行：左侧 30–36pt 图标槽 + 1.38x 行高补偿主副标题 + 右侧元信息/尾标。
struct SubStoreListRow<Lead: View, Trail: View, Extra: View>: View {
  let title: Text
  var note: Text?
  var detail: Text?
  var meta: Text?
  var badge: AnyView?
  var noteLines = 1
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail
  @ViewBuilder var extra: Extra

  init(
    title: Text,
    note: Text? = nil,
    detail: Text? = nil,
    meta: Text? = nil,
    badge: AnyView? = nil,
    noteLines: Int = 1,
    @ViewBuilder lead: () -> Lead,
    @ViewBuilder trail: () -> Trail,
    @ViewBuilder extra: () -> Extra
  ) {
    self.title = title
    self.note = note
    self.detail = detail
    self.meta = meta
    self.badge = badge
    self.noteLines = noteLines
    self.lead = lead()
    self.trail = trail()
    self.extra = extra()
  }

  var body: some View {
    HStack(alignment: .center, spacing: SubStoreMetrics.Spacing.rowIconGap) {
      HStack(alignment: .top, spacing: SubStoreMetrics.Spacing.rowIconGap) {
        lead.padding(.top, 2)

        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            title
              .font(SubStoreTypography.rowTitle)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)

            if let badge {
              badge.fixedSize()
            }

            Spacer(minLength: 0)

            if let meta {
              meta
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink3)
                .monospacedDigit()
                .fixedSize()
            }
          }
          // 1.38x 行高补偿，避免双行列表显得局促
          .padding(.vertical, SubStoreMetrics.Spacing.lineHeightTitlePad)

          if let secondLine {
            secondLine
              .font(SubStoreTypography.facts)
              .lineLimit(noteLines)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.top, 1)
              .padding(.vertical, SubStoreMetrics.Spacing.lineHeightFactsPad)
          }

          if Extra.self != EmptyView.self {
            extra.padding(.vertical, SubStoreMetrics.Spacing.lineHeightFactsPad)
          }
        }
      }

      trail
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.vertical, SubStoreMetrics.Spacing.flatRowVertical)
    .contentShape(Rectangle())
  }

  private var secondLine: Text? {
    switch (note, detail) {
    case (let note?, let detail?):
      Text("\(note.foregroundStyle(SubStorePalette.ink3))  \(detail)")
    case (let note?, nil):
      note.foregroundStyle(SubStorePalette.ink3)
    case (nil, let detail?):
      detail
    case (nil, nil):
      nil
    }
  }
}

extension SubStoreListRow where Trail == EmptyView, Extra == EmptyView {
  init(
    title: Text,
    note: Text? = nil,
    detail: Text? = nil,
    meta: Text? = nil,
    badge: AnyView? = nil,
    noteLines: Int = 1,
    @ViewBuilder lead: () -> Lead
  ) {
    self.init(
      title: title,
      note: note,
      detail: detail,
      meta: meta,
      badge: badge,
      noteLines: noteLines,
      lead: lead,
      trail: { EmptyView() },
      extra: { EmptyView() }
    )
  }
}

extension SubStoreListRow where Extra == EmptyView {
  init(
    title: Text,
    note: Text? = nil,
    detail: Text? = nil,
    meta: Text? = nil,
    badge: AnyView? = nil,
    noteLines: Int = 1,
    @ViewBuilder lead: () -> Lead,
    @ViewBuilder trail: () -> Trail
  ) {
    self.init(
      title: title,
      note: note,
      detail: detail,
      meta: meta,
      badge: badge,
      noteLines: noteLines,
      lead: lead,
      trail: trail,
      extra: { EmptyView() }
    )
  }
}

extension SubStoreListRow where Trail == EmptyView {
  init(
    title: Text,
    note: Text? = nil,
    detail: Text? = nil,
    meta: Text? = nil,
    badge: AnyView? = nil,
    noteLines: Int = 1,
    @ViewBuilder lead: () -> Lead,
    @ViewBuilder extra: () -> Extra
  ) {
    self.init(
      title: title,
      note: note,
      detail: detail,
      meta: meta,
      badge: badge,
      noteLines: noteLines,
      lead: lead,
      trail: { EmptyView() },
      extra: extra
    )
  }
}

// MARK: - 圆形发丝图标徽章与顶栏渐隐底板

/// 30pt 圆形发丝徽章，承载列表行前置图标。
struct SubStoreBubble<Content: View>: View {
  var size: CGFloat = SubStoreMetrics.Size.listBubble
  var fill: Color = SubStorePalette.card
  @ViewBuilder var content: Content

  var body: some View {
    content
      .frame(width: size, height: size)
      .raised(.card, in: Circle(), fill: fill)
  }
}

/// 顶部导航条在列表向下滚动后渐隐浮现的实体过渡底板。
struct SubStoreTopBarGround: View {
  let shown: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(spacing: 0) {
      SubStorePalette.app.ignoresSafeArea(edges: .top).frame(height: 0)
      LinearGradient(
        colors: [SubStorePalette.app, SubStorePalette.app.opacity(0)],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: 18)
    }
    .opacity(shown ? 1 : 0)
    .animation(reduceMotion ? nil : .easeOut(duration: SubStoreMetrics.Motion.barFadeDuration), value: shown)
    .allowsHitTesting(false)
  }
}

// MARK: - 批量操作实时进度托盘

/// 多选批量操作（归档 / 永久删除 / 恢复）的实时进度模型。
struct BatchOperationProgress: Equatable, Sendable {
  enum Style: Equatable, Sendable {
    case primary
    case danger
  }

  let actionTitle: String
  let completed: Int
  let total: Int
  let currentItemName: String?
  let style: Style

  var fraction: Double {
    guard total > 0 else { return 0 }
    return min(max(Double(completed) / Double(total), 0), 1)
  }
}

/// 底部玻璃进度托盘：在多选批量逐条请求后端期间替代操作按钮展示实时进度条与当前处理条目。
struct SubStoreBatchProgressTray: View {
  let progress: BatchOperationProgress

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var accentColor: Color {
    progress.style == .danger ? SubStorePalette.dangerStrong : SubStorePalette.control
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.small)
          .tint(accentColor)

        Text(verbatim: progress.actionTitle)
          .font(SubStoreTypography.button)
          .foregroundStyle(SubStorePalette.ink)
          .lineLimit(1)

        Spacer(minLength: 4)

        Text(verbatim: "\(progress.completed) / \(progress.total)")
          .font(SubStoreTypography.facts)
          .fontWeight(.semibold)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink2)
      }

      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(SubStorePalette.subtle)

          Capsule()
            .fill(accentColor)
            .frame(width: max(proxy.size.width * progress.fraction, progress.completed > 0 ? 8 : 0))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: progress.fraction)
        }
      }
      .frame(height: 6)

      if let name = progress.currentItemName, !name.isEmpty {
        Text(verbatim: L10n.tr("正在处理：%@", name))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .subStoreGlass(
      .tray,
      in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous)
    )
    .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.bottom, 8)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      L10n.tr(
        "%@，已完成 %lld 项，共 %lld 项",
        progress.actionTitle,
        Int64(progress.completed),
        Int64(progress.total)
      )
    )
    .accessibilityIdentifier("批量操作进度托盘")
  }
}

// MARK: - 液态雾化蒸发移除动效

/// 两阶段移除动效的公共时序常量（阶段 1 原地模糊蒸发，阶段 2 弹簧上移补位）。
enum SubStoreRemovalMotion {
  /// 阶段 1 雾化动画总时长（秒）。
  static let vaporizeDuration: Double = 0.32
  /// 阶段 1 结束后触发列表弹簧补位的等待毫秒数。
  static let collapseDelayMilliseconds: Int = 280
  /// 阶段 2 下方卡片弹簧上移补位曲线。
  static let collapseAnimation = Animation.spring(response: 0.34, dampingFraction: 0.86)
}

/// 液态雾化蒸发移除修饰符：
/// 归档、删除或恢复条目时，卡片原地触发高斯模糊爆发 + 微缩左漂 + 透明度蒸发，随后由外层数据源弹簧补位。
private struct SubStoreVaporizeRemovalModifier: ViewModifier {
  let isRemoving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .blur(radius: isRemoving && !reduceMotion ? 18 : 0)
      .scaleEffect(isRemoving && !reduceMotion ? 0.94 : 1.0, anchor: .center)
      .offset(x: isRemoving && !reduceMotion ? -14 : 0)
      .opacity(isRemoving ? 0 : 1)
      .allowsHitTesting(!isRemoving)
      .animation(
        reduceMotion
          ? .easeOut(duration: 0.16)
          : .easeOut(duration: SubStoreRemovalMotion.vaporizeDuration),
        value: isRemoving
      )
  }
}

extension View {
  /// 为列表卡片附加归档 / 删除 / 恢复时的液态雾化蒸发移除动效。
  func subStoreVaporizeRemoval(_ isRemoving: Bool) -> some View {
    modifier(SubStoreVaporizeRemovalModifier(isRemoving: isRemoving))
  }

  /// 为核心列表页挂载右侧边缘标尺式快捷定位器（需外层 `ScrollViewReader` 提供 `scrollProxy`）。
  /// - 条目少于 2 项时自动停用并恢复系统默认滚动条；
  /// - 列表编辑排序期间自动挂起，避免与右侧拖拽排序把手冲突。
  func subStoreListQuickScrubber(
    items: [ListQuickScrubberItem],
    scrollProxy: ScrollViewProxy
  ) -> some View {
    modifier(
      SubStoreListQuickScrubberModifier(
        items: items,
        scrollProxy: scrollProxy
      )
    )
  }
}

// MARK: - 右侧边缘标尺式快捷定位器（Quick Jump Ruler Scrubber）

/// 右侧标尺式快捷定位器的单条列表项描述。
nonisolated struct ListQuickScrubberItem: Identifiable, Equatable {
  let id: AnyHashable
  let title: String
  let meta: String?

  init<ID: Hashable>(id: ID, title: String, meta: String? = nil) {
    self.id = AnyHashable(id)
    self.title = title
    self.meta = meta
  }
}

/// 列表滚动几何归一化快照（用于 `onScrollGeometryChange` 轻量去抖）。
nonisolated struct ListQuickScrubberScrollProgress: Equatable, Sendable {
  let progress: CGFloat
  let isScrollable: Bool
}

/// 标尺刻度单行视觉指标（纯计算输出，便于视图渲染与单测校验）。
nonisolated struct ListQuickScrubberTickStyle: Equatable, Sendable {
  let width: CGFloat
  let height: CGFloat
  let isActive: Bool
}

/// 右侧边缘标尺式快捷定位器的纯计算模型：负责刻度数量、轨道高度、进度映射、文案格式、气泡 Y 轴安全边界与纵向手势意图判定。
nonisolated enum ListQuickScrubberMath {
  /// 至少 2 条目时才激活快捷定位标尺。
  static let minimumItemCount = 2
  /// 右侧刻度上限（超过后均匀分布 52 根并连续映射到全部条目）。
  static let maxTickCount = 52
  /// 单根刻度推荐步进高度（pt）。
  static let tickSpacingUnit: CGFloat = 9.5
  /// 轨道最小有效高度（pt）。
  static let minimumTrackHeight: CGFloat = 68
  /// 右侧隐形盲划热区宽度（pt）。
  static let edgeHotzoneWidth: CGFloat = 24
  /// 标尺可见时的点击定位热区宽度（pt）。
  static let visibleTapHotzoneWidth: CGFloat = 28
  /// 纵向拖划接管的最小 `|vy| / |vx|` 坡度阈值（横向左滑自动放行给 `.swipeActions`）。
  static let verticalIntentSlopeRatio: CGFloat = 1.15

  /// 是否满足激活条件（`< 2` 自动禁用）。
  static func isActive(itemCount: Int) -> Bool {
    itemCount >= minimumItemCount
  }

  /// 计算应渲染的刻度数量（`< 2` 返回 `0`，否则 `min(itemCount, 52)`）。
  static func tickCount(for itemCount: Int) -> Int {
    guard isActive(itemCount: itemCount) else { return 0 }
    return min(itemCount, maxTickCount)
  }

  /// 计算自适应轨道有效高度：`min(availableHeight, max(68, CGFloat(tickCount) * 9.5))`。
  static func trackHeight(tickCount: Int, availableHeight: CGFloat) -> CGFloat {
    guard tickCount > 0, availableHeight.isFinite, availableHeight > 0 else { return 0 }
    return min(availableHeight, max(minimumTrackHeight, CGFloat(tickCount) * tickSpacingUnit))
  }

  /// 将进度值安全钳制到 `0...1`（自动兜底 NaN / 无穷大）。
  static func clampedProgress(_ progress: CGFloat) -> CGFloat {
    guard progress.isFinite else { return 0 }
    return min(max(progress, 0), 1)
  }

  /// 将归一化进度 `0...1` 映射为条目索引 `0..<itemCount`（自动处理越界 clamp）。
  static func itemIndex(forProgress progress: CGFloat, itemCount: Int) -> Int {
    guard itemCount > 1 else { return 0 }
    let clamped = clampedProgress(progress)
    let raw = Int((clamped * CGFloat(itemCount - 1)).rounded())
    return min(max(raw, 0), itemCount - 1)
  }

  /// 将条目索引反算为归一化进度 `0...1`。
  static func progress(forItemIndex index: Int, itemCount: Int) -> CGFloat {
    guard itemCount > 1 else { return 0 }
    let clamped = min(max(index, 0), itemCount - 1)
    return CGFloat(clamped) / CGFloat(itemCount - 1)
  }

  /// 将容器局部 Y 坐标映射为轨道归一化进度 `0...1`。
  static func progress(
    forLocalY y: CGFloat,
    trackOriginY: CGFloat,
    trackHeight: CGFloat
  ) -> CGFloat {
    guard y.isFinite, trackOriginY.isFinite, trackHeight.isFinite, trackHeight > 0 else {
      return 0
    }
    return clampedProgress((y - trackOriginY) / trackHeight)
  }

  /// 将归一化进度映射为当前高亮刻度索引 `0..<tickCount`。
  static func activeTickIndex(forProgress progress: CGFloat, tickCount: Int) -> Int {
    itemIndex(forProgress: progress, itemCount: tickCount)
  }

  /// 计算指定刻度在容器坐标系中的垂直中心 Y。
  static func tickCenterY(
    forTickIndex index: Int,
    tickCount: Int,
    trackOriginY: CGFloat,
    trackHeight: CGFloat
  ) -> CGFloat {
    let ratio = progress(forItemIndex: index, itemCount: tickCount)
    return trackOriginY + ratio * trackHeight
  }

  /// 计算指针滑块在容器坐标系中的垂直中心 Y。
  static func pointerCenterY(
    forProgress progress: CGFloat,
    trackOriginY: CGFloat,
    trackHeight: CGFloat
  ) -> CGFloat {
    trackOriginY + clampedProgress(progress) * trackHeight
  }

  /// 从 `ScrollGeometry` 计算归一化列表滚动进度（精度量化到千分之一以抑制亚像素抖动）。
  static func scrollProgress(
    contentOffsetY: CGFloat,
    contentHeight: CGFloat,
    containerHeight: CGFloat,
    topInset: CGFloat,
    bottomInset: CGFloat
  ) -> ListQuickScrubberScrollProgress {
    let maxScrollable = contentHeight + topInset + bottomInset - containerHeight
    guard maxScrollable.isFinite, maxScrollable > 1 else {
      return ListQuickScrubberScrollProgress(progress: 0, isScrollable: false)
    }
    let offsetFromTop = contentOffsetY + topInset
    let clamped = clampedProgress(offsetFromTop / maxScrollable)
    let quantized = (clamped * 1000).rounded() / 1000
    return ListQuickScrubberScrollProgress(progress: quantized, isScrollable: true)
  }

  /// 悬浮预览气泡顶行左侧定位文案：`第 X 个，共 N 个`。
  static func positionText(index: Int, total: Int) -> String {
    guard total > 0 else { return L10n.tr("第 0 个，共 0 个") }
    let clamped = min(max(index, 0), total - 1)
    return L10n.tr("第 %lld 个，共 %lld 个", Int64(clamped + 1), Int64(total))
  }

  /// 将悬浮预览气泡中心 Y 安全钳制在 `[topInset + h/2, containerHeight - bottomInset - h/2]` 内，防止顶/底裁切。
  static func clampedBubbleCenterY(
    targetY: CGFloat,
    bubbleHeight: CGFloat,
    containerHeight: CGFloat,
    topInset: CGFloat,
    bottomInset: CGFloat
  ) -> CGFloat {
    let safeBubbleHeight = bubbleHeight.isFinite ? max(0, bubbleHeight) : 0
    let safeContainerHeight = containerHeight.isFinite ? max(0, containerHeight) : 0
    let safeTop = topInset.isFinite ? max(0, topInset) : 0
    let safeBottom = bottomInset.isFinite ? max(0, bottomInset) : 0
    let usableBottom = max(safeTop, safeContainerHeight - safeBottom)
    let minY = safeTop + safeBubbleHeight / 2
    let maxY = usableBottom - safeBubbleHeight / 2
    if minY >= maxY {
      return (safeTop + usableBottom) / 2
    }
    let finiteTarget = targetY.isFinite ? targetY : minY
    return min(max(finiteTarget, minY), maxY)
  }

  /// 校验拖动手势是否属于明显纵向意图（`|vy| >= |vx| * 1.15`），横向左滑直接放行给列表 `.swipeActions`。
  static func shouldBeginVerticalScrub(velocity: CGPoint, translation: CGPoint) -> Bool {
    let vx = abs(velocity.x)
    let vy = abs(velocity.y)
    if vx < 1 && vy < 1 {
      let tx = abs(translation.x)
      let ty = abs(translation.y)
      return ty > 0 && ty >= tx * verticalIntentSlopeRatio
    }
    return vy >= vx * verticalIntentSlopeRatio
  }

  /// 计算滚动静默态与拖划激活态下的单根刻度尺寸（激活态 `±2` 根柔和波浪渐长）。
  static func tickStyle(distanceFromActive distance: Int, isScrubbingActive: Bool) -> ListQuickScrubberTickStyle {
    let absDistance = abs(distance)
    if isScrubbingActive {
      switch absDistance {
      case 0:
        return ListQuickScrubberTickStyle(width: 20, height: 2.5, isActive: true)
      case 1:
        return ListQuickScrubberTickStyle(width: 15, height: 2.1, isActive: false)
      case 2:
        return ListQuickScrubberTickStyle(width: 13, height: 1.9, isActive: false)
      default:
        return ListQuickScrubberTickStyle(width: 11, height: 1.8, isActive: false)
      }
    } else {
      if absDistance == 0 {
        return ListQuickScrubberTickStyle(width: 11, height: 1.8, isActive: true)
      }
      return ListQuickScrubberTickStyle(width: 7, height: 1.8, isActive: false)
    }
  }
}

// MARK: - 列表快捷定位器修饰符与视觉覆盖层

private struct SubStoreListQuickScrubberModifier: ViewModifier {
  let items: [ListQuickScrubberItem]
  let scrollProxy: ScrollViewProxy

  @Environment(\.editMode) private var editMode
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var isRulerVisible = false
  @State private var isScrubbing = false
  @State private var isTapPreviewVisible = false
  @State private var isTapJumping = false
  @State private var displayProgress: CGFloat = 0
  @State private var activeIndex = 0
  @State private var lastScrubbedIndex: Int?
  @State private var hideRulerTask: Task<Void, Never>?
  @State private var hideTapPreviewTask: Task<Void, Never>?
  @State private var selectionFeedback: UISelectionFeedbackGenerator?

  private var isReordering: Bool {
    editMode?.wrappedValue.isEditing == true
  }

  private var isEnabled: Bool {
    ListQuickScrubberMath.isActive(itemCount: items.count) && !isReordering
  }

  func body(content: Content) -> some View {
    content
      .scrollIndicators(isEnabled ? .hidden : .automatic)
      .onScrollPhaseChange { _, newPhase in
        handleScrollPhaseChange(newPhase)
      }
      .onScrollGeometryChange(for: ListQuickScrubberScrollProgress.self) { geometry in
        ListQuickScrubberMath.scrollProgress(
          contentOffsetY: geometry.contentOffset.y,
          contentHeight: geometry.contentSize.height,
          containerHeight: geometry.containerSize.height,
          topInset: geometry.contentInsets.top,
          bottomInset: geometry.contentInsets.bottom
        )
      } action: { _, newValue in
        handleScrollGeometryChange(newValue)
      }
      .overlay {
        if isEnabled {
          SubStoreListQuickScrubberOverlay(
            items: items,
            isRulerVisible: isRulerVisible,
            isScrubbing: isScrubbing,
            isTapPreviewVisible: isTapPreviewVisible,
            displayProgress: displayProgress,
            activeIndex: min(activeIndex, max(0, items.count - 1)),
            onScrubBegan: handleScrubBegan,
            onScrubChanged: handleScrubChanged,
            onScrubEnded: handleScrubEnded,
            onTapJump: handleTapJump
          )
        }
      }
      .onChange(of: isEnabled) { _, enabled in
        if !enabled {
          resetAllState(animated: false)
        }
      }
      .onChange(of: items.count) { _, newCount in
        if newCount < ListQuickScrubberMath.minimumItemCount {
          resetAllState(animated: false)
        } else {
          let clamped = min(activeIndex, newCount - 1)
          if clamped != activeIndex {
            activeIndex = clamped
          }
        }
      }
      .onDisappear {
        cancelTimers()
      }
  }

  private func handleScrollPhaseChange(_ newPhase: ScrollPhase) {
    guard isEnabled else { return }
    switch newPhase {
    case .interacting, .decelerating:
      hideRulerTask?.cancel()
      hideRulerTask = nil
      if !isScrubbing {
        isTapJumping = false
        if !isRulerVisible {
          setRulerVisible(true)
        }
      }
    case .idle:
      if !isScrubbing && !isTapPreviewVisible && isRulerVisible {
        scheduleRulerHide()
      }
    case .tracking, .animating:
      break
    }
  }

  private func handleScrollGeometryChange(_ geometry: ListQuickScrubberScrollProgress) {
    guard isEnabled, !isScrubbing, !isTapJumping else { return }
    displayProgress = geometry.progress
    activeIndex = ListQuickScrubberMath.itemIndex(
      forProgress: geometry.progress,
      itemCount: items.count
    )
  }

  private func feedbackGenerator() -> UISelectionFeedbackGenerator {
    if let existing = selectionFeedback {
      return existing
    }
    let created = UISelectionFeedbackGenerator()
    selectionFeedback = created
    return created
  }

  private func handleScrubBegan(_ progress: CGFloat) {
    guard isEnabled, !items.isEmpty else { return }
    cancelTimers()
    isTapPreviewVisible = false
    isTapJumping = false
    let generator = feedbackGenerator()
    generator.prepare()
    let targetIndex = ListQuickScrubberMath.itemIndex(
      forProgress: progress,
      itemCount: items.count
    )
    displayProgress = ListQuickScrubberMath.clampedProgress(progress)
    activeIndex = targetIndex
    lastScrubbedIndex = targetIndex
    if reduceMotion {
      isRulerVisible = true
      isScrubbing = true
    } else {
      withAnimation(.easeOut(duration: 0.16)) {
        isRulerVisible = true
        isScrubbing = true
      }
    }
    generator.selectionChanged()
    generator.prepare()
    scrollProxy.scrollTo(items[targetIndex].id, anchor: .center)
  }

  private func handleScrubChanged(_ progress: CGFloat) {
    guard isEnabled, !items.isEmpty else { return }
    let clamped = ListQuickScrubberMath.clampedProgress(progress)
    let targetIndex = ListQuickScrubberMath.itemIndex(
      forProgress: clamped,
      itemCount: items.count
    )
    displayProgress = clamped
    activeIndex = targetIndex
    if targetIndex != lastScrubbedIndex {
      lastScrubbedIndex = targetIndex
      let generator = feedbackGenerator()
      generator.selectionChanged()
      generator.prepare()
      scrollProxy.scrollTo(items[targetIndex].id, anchor: .center)
    }
  }

  private func handleScrubEnded() {
    lastScrubbedIndex = nil
    if reduceMotion {
      isScrubbing = false
    } else {
      withAnimation(.easeOut(duration: 0.2)) {
        isScrubbing = false
      }
    }
    if isRulerVisible {
      scheduleRulerHide()
    }
  }

  private func handleTapJump(_ progress: CGFloat) {
    guard isEnabled, !items.isEmpty else { return }
    cancelTimers()
    let targetIndex = ListQuickScrubberMath.itemIndex(
      forProgress: progress,
      itemCount: items.count
    )
    let snappedProgress = ListQuickScrubberMath.progress(
      forItemIndex: targetIndex,
      itemCount: items.count
    )
    isTapJumping = true
    activeIndex = targetIndex
    if reduceMotion {
      displayProgress = snappedProgress
      isRulerVisible = true
      isTapPreviewVisible = true
    } else {
      withAnimation(.snappy(duration: 0.2)) {
        displayProgress = snappedProgress
        isRulerVisible = true
        isTapPreviewVisible = true
      }
    }
    let generator = feedbackGenerator()
    generator.prepare()
    generator.selectionChanged()

    if reduceMotion {
      scrollProxy.scrollTo(items[targetIndex].id, anchor: .center)
    } else {
      withAnimation(.snappy(duration: 0.24)) {
        scrollProxy.scrollTo(items[targetIndex].id, anchor: .center)
      }
    }

    hideTapPreviewTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(750))
      guard !Task.isCancelled else { return }
      if reduceMotion {
        isTapPreviewVisible = false
      } else {
        withAnimation(.easeOut(duration: 0.22)) {
          isTapPreviewVisible = false
        }
      }
      isTapJumping = false
      if !isScrubbing && isRulerVisible {
        scheduleRulerHide()
      }
    }
  }

  private func setRulerVisible(_ visible: Bool) {
    if reduceMotion {
      isRulerVisible = visible
    } else {
      withAnimation(.easeOut(duration: visible ? 0.18 : 0.28)) {
        isRulerVisible = visible
      }
    }
  }

  private func scheduleRulerHide() {
    hideRulerTask?.cancel()
    hideRulerTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1300))
      guard !Task.isCancelled, !isScrubbing, !isTapPreviewVisible else { return }
      setRulerVisible(false)
    }
  }

  private func cancelTimers() {
    hideRulerTask?.cancel()
    hideRulerTask = nil
    hideTapPreviewTask?.cancel()
    hideTapPreviewTask = nil
  }

  private func resetAllState(animated: Bool) {
    cancelTimers()
    lastScrubbedIndex = nil
    isTapJumping = false
    if animated && !reduceMotion {
      withAnimation(.easeOut(duration: 0.2)) {
        isRulerVisible = false
        isScrubbing = false
        isTapPreviewVisible = false
      }
    } else {
      isRulerVisible = false
      isScrubbing = false
      isTapPreviewVisible = false
    }
  }
}

private struct SubStoreListQuickScrubberOverlay: View {
  let items: [ListQuickScrubberItem]
  let isRulerVisible: Bool
  let isScrubbing: Bool
  let isTapPreviewVisible: Bool
  let displayProgress: CGFloat
  let activeIndex: Int
  let onScrubBegan: (CGFloat) -> Void
  let onScrubChanged: (CGFloat) -> Void
  let onScrubEnded: () -> Void
  let onTapJump: (CGFloat) -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @State private var measuredBubbleHeight: CGFloat = 74

  private let safeVerticalInset: CGFloat = 18
  private let capsuleTrailingInset: CGFloat = 4

  private var isActivePresentation: Bool {
    isScrubbing || isTapPreviewVisible
  }

  var body: some View {
    GeometryReader { proxy in
      let containerSize = proxy.size
      let availableHeight = max(0, containerSize.height - safeVerticalInset * 2)
      let tickCount = ListQuickScrubberMath.tickCount(for: items.count)
      let trackHeight = ListQuickScrubberMath.trackHeight(
        tickCount: tickCount,
        availableHeight: availableHeight
      )
      let trackOriginY = safeVerticalInset + max(0, (availableHeight - trackHeight) / 2)
      let activeTick = ListQuickScrubberMath.activeTickIndex(
        forProgress: displayProgress,
        tickCount: tickCount
      )
      let pointerY = ListQuickScrubberMath.pointerCenterY(
        forProgress: displayProgress,
        trackOriginY: trackOriginY,
        trackHeight: trackHeight
      )
      let bubbleCenterY = ListQuickScrubberMath.clampedBubbleCenterY(
        targetY: pointerY,
        bubbleHeight: measuredBubbleHeight,
        containerHeight: containerSize.height,
        topInset: safeVerticalInset,
        bottomInset: safeVerticalInset
      )

      ZStack(alignment: .topTrailing) {
        // 零拦截桥接层：自身不吞任何触摸，直接在底层 List UIScrollView 上精准接管右侧纵向盲划与可见态点击。
        SubStoreListQuickScrubberGestureBridge(
          isEnabled: tickCount >= ListQuickScrubberMath.minimumItemCount && trackHeight > 0,
          isRulerVisible: isRulerVisible,
          safeTopInset: safeVerticalInset,
          safeBottomInset: safeVerticalInset,
          trackOriginY: trackOriginY,
          trackHeight: trackHeight,
          onScrubBegan: onScrubBegan,
          onScrubChanged: onScrubChanged,
          onScrubEnded: onScrubEnded,
          onTapJump: onTapJump
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        if tickCount > 0, trackHeight > 0 {
          rulerLayer(
            tickCount: tickCount,
            trackOriginY: trackOriginY,
            trackHeight: trackHeight,
            activeTick: activeTick,
            pointerY: pointerY
          )
          .opacity(isRulerVisible ? 1 : 0)
          .animation(
            reduceMotion ? nil : .easeOut(duration: isRulerVisible ? 0.18 : 0.28),
            value: isRulerVisible
          )
          .allowsHitTesting(false)
          .accessibilityIdentifier("快速定位标尺")
        }

        Group {
          if isActivePresentation, items.indices.contains(activeIndex) {
            previewBubble(
              for: items[activeIndex],
              index: activeIndex,
              containerWidth: containerSize.width
            )
            .onGeometryChange(for: CGFloat.self) { geometry in
              geometry.size.height
            } action: { _, newHeight in
              if newHeight > 1 {
                measuredBubbleHeight = newHeight
              }
            }
            .transition(
              reduceMotion
                ? .opacity
                : .opacity.combined(with: .scale(scale: 0.94, anchor: .trailing))
            )
            .accessibilityIdentifier("快速定位预览气泡")
          }
        }
        .padding(.trailing, 38)
        .offset(y: bubbleCenterY - measuredBubbleHeight / 2)
        .allowsHitTesting(false)
      }
      .frame(width: containerSize.width, height: containerSize.height, alignment: .topTrailing)
      .animation(
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86),
        value: isActivePresentation
      )
    }
  }

  @ViewBuilder
  private func rulerLayer(
    tickCount: Int,
    trackOriginY: CGFloat,
    trackHeight: CGFloat,
    activeTick: Int,
    pointerY: CGFloat
  ) -> some View {
    let dark = colorScheme == .dark
    let activeAccent = SubStorePalette.control
    let passiveAccent = SubStorePalette.ink.opacity(dark ? 0.78 : 0.72)

    ZStack(alignment: .topTrailing) {
      // 刻度短横杠列
      ForEach(0..<tickCount, id: \.self) { index in
        let distance = abs(index - activeTick)
        let style = ListQuickScrubberMath.tickStyle(
          distanceFromActive: distance,
          isScrubbingActive: isActivePresentation
        )
        let centerY = ListQuickScrubberMath.tickCenterY(
          forTickIndex: index,
          tickCount: tickCount,
          trackOriginY: trackOriginY,
          trackHeight: trackHeight
        )
        let hidesUnderActivePointer = isActivePresentation && distance == 0
        let tickColor = tickForegroundColor(
          distance: distance,
          isScrubbingActive: isActivePresentation,
          dark: dark,
          passiveAccent: passiveAccent
        )
        let trailingOffset: CGFloat = isActivePresentation ? 11.5 : 9.5

        Capsule()
          .fill(tickColor)
          .frame(width: style.width, height: style.height)
          .opacity(hidesUnderActivePointer ? 0 : 1)
          .padding(.trailing, trailingOffset)
          .offset(y: centerY - style.height / 2)
      }
      .animation(
        reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.86),
        value: activeTick
      )

      // 拖划/点击激活态的融合 `──┃`（`─●`）指针组合
      if isActivePresentation {
        ZStack(alignment: .trailing) {
          Capsule()
            .fill(activeAccent)
            .frame(width: 20, height: 2.5)
            .padding(.trailing, capsuleTrailingInset + 4)

          Capsule()
            .fill(activeAccent)
            .frame(width: 6, height: 16)
            .shadow(
              color: SubStorePalette.raiseContactShadow.opacity(dark ? 0.65 : 0.45),
              radius: 2,
              y: 1
            )
            .padding(.trailing, capsuleTrailingInset)
        }
        .offset(y: pointerY - 8)
      } else {
        // 列表滚动浮现态的极细深色小竖胶囊滑块（3.5pt × 12pt）
        Capsule()
          .fill(passiveAccent)
          .frame(width: 3.5, height: 12)
          .padding(.trailing, capsuleTrailingInset)
          .offset(y: pointerY - 6)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
  }

  private func tickForegroundColor(
    distance: Int,
    isScrubbingActive: Bool,
    dark: Bool,
    passiveAccent: Color
  ) -> Color {
    if isScrubbingActive {
      switch distance {
      case 1:
        return Color.primary.opacity(dark ? 0.56 : 0.44)
      case 2:
        return Color.primary.opacity(dark ? 0.44 : 0.34)
      default:
        return Color.primary.opacity(dark ? 0.34 : 0.26)
      }
    } else {
      if distance == 0 {
        return passiveAccent
      }
      return Color.primary.opacity(dark ? 0.28 : 0.22)
    }
  }

  @ViewBuilder
  private func previewBubble(
    for item: ListQuickScrubberItem,
    index: Int,
    containerWidth: CGFloat
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let bubbleWidth = min(236, max(180, containerWidth - 54))
    let dark = colorScheme == .dark

    let bubbleContent = VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(verbatim: ListQuickScrubberMath.positionText(index: index, total: items.count))
          .font(SubStoreTypography.scaled(12, .medium, relativeTo: .caption))
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)

        Spacer(minLength: 4)

        if let meta = item.meta, !meta.isEmpty {
          Text(verbatim: meta)
            .font(SubStoreTypography.scaled(12, .regular, relativeTo: .caption))
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }

      Text(verbatim: item.title)
        .font(SubStoreTypography.scaled(15, .semibold, relativeTo: .subheadline))
        .foregroundStyle(SubStorePalette.ink)
        .lineLimit(2)
        .truncationMode(.tail)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .frame(width: bubbleWidth, alignment: .leading)
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)

    if reduceTransparency {
      bubbleContent
        .background(SubStorePalette.card, in: shape)
        .overlay(
          shape.strokeBorder(
            SubStorePalette.raisePopoverRing,
            lineWidth: SubStoreMetrics.Size.hairline
          )
        )
        .shadow(
          color: SubStorePalette.raisePopoverDeepShadow.opacity(dark ? 0.55 : 0.24),
          radius: 12,
          y: 5
        )
    } else if #available(iOS 26.0, *) {
      bubbleContent
        .background(
          SubStorePalette.card.opacity(dark ? 0.56 : 0.74),
          in: shape
        )
        .glassEffect(.regular, in: shape)
        .shadow(
          color: SubStorePalette.raisePopoverDeepShadow.opacity(dark ? 0.36 : 0.14),
          radius: 12,
          y: 4
        )
    } else {
      bubbleContent
        .background(.ultraThinMaterial, in: shape)
        .background(
          SubStorePalette.card.opacity(dark ? 0.36 : 0.48),
          in: shape
        )
        .overlay(
          shape.strokeBorder(
            SubStorePalette.raisePopoverRing,
            lineWidth: SubStoreMetrics.Size.hairline
          )
        )
        .shadow(
          color: SubStorePalette.raisePopoverDeepShadow.opacity(dark ? 0.50 : 0.24),
          radius: 14,
          y: 6
        )
    }
  }
}

// MARK: - UIKit 边缘手势意图桥接器（纵向盲划接管 / 横向左滑放行 swipeActions / 隐藏态不吞点击）

private struct SubStoreListQuickScrubberGestureBridge: UIViewRepresentable {
  let isEnabled: Bool
  let isRulerVisible: Bool
  let safeTopInset: CGFloat
  let safeBottomInset: CGFloat
  let trackOriginY: CGFloat
  let trackHeight: CGFloat
  let onScrubBegan: (CGFloat) -> Void
  let onScrubChanged: (CGFloat) -> Void
  let onScrubEnded: () -> Void
  let onTapJump: (CGFloat) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(
      onScrubBegan: onScrubBegan,
      onScrubChanged: onScrubChanged,
      onScrubEnded: onScrubEnded,
      onTapJump: onTapJump
    )
  }

  func makeUIView(context: Context) -> AnchorView {
    let view = AnchorView()
    view.backgroundColor = .clear
    view.isOpaque = false
    view.isUserInteractionEnabled = false
    view.onAttachmentChange = { [weak coordinator = context.coordinator, weak view] in
      guard let coordinator, let view else { return }
      coordinator.attachIfNeeded(anchorView: view)
    }
    context.coordinator.update(
      anchorView: view,
      isEnabled: isEnabled,
      isRulerVisible: isRulerVisible,
      safeTopInset: safeTopInset,
      safeBottomInset: safeBottomInset,
      trackOriginY: trackOriginY,
      trackHeight: trackHeight,
      onScrubBegan: onScrubBegan,
      onScrubChanged: onScrubChanged,
      onScrubEnded: onScrubEnded,
      onTapJump: onTapJump
    )
    return view
  }

  func updateUIView(_ uiView: AnchorView, context: Context) {
    context.coordinator.update(
      anchorView: uiView,
      isEnabled: isEnabled,
      isRulerVisible: isRulerVisible,
      safeTopInset: safeTopInset,
      safeBottomInset: safeBottomInset,
      trackOriginY: trackOriginY,
      trackHeight: trackHeight,
      onScrubBegan: onScrubBegan,
      onScrubChanged: onScrubChanged,
      onScrubEnded: onScrubEnded,
      onTapJump: onTapJump
    )
  }

  static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
    uiView.onAttachmentChange = nil
    coordinator.detach()
  }

  final class AnchorView: UIView {
    var onAttachmentChange: (() -> Void)?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      onAttachmentChange?()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      onAttachmentChange?()
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    private weak var anchorView: UIView?
    private weak var attachedScrollView: UIScrollView?
    private var panRecognizer: UIPanGestureRecognizer?
    private var tapRecognizer: UITapGestureRecognizer?

    private var isEnabled = false
    private var isRulerVisible = false
    private var safeTopInset: CGFloat = 18
    private var safeBottomInset: CGFloat = 18
    private var trackOriginY: CGFloat = 0
    private var trackHeight: CGFloat = 0

    private var onScrubBegan: (CGFloat) -> Void
    private var onScrubChanged: (CGFloat) -> Void
    private var onScrubEnded: () -> Void
    private var onTapJump: (CGFloat) -> Void

    init(
      onScrubBegan: @escaping (CGFloat) -> Void,
      onScrubChanged: @escaping (CGFloat) -> Void,
      onScrubEnded: @escaping () -> Void,
      onTapJump: @escaping (CGFloat) -> Void
    ) {
      self.onScrubBegan = onScrubBegan
      self.onScrubChanged = onScrubChanged
      self.onScrubEnded = onScrubEnded
      self.onTapJump = onTapJump
      super.init()
    }

    func update(
      anchorView: UIView,
      isEnabled: Bool,
      isRulerVisible: Bool,
      safeTopInset: CGFloat,
      safeBottomInset: CGFloat,
      trackOriginY: CGFloat,
      trackHeight: CGFloat,
      onScrubBegan: @escaping (CGFloat) -> Void,
      onScrubChanged: @escaping (CGFloat) -> Void,
      onScrubEnded: @escaping () -> Void,
      onTapJump: @escaping (CGFloat) -> Void
    ) {
      self.anchorView = anchorView
      self.isEnabled = isEnabled
      self.isRulerVisible = isRulerVisible
      self.safeTopInset = safeTopInset
      self.safeBottomInset = safeBottomInset
      self.trackOriginY = trackOriginY
      self.trackHeight = trackHeight
      self.onScrubBegan = onScrubBegan
      self.onScrubChanged = onScrubChanged
      self.onScrubEnded = onScrubEnded
      self.onTapJump = onTapJump

      attachIfNeeded(anchorView: anchorView)
      panRecognizer?.isEnabled = isEnabled
      tapRecognizer?.isEnabled = isEnabled
    }

    func attachIfNeeded(anchorView: UIView) {
      self.anchorView = anchorView
      guard anchorView.window != nil else { return }
      if let existing = attachedScrollView, existing.window === anchorView.window {
        return
      }
      guard let targetScrollView = Self.findHostingListScrollView(for: anchorView) else {
        return
      }
      detach()
      attachedScrollView = targetScrollView

      let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
      pan.maximumNumberOfTouches = 1
      pan.cancelsTouchesInView = true
      pan.delaysTouchesBegan = false
      pan.delaysTouchesEnded = false
      pan.delegate = self
      pan.isEnabled = isEnabled

      let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
      tap.cancelsTouchesInView = true
      tap.delaysTouchesBegan = false
      tap.delaysTouchesEnded = false
      tap.delegate = self
      tap.isEnabled = isEnabled

      targetScrollView.addGestureRecognizer(pan)
      targetScrollView.addGestureRecognizer(tap)
      panRecognizer = pan
      tapRecognizer = tap
    }

    func detach() {
      if let pan = panRecognizer {
        pan.view?.removeGestureRecognizer(pan)
        pan.delegate = nil
      }
      if let tap = tapRecognizer {
        tap.view?.removeGestureRecognizer(tap)
        tap.delegate = nil
      }
      panRecognizer = nil
      tapRecognizer = nil
      attachedScrollView = nil
    }

    @objc
    private func handlePan(_ recognizer: UIPanGestureRecognizer) {
      guard isEnabled, let anchorView, trackHeight > 0 else { return }
      let y = recognizer.location(in: anchorView).y
      let progress = ListQuickScrubberMath.progress(
        forLocalY: y,
        trackOriginY: trackOriginY,
        trackHeight: trackHeight
      )
      switch recognizer.state {
      case .began:
        onScrubBegan(progress)
      case .changed:
        onScrubChanged(progress)
      case .ended, .cancelled, .failed:
        onScrubEnded()
      default:
        break
      }
    }

    @objc
    private func handleTap(_ recognizer: UITapGestureRecognizer) {
      guard isEnabled, isRulerVisible, let anchorView, trackHeight > 0 else { return }
      guard recognizer.state == .ended else { return }
      let y = recognizer.location(in: anchorView).y
      let progress = ListQuickScrubberMath.progress(
        forLocalY: y,
        trackOriginY: trackOriginY,
        trackHeight: trackHeight
      )
      onTapJump(progress)
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldReceive touch: UITouch
    ) -> Bool {
      guard isEnabled, let anchorView, anchorView.bounds.width > 0, anchorView.bounds.height > 0
      else {
        return false
      }
      let point = touch.location(in: anchorView)
      if gestureRecognizer === panRecognizer {
        let inRightStrip =
          point.x >= anchorView.bounds.width - ListQuickScrubberMath.edgeHotzoneWidth
          && point.x <= anchorView.bounds.width + 8
        let inVerticalRange =
          point.y >= safeTopInset && point.y <= anchorView.bounds.height - safeBottomInset
        return inRightStrip && inVerticalRange
      }
      if gestureRecognizer === tapRecognizer {
        guard isRulerVisible, trackHeight > 0 else { return false }
        let inRightStrip =
          point.x >= anchorView.bounds.width - ListQuickScrubberMath.visibleTapHotzoneWidth
          && point.x <= anchorView.bounds.width + 8
        let inTrackBand =
          point.y >= trackOriginY - 14 && point.y <= trackOriginY + trackHeight + 14
        return inRightStrip && inTrackBand
      }
      return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard isEnabled, let anchorView else { return false }
      if gestureRecognizer === panRecognizer,
        let pan = gestureRecognizer as? UIPanGestureRecognizer
      {
        return ListQuickScrubberMath.shouldBeginVerticalScrub(
          velocity: pan.velocity(in: anchorView),
          translation: pan.translation(in: anchorView)
        )
      }
      if gestureRecognizer === tapRecognizer {
        return isRulerVisible && trackHeight > 0
      }
      return false
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      guard isEnabled, let scrollView = attachedScrollView else { return false }
      if gestureRecognizer === panRecognizer {
        // 仅在右侧边缘垂直拖动触发时优先于列表自身纵向滚动，绝不阻拦横向左滑 `.swipeActions`。
        return otherGestureRecognizer === scrollView.panGestureRecognizer
      }
      if gestureRecognizer === tapRecognizer {
        guard isRulerVisible else { return false }
        if otherGestureRecognizer === panRecognizer
          || otherGestureRecognizer === scrollView.panGestureRecognizer
        {
          return false
        }
        guard let otherView = otherGestureRecognizer.view else { return false }
        // 标尺可见且命中刻度时，优先完成快速跳转，防止误触穿透到下方列表行按钮。
        return otherView.isDescendant(of: scrollView) && otherView !== scrollView
      }
      return false
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      // 允许底层根容器的被动滚动观察器（如底部 75% 居中缩小底栏监听）无干扰共存。
      if let scrollView = attachedScrollView,
        let otherView = otherGestureRecognizer.view,
        !otherView.isDescendant(of: scrollView)
      {
        return true
      }
      return false
    }

    // MARK: - 精准定位所属 List 的纵向 UIScrollView

    private static func findHostingListScrollView(for anchorView: UIView) -> UIScrollView? {
      guard let window = anchorView.window else { return nil }
      let anchorFrame = anchorView.convert(anchorView.bounds, to: window)
      guard anchorFrame.width > 10, anchorFrame.height > 10 else { return nil }

      var current: UIView? = anchorView.superview
      var depth = 0
      while let container = current, depth < 8 {
        var candidates: [UIScrollView] = []
        collectMatchingScrollViews(
          in: container,
          window: window,
          anchorFrame: anchorFrame,
          into: &candidates
        )
        if let collectionView = candidates.first(where: { $0 is UICollectionView }) {
          return collectionView
        }
        if let best = candidates.max(by: { lhs, rhs in
          overlapArea(lhs, window: window, anchorFrame: anchorFrame)
            < overlapArea(rhs, window: window, anchorFrame: anchorFrame)
        }) {
          return best
        }
        if container === window {
          break
        }
        current = container.superview
        depth += 1
      }
      return nil
    }

    private static func collectMatchingScrollViews(
      in root: UIView,
      window: UIWindow,
      anchorFrame: CGRect,
      into results: inout [UIScrollView]
    ) {
      if let scrollView = root as? UIScrollView,
        !scrollView.isHidden,
        scrollView.alpha > 0.01,
        scrollView.window === window
      {
        let frame = scrollView.convert(scrollView.bounds, to: window)
        let overlap = frame.intersection(anchorFrame)
        let matchesGeometry =
          overlap.width >= anchorFrame.width * 0.72
          && overlap.height >= anchorFrame.height * 0.5
        let isHorizontalOnly =
          scrollView.contentSize.width > scrollView.bounds.width + 2
          && scrollView.contentSize.height <= scrollView.bounds.height + 2
        if matchesGeometry && !isHorizontalOnly {
          results.append(scrollView)
        }
      }
      for subview in root.subviews {
        collectMatchingScrollViews(
          in: subview,
          window: window,
          anchorFrame: anchorFrame,
          into: &results
        )
      }
    }

    private static func overlapArea(
      _ scrollView: UIScrollView,
      window: UIWindow,
      anchorFrame: CGRect
    ) -> CGFloat {
      let frame = scrollView.convert(scrollView.bounds, to: window)
      let overlap = frame.intersection(anchorFrame)
      guard !overlap.isNull else { return 0 }
      return overlap.width * overlap.height
    }
  }
}
