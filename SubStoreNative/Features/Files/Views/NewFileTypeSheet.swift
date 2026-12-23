import SwiftUI

/// 新建文件类型选择器（升级为 Phase 1 `FittedSheet`，零硬编码高度）。
struct NewFileTypeSheet: View {
  @State private var helpKind: ResourceImportHelpKind?
  let onSelect: (FilesRoute) -> Void
  let onImport: () -> Void

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(
        title: Text(L10n.tr("新建文件")),
        note: Text(L10n.tr("选择创建普通文件、Mihomo 配置或导入 JSON 定义"))
      ) {
        HStack(spacing: 4) {
          Button {
            helpKind = .files
          } label: {
            SubStoreRoundIcon(
              systemImage: "info",
              size: SubStoreMetrics.Size.sheetCloseVisual
            )
            .frame(
              width: SubStoreMetrics.Size.minHitTarget,
              height: SubStoreMetrics.Size.minHitTarget
            )
            .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .padding(-6)
          .accessibilityLabel(L10n.tr("导入说明"))
          .accessibilityIdentifier("文件导入说明")

          SheetCloseButton()
        }
      }
    } content: {
      VStack(spacing: 0) {
        optionRow(
          title: L10n.tr("普通文件"),
          subtitle: L10n.tr("规则集、Surge/Quantumult X 配置模板或远程文本文件"),
          systemImage: "doc.text",
          tone: .blue,
          identifier: "普通文件",
          first: true,
          last: false
        ) {
          onSelect(.create(.regular))
        }

        optionRow(
          title: L10n.tr("Mihomo 配置"),
          subtitle: L10n.tr("基于订阅/组合/模板动态生成 Clash Meta / Mihomo 配置"),
          systemImage: "slider.horizontal.3",
          tone: .attention,
          identifier: "Mihomo 配置",
          first: false,
          last: false
        ) {
          onSelect(.create(.mihomo))
        }

        optionRow(
          title: L10n.tr("从 JSON 文件导入"),
          subtitle: L10n.tr("支持 Sub-Store 导出的普通文件、Mihomo 配置或数组 JSON"),
          systemImage: "square.and.arrow.down",
          tone: .violet,
          identifier: "导入",
          first: false,
          last: true
        ) {
          onImport()
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 16)
    }
    .sheet(item: $helpKind) { kind in
      ResourceImportHelpSheet(kind: kind)
        .subStoreSheet(desk: true)
    }
  }

  private func optionRow(
    title: String,
    subtitle: String,
    systemImage: String,
    tone: SubStoreTone,
    identifier: String,
    first: Bool,
    last: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        SubStoreTile(systemImage: systemImage, tone: tone, size: .regular)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: title)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
          Text(verbatim: subtitle)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(2)
        }
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .font(SubStoreTypography.icon(13, .semibold))
          .foregroundStyle(SubStorePalette.faint)
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(FormCardSlice(first: first, last: last))
    .overlay(alignment: .bottom) {
      if !last {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
          .padding(.leading, 66)
      }
    }
    .accessibilityIdentifier(identifier)
  }
}
