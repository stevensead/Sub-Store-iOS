import SwiftUI
import UIKit

/// 节点名称与 AI 提示词复制弹窗（统一走全局 Toast 与 `.subStoreSheet(desk: true)`，移除局部 `AppBanner` 与 `.ultraThinMaterial`）。
struct PreviewNodeNamesSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppNotificationCenter.self) private var notifications

  let mode: SubscriptionPreviewView.Mode
  let nodes: [JSONValue]

  private var infos: [PreviewNodeInfo] {
    PreviewNodeNamesContract.extract(from: .array(nodes))
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          SubStoreBanner(tone: .neutral, systemImage: "sparkles") {
            Text(
              L10n.tr("可复制全部节点名，也可复制提示词让 AI 生成通用 JavaScript 脚本，再粘贴到脚本操作中实现自定义重命名。若想实时处理，可参考 [使用 AI 处理节点](https://telegram.me/zhetengsha/5277)。")
            )
            .tint(SubStorePalette.control)
          }

          if infos.isEmpty {
            EmptyStateCard(
              systemImage: "list.bullet",
              title: L10n.tr("没有节点名称"),
              message: L10n.tr("当前预览侧没有可提取的节点名称。")
            )
          } else {
            Text(verbatim: PreviewNodeNamesContract.formattedNames(infos))
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStoreCodeColors.foreground)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(14)
              .subStoreCodeSurface(
                in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.card, style: .continuous)
              )
              .accessibilityIdentifier("节点名称文本")
          }
        }
        .padding(SubStoreMetrics.Spacing.formHorizontalMargin)
      }
      .deskGround()
      .navigationTitle("\(mode.title)全部节点名")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("关闭")) { dismiss() }
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        FormBottomActionBar(spacing: 10) {
          Button {
            copy(
              PreviewNodeNamesContract.formattedNames(infos),
              message: L10n.tr("节点名已复制")
            )
          } label: {
            Label(L10n.tr("复制全部节点名"), systemImage: "doc.on.doc")
          }
          .buttonStyle(.secondary(.large, fill: true))

          Button {
            copy(
              PreviewNodeNamesContract.prompt(for: infos),
              message: L10n.tr("提示词已复制")
            )
          } label: {
            Label(L10n.tr("复制提示词"), systemImage: "sparkles")
          }
          .buttonStyle(.primary(.large, fill: true))
        }
        .disabled(infos.isEmpty)
      }
      .overlay(alignment: .bottom) {
        SubStoreToastHost(bottomPadding: 84)
      }
    }
    .subStoreSheet(desk: true)
  }

  private func copy(_ text: String, message: String) {
    UIPasteboard.general.string = text
    notifications.show(title: message, kind: .success, channel: "preview.names")
  }
}
