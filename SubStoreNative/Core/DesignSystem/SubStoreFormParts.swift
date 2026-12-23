import SwiftUI

// MARK: - 表单密度与容器环境值

/// 分组表单行密度：`.regular`（50pt，标准设置与编辑器）与 `.compact`（46pt，信息密集页）。
enum FormDensity: Sendable {
  case regular
  case compact

  var minHeight: CGFloat {
    self == .regular
      ? SubStoreMetrics.Size.formRegularRowHeight
      : SubStoreMetrics.Size.formCompactRowHeight
  }

  var padding: CGFloat { self == .regular ? 9 : 8 }

  var font: Font {
    self == .regular ? SubStoreTypography.body : SubStoreTypography.compactRow
  }
}

extension EnvironmentValues {
  @Entry var formDensity = FormDensity.regular
  /// 表单行左侧图标是否预留 30pt 宽槽位（承载自定义资源图标/徽章）。
  @Entry var formWideIcons = false
}

extension ContainerValues {
  @Entry var formBare = false
  @Entry var formBareTop: CGFloat?
  @Entry var formBareBottom: CGFloat?
  @Entry var formRowInsets: EdgeInsets?
  @Entry var formRowFill: Color?
  @Entry var formFootnote = false
}

/// 标记置于卡片下方渲染的分组脚注。
struct FormFootnoteMark<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      content
    }
    .containerValue(\.formFootnote, true)
  }
}

// MARK: - View 便捷修饰符

extension View {
  /// Grouped Desk 风格表单页：微灰底 + 18pt 发丝白卡 + 内联导航标题。
  func formPage(
    _ title: Text,
    density: FormDensity = .regular,
    wideIcons: Bool = false,
    bottomMargin: CGFloat = 32
  ) -> some View {
    deskForm(density, wideIcons: wideIcons, bottomMargin: bottomMargin)
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
  }

  /// 带副标题的 Grouped Desk 表单页（iOS 26 原生副标题，iOS 18 回退双行居中标题）。
  func formPage(
    _ title: Text,
    subtitle: Text,
    density: FormDensity = .regular,
    wideIcons: Bool = false,
    bottomMargin: CGFloat = 32
  ) -> some View {
    deskForm(density, wideIcons: wideIcons, bottomMargin: bottomMargin)
      .subStoreNavigationTitle(title, subtitle: subtitle)
      .navigationBarTitleDisplayMode(.inline)
  }

  /// Grouped Desk 表单工作台底板：
  /// - 普通整页/Push 页面：纯色模式为 `SubStorePalette.desk`，开启主题渐变后渲染 4×4 曲面丝绸流光画布；
  /// - 模态弹窗（`subStoreInModalSheet == true`）：绝不绘制主题流光，液态玻璃/磨砂下完全透明以透出弹窗原始无色透明玻璃背景。
  func deskGround() -> some View {
    background {
      SubStoreDeskBackdropView()
    }
  }

  /// 将 `Form` 渲染为微灰工作台 + 发丝圆角白卡风格（主页面与 Push 页自动透出 4×4 曲面丝绸渐变，弹窗内则保持原始无色透明液态玻璃）。
  /// 当外层容器已统一挂载 `.deskGround()` 时可传 `showsBackdrop: false`，避免内外双层渐变坐标系错位。
  func deskForm(
    _ density: FormDensity = .regular,
    wideIcons: Bool = false,
    bottomMargin: CGFloat = 32,
    showsBackdrop: Bool = true
  ) -> some View {
    formStyle(DeskFormStyle(bottomMargin: bottomMargin))
      .scrollContentBackground(.hidden)
      .background {
        if showsBackdrop {
          SubStoreDeskBackdropView()
        }
      }
      .subStoreScrollEdgeSoftBottom()
      .labelStyle(FormRowLabelStyle())
      .labeledContentStyle(FormValueStyle())
      .environment(\.formDensity, density)
      .environment(\.formWideIcons, wideIcons)
  }

