import SwiftUI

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
    _ key: LocalizedStringKey,
    count: Int? = nil,
    topPadding: CGFloat = SubStoreMetrics.Spacing.sectionTopFirst
  ) {
    self.init(text: Text(key), count: count, topPadding: topPadding) { EmptyView() }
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
        Text(verbatim: "正在处理：\(name)")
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
    .accessibilityLabel("\(progress.actionTitle)，已完成 \(progress.completed) 项，共 \(progress.total) 项")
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
}
