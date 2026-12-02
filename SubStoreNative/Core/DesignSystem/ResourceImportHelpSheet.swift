import SwiftUI

enum ResourceImportHelpKind: String, Identifiable, Sendable {
  case subscriptions
  case files

  var id: String { rawValue }

  var navigationTitle: LocalizedStringResource {
    switch self {
    case .subscriptions: "导入订阅说明"
    case .files: "导入文件说明"
    }
  }

  var sourceDescription: LocalizedStringResource {
    switch self {
    case .subscriptions:
      "支持 Sub Store 导出的单条订阅、组合订阅，或由它们组成的 JSON 数组。"
    case .files:
      "支持 Sub Store 导出的普通文件、Mihomo 配置，或由它们组成的 JSON 数组。"
    }
  }

  var exportStep: LocalizedStringResource {
    switch self {
    case .subscriptions:
      "在订阅列表打开目标资源的更多操作，选择“导出定义”。"
    case .files:
      "在文件列表打开目标资源的更多操作，选择“导出定义”。"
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
            step(1, title: "导出定义", content: kind.exportStep)
            step(2, title: "选择导入", content: "回到新建面板，点击“导入”并选择导出的 JSON 文件。")
            step(3, title: "检查结果", content: "导入完成后会显示成功数量；失败项目不会覆盖现有资源。")
          }

          notice
        }
        .padding(DesignToken.Spacing.large)
      }
      .background(DesignToken.ColorToken.groupedBackground)
      .navigationTitle(kind.navigationTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成", systemImage: "checkmark") { dismiss() }
            .accessibilityIdentifier("关闭导入说明")
        }
      }
    }
    .accessibilityIdentifier("导入说明")
  }

  private var introduction: some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Image(systemName: "doc.badge.arrow.up")
        .font(.title2)
        .foregroundStyle(.blue)
        .frame(width: 44, height: 44)
        .background(.blue.opacity(0.16), in: .rect(cornerRadius: DesignToken.Radius.control))

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text("使用 Sub Store JSON 定义")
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
      Text("仅选择来自可信来源的 JSON。导入前会验证数据结构；处理后的订阅文本、配置下载结果和完整备份不能在这里导入。")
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
    title: LocalizedStringResource,
    content: LocalizedStringResource
  ) -> some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Text(verbatim: "\(number)")
        .font(.subheadline.bold())
        .foregroundStyle(.white)
        .frame(width: 28, height: 28)
        .background(.blue, in: .circle)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text(title)
          .font(.headline)
        Text(content)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
