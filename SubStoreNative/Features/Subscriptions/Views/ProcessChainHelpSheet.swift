import SwiftUI

enum ProcessChainHelpContent: Identifiable {
  case overview
  case process(SubscriptionProcess)

  var id: String {
    switch self {
    case .overview: "overview"
    case .process(let process): "process-\(process.id ?? process.type)"
    }
  }
}

struct ProcessChainHelpSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let content: ProcessChainHelpContent

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: DesignToken.Spacing.section) {
          hero
          switch content {
          case .overview:
            overview
          case .process(let process):
            processDetails(process)
          }
        }
        .padding(DesignToken.Spacing.large)
      }
      .background(DesignToken.ColorToken.groupedBackground)
      .navigationTitle(navigationTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成", systemImage: "checkmark") { dismiss() }
            .accessibilityIdentifier("关闭节点操作帮助")
        }
      }
    }
    .accessibilityIdentifier("节点操作帮助")
  }

  private var navigationTitle: LocalizedStringResource {
    switch content {
    case .overview: "节点操作帮助"
    case .process: "处理器说明"
    }
  }

  private var hero: some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Image(systemName: "point.3.connected.trianglepath.dotted")
        .font(.title2)
        .foregroundStyle(.blue)
        .frame(width: 44, height: 44)
        .background(.blue.opacity(0.16), in: .rect(cornerRadius: DesignToken.Radius.control))

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text("有序处理链")
          .font(.headline)
        Text("节点操作从上到下执行；拖动可以改变执行顺序。")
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

  private var overview: some View {
    VStack(alignment: .leading, spacing: DesignToken.Spacing.large) {
      helpRow(
        systemImage: "power",
        title: "启用",
        description: "控制处理器是否保存为启用状态。关闭后仍会保存，但后端不会执行。"
      )
      helpRow(
        systemImage: "eye",
        title: "预览",
        description: "只控制本次即时预览是否包含该处理器，不会改变保存内容。"
      )
      helpRow(
        systemImage: "arrow.up.arrow.down",
        title: "排序",
        description: "进入系统排序模式后拖动处理器；保存和预览都使用当前顺序。"
      )
      helpRow(
        systemImage: "doc.on.doc",
        title: "复制与导入",
        description: "单项或整链复制为 JSON；从剪贴板导入时会为重复 ID 生成新 ID。"
      )

      Label(
        "“修改响应”只在下载响应发送前执行，不能参与即时预览，因此预览开关固定关闭。",
        systemImage: "info.circle"
      )
      .font(.footnote)
      .foregroundStyle(.secondary)
      .padding(DesignToken.Spacing.large)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        DesignToken.ColorToken.secondaryGroupedBackground,
        in: .rect(cornerRadius: DesignToken.Radius.card)
      )
    }
  }

  private func processDetails(_ process: SubscriptionProcess) -> some View {
    let definition = ProcessDefinition.definition(for: process.type)
    return VStack(alignment: .leading, spacing: DesignToken.Spacing.large) {
      LabeledContent("处理器", value: definition?.title ?? process.type)
      LabeledContent("类型标识", value: process.type)
      LabeledContent("即时预览") {
        if ProcessPreviewContract.canPreview(process) {
          Text("支持")
        } else {
          Text("不支持")
        }
      }

      Group {
        if let summary = definition?.summary {
          Text(summary)
        } else {
          Text("这是后端提供的扩展处理器；参数会按原始 JSON 完整保留。")
        }
      }
      .font(.body)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(DesignToken.Spacing.large)
      .background(
        DesignToken.ColorToken.secondaryGroupedBackground,
        in: .rect(cornerRadius: DesignToken.Radius.card)
      )

      if !ProcessPreviewContract.canPreview(process) {
        Label(
          "该处理器依赖真实下载响应阶段，保存后会执行，但即时预览会自动排除。",
          systemImage: "eye.slash"
        )
        .font(.footnote)
        .foregroundStyle(.orange)
      }
    }
  }

  private func helpRow(
    systemImage: String,
    title: LocalizedStringResource,
    description: LocalizedStringResource
  ) -> some View {
    HStack(alignment: .top, spacing: DesignToken.Spacing.medium) {
      Image(systemName: systemImage)
        .foregroundStyle(.blue)
        .frame(width: 28, height: 28)

      VStack(alignment: .leading, spacing: DesignToken.Spacing.extraSmall) {
        Text(title)
          .font(.headline)
        Text(description)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