  /// 裸露在微灰工作台上的独立行（无白卡包裹，自动打断前后卡片圆角；未显式指定上下留白时自动与相邻卡片保持 12pt 间隔）。
  func formBareRow(top: CGFloat? = nil, bottom: CGFloat? = nil) -> some View {
    frame(maxWidth: .infinity)
      .containerValue(\.formBare, true)
      .containerValue(\.formBareTop, top)
      .containerValue(\.formBareBottom, bottom)
  }

  /// 覆盖单行在卡片内的自定义内边距。
  func formRowInsets(_ insets: EdgeInsets) -> some View {
    containerValue(\.formRowInsets, insets)
  }

  /// 覆盖单行在卡片内的浅色高亮底色（如警告提示行）。
  func formRowFill(_ fill: Color) -> some View {
    containerValue(\.formRowFill, fill)
  }
}

// MARK: - DeskFormStyle 与核心切片

/// 自适应工作台底板视图：在普通页面渲染流光/中性底板，在模态弹窗内严格跳过主题流光，液态玻璃/磨砂下完全透明。
struct SubStoreDeskBackdropView: View {
  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.subStoreInModalSheet) private var inModalSheet

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  var body: some View {
    if inModalSheet {
      switch effectiveMaterial {
      case .liquidGlass, .acrylic:
        Color.clear
      case .solid:
        SubStorePalette.desk
          .ignoresSafeArea()
          .allowsHitTesting(false)
      }
    } else {
      SubStorePageBackdrop(fallbackColor: SubStorePalette.desk)
    }
  }
}

/// Grouped Desk 表单样式：底层保持 SwiftUI 原生 `List`，完整保留 `.swipeActions`、`.onMove` 与导航高亮。
struct DeskFormStyle: FormStyle {
  var bottomMargin: CGFloat = 32

  func makeBody(configuration: Configuration) -> some View {
    DeskFormList(content: configuration.content, bottomMargin: bottomMargin)
  }
}

/// 为 `SubviewsCollection` / `SectionCollection` 或 `[Subview]` 构造严格唯一且稳定的行标识序列：
/// - 正常情况下每个子视图拥有独立的 `Subview.ID`，`occurrence` 恒为 `0`，条件行动态插删不会导致兄弟行状态错位；
/// - 即使极端场景下存在重复 `Subview.ID`（如显式重复 `.id(...)` 或跨 iOS/SwiftUI 运行时行为差异），
///   通过 `(baseID, occurrence)` 复合键兜底，杜绝 `ForEach` ID 碰撞与后续行被复用渲染为前一行副本。
enum SubStoreSubviewIdentity {
  struct OccurrenceKey<BaseID: Hashable>: Hashable {
    let baseID: BaseID
    let occurrence: Int
  }

  struct IdentifiedSubview: Identifiable {
    let id: OccurrenceKey<Subview.ID>
    let index: Int
    let subview: Subview
  }

  struct IdentifiedSection: Identifiable {
    let id: OccurrenceKey<SectionConfiguration.ID>
    let index: Int
    let section: SectionConfiguration
  }

  static func uniqueKeys<ID: Hashable>(for rawIDs: [ID]) -> [OccurrenceKey<ID>] {
    var seenCounts: [ID: Int] = [:]
    seenCounts.reserveCapacity(rawIDs.count)
    return rawIDs.map { rawID in
      let occurrence = seenCounts[rawID, default: 0]
      seenCounts[rawID] = occurrence + 1
      return OccurrenceKey(baseID: rawID, occurrence: occurrence)
    }
  }

  static func identifiedSubviews<S: Sequence>(from subviews: S) -> [IdentifiedSubview]
  where S.Element == Subview {
    let array = Array(subviews)
    let keys = uniqueKeys(for: array.map(\.id))
    return zip(array.indices, zip(keys, array)).map { index, pair in
      IdentifiedSubview(id: pair.0, index: index, subview: pair.1)
    }
  }

  static func identifiedSections<S: Sequence>(from sections: S) -> [IdentifiedSection]
  where S.Element == SectionConfiguration {
    let array = Array(sections)
    let keys = uniqueKeys(for: array.map(\.id))
    return zip(array.indices, zip(keys, array)).map { index, pair in
      IdentifiedSection(id: pair.0, index: index, section: pair.1)
    }
  }
}

