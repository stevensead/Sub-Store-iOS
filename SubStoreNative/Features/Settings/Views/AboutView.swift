import SwiftUI

/// 关于页面（Grouped Desk 风格）。
struct AboutView: View {
  @Environment(\.openURL) private var openURL
  @Environment(AppState.self) private var appState

  var body: some View {
    Form {
      Section {
        VStack(spacing: 10) {
          Image("BrandAppIcon")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
            }

          Text("Sub-Store")
            .font(SubStoreTypography.hello)
            .foregroundStyle(SubStorePalette.ink)

          Text(verbatim: "版本 \(version)（\(build)）")
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .formBareRow()
      }

      Section("项目信息") {
        LabeledContent("iOS 客户端", value: "v\(version)（\(build)）")
        LabeledContent(
          appState.environment?.backend ?? "后端",
          value: appState.environment?.version.map { "v\($0)" } ?? "未连接"
        )
        externalLinkRow("Sub-Store 后端源码", url: "https://github.com/sub-store-org/Sub-Store")
        externalLinkRow(
          "后端发布说明",
          url: "https://github.com/sub-store-org/Sub-Store/releases"
        )
        externalLinkRow(
          "Sub-Store 前端源码",
          url: "https://github.com/sub-store-org/Sub-Store-Front-End"
        )
        externalLinkRow(
          "前端发布说明",
          url: "https://github.com/sub-store-org/Sub-Store-Front-End/releases"
        )
      }

      Section("社区与文档") {
        externalLinkRow("开发团队", url: "https://github.com/sub-store-org")
        externalLinkRow("项目 Wiki", url: "https://github.com/sub-store-org/Sub-Store/wiki")
        externalLinkRow("Telegram 社区", url: "https://telegram.me/cool_scripts")
        externalLinkRow("脚本教程", url: "https://telegram.me/zhetengsha/214")
      }

      Section("许可与架构") {
        LabeledContent("技术栈", value: "原生 SwiftUI · Swift 6.0")
        LabeledContent("第三方运行时依赖", value: "无")
        Text("Sub-Store 各上游项目的版权与许可归其作者所有。")
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
      }

      Section {
        LabeledContent("行为跟踪", value: "无")
        LabeledContent("第三方分析／崩溃 SDK", value: "无")
        ShareLink(item: AppDiagnostics.report(appState: appState)) {
          Label("分享脱敏诊断摘要", systemImage: "stethoscope")
        }
      } header: {
        Text("隐私与诊断")
      } footer: {
        Text("诊断摘要不会包含后端地址、Token、私钥、资源正文或设备标识。")
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("关于 Sub-Store")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
  }

  private var build: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
  }

  private func externalLinkRow(_ title: LocalizedStringKey, url: String) -> some View {
    Button {
      if let target = URL(string: url) { openURL(target) }
    } label: {
      HStack {
        Text(title)
          .foregroundStyle(SubStorePalette.ink)
        Spacer()
        Image(systemName: "arrow.up.right")
          .font(SubStoreTypography.icon(13, .semibold))
          .foregroundStyle(SubStorePalette.faint)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
