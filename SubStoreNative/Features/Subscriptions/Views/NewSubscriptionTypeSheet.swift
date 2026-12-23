import SwiftUI

/// 新建订阅类型选择器（升级为 Phase 1 `FittedSheet`，零硬编码高度）。
struct NewSubscriptionTypeSheet: View {
  @State private var helpKind: ResourceImportHelpKind?
  let onSelect: (SubscriptionsRoute) -> Void
  let onImport: () -> Void

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(
        title: Text(L10n.tr("新建订阅")),
        note: Text(L10n.tr("选择创建单条、组合订阅或导入 JSON 定义"))
      ) {
        HStack(spacing: 4) {
          Button {
            helpKind = .subscriptions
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
          .accessibilityIdentifier("订阅导入说明")

          SheetCloseButton()
        }
      }
    } content: {
      VStack(spacing: 0) {
        optionRow(
          title: L10n.tr("单条订阅"),
          subtitle: L10n.tr("配置远程订阅链接或粘贴本地节点内容"),
          systemImage: SubscriptionResourceKind.subscription.icon,
          tone: .blue,
          identifier: "单条订阅",
          first: true,
          last: false
        ) {
          onSelect(.create(.subscription))
        }

        optionRow(
          title: L10n.tr("组合订阅"),
          subtitle: L10n.tr("合并多条单条订阅并统一执行节点操作链"),
          systemImage: SubscriptionResourceKind.collection.icon,
          tone: .attention,
          identifier: "组合订阅",
          first: false,
          last: false
        ) {
          onSelect(.create(.collection))
        }

        optionRow(
          title: L10n.tr("从 JSON 文件导入"),
          subtitle: L10n.tr("支持 Sub-Store 导出的单条、组合或数组 JSON"),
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
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