private struct DeskFormList<Content: View>: View {
  let content: Content
  let bottomMargin: CGFloat

  var body: some View {
    List {
      Group(sections: content) { sections in
        let items = SubStoreSubviewIdentity.identifiedSections(from: sections)
        ForEach(items) { item in
          let index = item.index
          let section = item.section
          if section.header.isEmpty {
            Color.clear
              .frame(height: index == 0 ? 10 : SubStoreMetrics.Spacing.sectionTop)
              .formPlainRow(EdgeInsets())
          } else {
            FormSectionLabel { section.header }
          }
          FormCard(rows: section.content)
          if !section.footer.isEmpty {
            FormFootnote { section.footer }
          }
        }
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .environment(\.defaultMinListRowHeight, 1)
    .contentMargins(.bottom, bottomMargin, for: .scrollContent)
    .subStoreScrollEdgeSoftBottom()
  }
}

/// 分组标题（32pt 水平缩进，13.5pt `.medium`，严禁自动全大写）。
struct FormSectionLabel<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 6) {
      content
    }
    .font(SubStoreTypography.section)
    .foregroundStyle(SubStorePalette.ink3)
    .textCase(nil)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityAddTraits(.isHeader)
    .formPlainRow(
      EdgeInsets(
        top: SubStoreMetrics.Spacing.sectionTop,
        leading: SubStoreMetrics.Spacing.formSectionIndent,
        bottom: SubStoreMetrics.Spacing.formSectionBottom,
        trailing: SubStoreMetrics.Spacing.formSectionIndent
      )
    )
  }
}

/// 分组脚注（32pt 水平缩进，13pt `SubStorePalette.ink3`）。
struct FormFootnote<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      content
    }
    .font(SubStoreTypography.footnote)
    .foregroundStyle(SubStorePalette.ink3)
    .lineSpacing(2)
    .frame(maxWidth: .infinity, alignment: .leading)
    .formPlainRow(
      EdgeInsets(
        top: SubStoreMetrics.Spacing.formFootnoteTop,
        leading: SubStoreMetrics.Spacing.formSectionIndent,
        bottom: 0,
        trailing: SubStoreMetrics.Spacing.formSectionIndent
      )
    )
  }
}

private struct FormCard: View {
  let rows: SubviewsCollection
  @Environment(\.formDensity) private var density

  var body: some View {
    let items = SubStoreSubviewIdentity.identifiedSubviews(from: rows)
    ForEach(items) { item in
      let index = item.index
      let row = item.subview
      if row.containerValues.formFootnote {
        FormFootnote { row }
      } else if row.containerValues.formBare {
        let prev = index > 0 ? rows[index - 1] : nil
        let next = index + 1 < rows.count ? rows[index + 1] : nil
        let topInset =
          row.containerValues.formBareTop
          ?? (prev != nil && prev?.containerValues.formBare == false
            ? SubStoreMetrics.Spacing.formBareGap : 0)
        let bottomInset =
          row.containerValues.formBareBottom
          ?? (next != nil && next?.containerValues.formFootnote == false
            ? SubStoreMetrics.Spacing.formBareGap : 0)
        row
          .listRowBackground(Color.clear)
          .listRowInsets(
            EdgeInsets(
              top: topInset,
              leading: SubStoreMetrics.Spacing.formHorizontalMargin,
              bottom: bottomInset,
              trailing: SubStoreMetrics.Spacing.formHorizontalMargin
            )
          )
          .listRowSeparator(.hidden)
      } else {
        let first = index == 0 || Self.breaks(rows[index - 1])
        let last = index == rows.count - 1 || Self.breaks(rows[index + 1])
        let pad = density.padding
        let inner =
          row.containerValues.formRowInsets
          ?? EdgeInsets(
            top: pad,
            leading: SubStoreMetrics.Spacing.formCardInnerHorizontal,
            bottom: pad,
            trailing: SubStoreMetrics.Spacing.formCardInnerHorizontal
          )
        let margin = SubStoreMetrics.Spacing.formHorizontalMargin

        row
          .font(density.font)
          .frame(
            maxWidth: .infinity,
            minHeight: density.minHeight - 2 * pad,
            alignment: .leading
          )
          .listRowInsets(
            EdgeInsets(
              top: inner.top,
              leading: margin + inner.leading,
              bottom: inner.bottom,
              trailing: margin + inner.trailing
            )
          )
          .listRowBackground(
            FormCardSlice(
              first: first,
              last: last,
              fill: row.containerValues.formRowFill
            )
            .padding(.horizontal, margin)
          )
          .listRowSeparator(first ? .hidden : .visible, edges: .top)
          .listRowSeparator(last ? .hidden : .visible, edges: .bottom)
          .listRowSeparatorTint(SubStorePalette.line)
          .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] + inner.trailing }
      }
    }
  }

  private static func breaks(_ row: Subview) -> Bool {
    row.containerValues.formBare || row.containerValues.formFootnote
  }
}

