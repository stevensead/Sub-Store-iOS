import SwiftUI

enum ResourceImportHelpKind: String, Identifiable, Sendable {
  case subscriptions
  case files

  var id: String { rawValue }

  var navigationTitle: String {
    switch self {
    case .subscriptions: L10n.tr("导入订阅说明")
    case .files: L10n.tr("导入文件说明")
    }
  }

  var sourceDescription: String {
    switch self {
    case .subscriptions:
      L10n.tr("支持 Sub-Store 导出的单条订阅、组合订阅，或由它们组成的 JSON 数组。")
    case .files:
      L10n.tr("支持 Sub-Store 导出的普通文件、Mihomo 配置，或由它们组成的 JSON 数组。")
    }
  }

  var exportStep: String {
    switch self {
    case .subscriptions:
      L10n.tr("在订阅列表打开目标资源的更多操作，选择“导出定义”。")
    case .files:
      L10n.tr("在文件列表打开目标资源的更多操作，选择“导出定义”。")
    }
  }
}

struct ResourceImportHelpSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let kind: ResourceImportHelpKind

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: DesignToken.Spacing.section) {
          introduction

          VStack(alignment: .leading, spacing: DesignToken.Spacing.large) {
            step(1, title: L10n.tr("导出定义"), content: kind.exportStep)
            step(2, title: L10n.tr("选择导入"), content: L10n.tr("回到新建面板，点击“导入”并选择导出的 JSON 文件。"))
            step(3, title: L10n.tr("检查结果"), content: L10n.tr("导入完成后会显示成功数量；失败项目不会覆盖现有资源。"))
          }

          notice
        }
        .padding(DesignToken.Spacing.large)
      }
      .deskGround()
      .navigationTitle(kind.navigationTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("完成"), systemImage: "checkmark") { dismiss() }
            .accessibilityIdentifier("关闭导入说明")
        }
      }
    }
    .accessibilityIdentifier("导入说明")
    .subStoreSheet(desk: true)
  }

  private var introduction: some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Image(systemName: "doc.badge.arrow.up")
        .font(.title2)
        .foregroundStyle(.blue)
        .frame(width: 44, height: 44)
        .background(.blue.opacity(0.16), in: .rect(cornerRadius: DesignToken.Radius.control))

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text(L10n.tr("使用 Sub-Store JSON 定义"))
          .font(.headline)
        Text(kind.sourceDescription)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .padding(DesignToken.Spacing.large)
    .frame(maxWidth: .infinity, alignment: .leading)
    .subStoreGlass(
      .surface,
      in: RoundedRectangle(cornerRadius: DesignToken.Radius.card, style: .continuous)
    )
  }

  private var notice: some View {
    Label {
      Text(L10n.tr("仅选择来自可信来源的 JSON。导入前会验证数据结构；处理后的订阅文本、配置下载结果和完整备份不能在这里导入。"))
    } icon: {
      Image(systemName: "lock.shield")
        .foregroundStyle(.orange)
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .padding(DesignToken.Spacing.large)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      DesignToken.ColorToken.secondaryGroupedBackground,
      in: .rect(cornerRadius: DesignToken.Radius.card)
    )
  }

  private func step(
    _ number: Int,
    title: String,
    content: String
  ) -> some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Text(verbatim: "\(number)")
        .font(.subheadline.bold())
        .foregroundStyle(.white)
        .frame(width: 28, height: 28)
        .background(.blue, in: .circle)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text(verbatim: title)
          .font(.headline)
        Text(verbatim: content)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
