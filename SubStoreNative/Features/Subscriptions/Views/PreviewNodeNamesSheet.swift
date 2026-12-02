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
              "可复制全部节点名，也可复制提示词让 AI 生成通用 JavaScript 脚本，再粘贴到脚本操作中实现自定义重命名。若想实时处理，可参考 [使用 AI 处理节点](https://telegram.me/zhetengsha/5277)。"
            )
            .tint(SubStorePalette.control)
          }

          if infos.isEmpty {
            EmptyStateCard(
              systemImage: "list.bullet",
              title: "没有节点名称",
              message: "当前预览侧没有可提取的节点名称。"
            )
          } else {
            Text(verbatim: PreviewNodeNamesContract.formattedNames(infos))
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStoreCodeColors.foreground)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(14)
              .background(
                SubStorePalette.codeBlock,
                in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.card, style: .continuous)
              )
              .overlay {
                RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.card, style: .continuous)
                  .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
              }
              .accessibilityIdentifier("节点名称文本")
          }
        }
        .padding(SubStoreMetrics.Spacing.formHorizontalMargin)
      }
      .background(SubStorePalette.desk.ignoresSafeArea())
      .navigationTitle("\(mode.title)全部节点名")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        HStack(spacing: 10) {
          Button {
            copy(
              PreviewNodeNamesContract.formattedNames(infos),
              message: "节点名已复制"
            )
          } label: {
            Label("复制全部节点名", systemImage: "doc.on.doc")
          }
          .buttonStyle(.secondary(.large, fill: true))

          Button {
            copy(
              PreviewNodeNamesContract.prompt(for: infos),
              message: "提示词已复制"
            )
          } label: {
            Label("复制提示词", systemImage: "sparkles")
          }
          .buttonStyle(.primary(.large, fill: true))
        }
        .disabled(infos.isEmpty)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .subStoreGlass(
          .tray,
          in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous)
        )
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.bottom, 8)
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