/// 表单卡片单行切片：首尾使用 18pt 连续圆角与 0.5pt 发丝环，中间行无缝拼接并保留组内缩进分割线。
/// 液态玻璃模式下对非首尾切片做 22pt 纵向延伸后严格裁切，保证所有多行设置与弹窗表单卡片均渲染为与订阅卡片一致的纯净原生 Liquid Glass，且无中间玻璃接缝。
struct FormCardSlice: View {
  let first: Bool
  let last: Bool
  var fill: Color?

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var isLiquidGlass: Bool {
    guard !reduceTransparency else { return false }
    return (preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material) == .liquidGlass
  }

  var body: some View {
    let radius = SubStoreMetrics.Radius.formGroup
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: first ? radius : 0,
      bottomLeadingRadius: last ? radius : 0,
      bottomTrailingRadius: last ? radius : 0,
      topTrailingRadius: first ? radius : 0,
      style: .continuous
    )
    let surface = Color.clear
      .raised(.card, in: shape, allowsNativeGlass: true)
      .overlay {
        if let fill {
          shape.fill(fill)
        }
      }

    if first && last {
      surface
    } else {
      let bleed: CGFloat = isLiquidGlass ? 22 : 1
      surface
        .padding(.top, first ? 0 : -bleed)
        .padding(.bottom, last ? 0 : -bleed)
        .mask {
          Rectangle()
            .padding(.horizontal, -16)
            .padding(.top, first ? -12 : 0)
            .padding(.bottom, last ? -12 : 0)
        }
    }
  }
}

private extension View {
  func formPlainRow(_ insets: EdgeInsets) -> some View {
    listRowInsets(insets)
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
  }
}

// MARK: - 表单行与常用行组件

/// 标准表单行：自动响应 `formDensity`（regular 50pt / compact 46pt），支持左侧图标、标题/副文与右侧值。
struct FormRow<Lead: View, Trail: View>: View {
  let title: Text
  var note: Text?
  @Environment(\.formWideIcons) private var wide
  @ViewBuilder var lead: Lead
  @ViewBuilder var trail: Trail

  init(
    title: Text,
    note: Text? = nil,
    @ViewBuilder lead: () -> Lead,
    @ViewBuilder trail: () -> Trail
  ) {
    self.title = title
    self.note = note
    self.lead = lead()
    self.trail = trail()
  }

  var body: some View {
    let separatorOffset: CGFloat = wide ? 0 : 2
    HStack(spacing: SubStoreMetrics.Spacing.rowIconGap) {
      if Lead.self != EmptyView.self {
        lead
          .foregroundStyle(SubStorePalette.iconInk)
          .frame(width: wide ? 30 : 22, alignment: .center)
      }

      VStack(alignment: .leading, spacing: 1) {
        title
          .foregroundStyle(SubStorePalette.ink)
          .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] - separatorOffset }
        if let note {
          note
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
        }
      }
      .layoutPriority(1)

      Spacer(minLength: 12)

      if Trail.self != EmptyView.self {
        trail
          .font(SubStoreTypography.formValue)
          .foregroundStyle(SubStorePalette.ink2)
          .lineLimit(1)
      }
    }
    .contentShape(Rectangle())
  }
}

extension FormRow where Lead == EmptyView {
  init(
    _ title: String,
    note: Text? = nil,
    @ViewBuilder trail: () -> Trail
  ) {
    self.init(title: Text(verbatim: title), note: note, lead: { EmptyView() }, trail: trail)
  }
}

extension FormRow where Lead == Image, Trail == EmptyView {
  init(
    _ title: String,
    systemImage: String,
    note: Text? = nil
  ) {
    self.init(
      title: Text(verbatim: title),
      note: note,
      lead: { Image(systemName: systemImage) },
      trail: { EmptyView() }
    )
  }
}

extension FormRow where Lead == Image {
  init(
    _ title: String,
    systemImage: String,
    note: Text? = nil,
    @ViewBuilder trail: () -> Trail
  ) {
    self.init(
      title: Text(verbatim: title),
      note: note,
      lead: { Image(systemName: systemImage) },
      trail: trail
    )
  }
}

/// 表单行标准 `LabelStyle`：20pt 线框图标槽（上限受控）+ 12pt 间距 + 对齐分割线。
struct FormRowLabelStyle: LabelStyle {
  @Environment(\.formWideIcons) private var wide

  func makeBody(configuration: Configuration) -> some View {
    let side = SubStoreTypography.iconSpace(20)
    let separatorOffset: CGFloat = wide ? 0 : 2
    HStack(spacing: SubStoreMetrics.Spacing.rowIconGap) {
      configuration.icon
        .foregroundStyle(SubStorePalette.iconInk)
        .font(SubStoreTypography.icon(18, .medium))
        .frame(width: side, height: side)
        .padding(.horizontal, wide ? 5 : 1)
      configuration.title
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] - separatorOffset }
    }
  }
}

/// 表单右侧值标准 `LabeledContentStyle`：15pt 次文字色右对齐。
struct FormValueStyle: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 0) {
      configuration.label.layoutPriority(1)
      Spacer(minLength: 12)
      configuration.content
        .font(SubStoreTypography.formValue)
        .foregroundStyle(SubStorePalette.ink2)
        .lineLimit(1)
    }
  }
}

/// 带计数尾标的表单分组标题。
struct FormCountedHeader: View {
  let title: Text
  let count: Int

  var body: some View {
    HStack(spacing: 6) {
      title
      Text(count, format: .number)
        .monospacedDigit()
        .fontWeight(.regular)
        .foregroundStyle(SubStorePalette.faint)
    }
    .accessibilityElement(children: .combine)
  }
}

/// 单选勾选行。
struct FormChoiceRow: View {
  let title: Text
  var note: Text?
  let selected: Bool
  let action: () -> Void

  @Environment(AppPreferences.self) private var preferences: AppPreferences?

  var body: some View {
    let _ = preferences?.themeRevision
    Button(action: action) {
      HStack {
        VStack(alignment: .leading, spacing: 1) {
          title.foregroundStyle(SubStorePalette.ink)
          if let note {
            note.font(SubStoreTypography.facts).foregroundStyle(SubStorePalette.ink3)
          }
        }
        Spacer(minLength: 12)
        if selected {
          Image(systemName: "checkmark")
            .font(SubStoreTypography.icon(15, .semibold))
            .foregroundStyle(SubStorePalette.control)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// 单选圆环行（可选展开附属区域）。
struct FormRadioRow<Extra: View>: View {
  let title: Text
  var note: Text?
  let selected: Bool
  let action: () -> Void
  @ViewBuilder var extra: Extra

  @Environment(AppPreferences.self) private var preferences: AppPreferences?

  init(
    title: Text,
    note: Text? = nil,
    selected: Bool,
    action: @escaping () -> Void,
    @ViewBuilder extra: () -> Extra
  ) {
    self.title = title
    self.note = note
    self.selected = selected
    self.action = action
    self.extra = extra()
  }

  var body: some View {
    let _ = preferences?.themeRevision
    VStack(alignment: .leading, spacing: 0) {
      Button(action: action) {
        HStack(alignment: .top, spacing: SubStoreMetrics.Spacing.rowIconGap) {
          Circle()
            .fill(selected ? SubStorePalette.control : Color.clear)
            .overlay {
              if selected {
                Circle().fill(SubStorePalette.onAccent).frame(width: 8, height: 8)
              } else {
                Circle().strokeBorder(SubStorePalette.lineStrong, lineWidth: 1.5)
              }
            }
            .frame(width: 20, height: 20)
            .padding(.top, 1)

          VStack(alignment: .leading, spacing: 1) {
            title.foregroundStyle(SubStorePalette.ink)
            if let note {
              note.font(SubStoreTypography.facts).foregroundStyle(SubStorePalette.ink3)
            }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(selected ? .isSelected : [])

      if selected, Extra.self != EmptyView.self {
        extra.padding(.leading, 32)
      }
    }
    .padding(.vertical, 2)
  }
}

extension FormRadioRow where Extra == EmptyView {
  init(title: Text, note: Text? = nil, selected: Bool, action: @escaping () -> Void) {
    self.init(title: title, note: note, selected: selected, action: action) { EmptyView() }
  }
}

/// 带右箭头的触发行（用于点击打开 Sheet 的操作行）。
struct FormChevronRow<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 4) {
      HStack { content }
        .frame(maxWidth: .infinity, alignment: .leading)
      Image(systemName: "chevron.right")
        .font(SubStoreTypography.icon(13, .semibold))
        .foregroundStyle(SubStorePalette.faint)
    }
    .contentShape(Rectangle())
  }
}

/// 居中红色危险操作行（显式对齐 `listRowSeparatorLeading` 至左内边距，彻底避免居中文本引发半截分割线）。
struct FormDestructiveRow: View {
  let title: Text
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      title
        .foregroundStyle(SubStorePalette.dangerStrong)
        .frame(maxWidth: .infinity)
    }
    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
  }
}

/// 强调色动作行 `LabelStyle`。
struct FormTintedLabelStyle: LabelStyle {
  @Environment(AppPreferences.self) private var preferences: AppPreferences?

  func makeBody(configuration: Configuration) -> some View {
    let _ = preferences?.themeRevision
    Label {
      configuration.title.foregroundStyle(SubStorePalette.primaryInk)
    } icon: {
      configuration.icon.foregroundStyle(SubStorePalette.primaryInk)
    }
  }
}

/// 红色危险行 `LabelStyle`。
struct FormDangerLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    Label {
      configuration.title.foregroundStyle(SubStorePalette.dangerStrong)
    } icon: {
      configuration.icon.foregroundStyle(SubStorePalette.dangerStrong)
    }
  }
}

/// 表单底部操作托盘（配合 `.safeAreaInset(edge: .bottom, spacing: 0)` 使用）：
/// - 液态玻璃模式：去实色底板与分割线，以透明 `SubStoreGlassContainer` 直接悬浮纯净原生 Liquid Glass 按钮；
/// - 轻度磨砂模式：采用悬浮圆角磨砂托盘；
/// - 纯色实底或降低透明度模式：贴合 `SubStorePalette.desk` 底板延展至安全区底缘 + 顶部 0.5pt 分隔线。
struct FormBottomActionBar<Content: View>: View {
  var spacing: CGFloat = 10
  @ViewBuilder var content: Content

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
    self.spacing = spacing
    self.content = content()
  }

  private var effectiveMaterial: SubStoreCardMaterial {
    if reduceTransparency { return .solid }
    return preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
  }

  var body: some View {
    switch effectiveMaterial {
    case .liquidGlass:
      SubStoreGlassContainer(spacing: spacing) {
        HStack(spacing: spacing) {
          content
        }
        .environment(\.subStoreGlassButtons, true)
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.top, 8)
      .padding(.bottom, 10)
      .frame(maxWidth: .infinity)

    case .acrylic:
      HStack(spacing: spacing) {
        content
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .subStoreCardMaterial(
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous),
        solidFill: SubStorePalette.tray,
        allowsNativeGlass: false
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.top, 6)
      .padding(.bottom, 8)

    case .solid:
      HStack(spacing: spacing) {
        content
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.top, 12)
      .padding(.bottom, 10)
      .frame(maxWidth: .infinity)
      .background {
        SubStorePalette.desk
          .ignoresSafeArea(edges: .bottom)
      }
      .overlay(alignment: .top) {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
      }
    }
  }
}
