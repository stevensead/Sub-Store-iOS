import SwiftUI
import UIKit

/// 关于页面（Grouped Desk 风格，内置 GitHub Release 更新检测、应用内 IPA 下载与签名工具跳转安装）。
struct AboutView: View {
  @Environment(\.openURL) private var openURL
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications

  @State private var downloader = AppUpdateDownloader()
  @State private var installedTools: [SideloadInstallTool] = []
  @State private var shareIPAItem: DownloadedIPAItem?
  @State private var checkStatusText: String?

  var body: some View {
    Form {
      Section {
        VStack(spacing: 10) {
          Image(preferences.brandFollowsIcon ? preferences.selectedAppIcon.previewAssetName : "BrandAppIcon")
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

      if let update = appState.availableUpdate {
        updateAvailableSection(update)
      }

      Section("项目信息") {
        LabeledContent("iOS 客户端", value: "v\(version)（\(build)）")
        checkUpdateRow
        LabeledContent(
          appState.environment?.backend ?? "后端",
          value: appState.environment?.version.map { "v\($0)" } ?? "未连接"
        )
        externalLinkRow("Sub-Store iOS 源码", url: "https://github.com/stevensead/Sub-Store-iOS")
        externalLinkRow(
          "iOS 客户端发布说明",
          url: "https://github.com/stevensead/Sub-Store-iOS/releases"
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
        FormFootnoteMark {
          Text("诊断摘要不会包含后端地址、Token、私钥、资源正文或设备标识。")
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("关于 Sub-Store")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      installedTools = SideloadInstallTool.installedTools()
    }
    .onChange(of: downloader.state) { _, newState in
      if case .completed(let fileURL) = newState {
        shareIPAItem = DownloadedIPAItem(url: fileURL)
      }
    }
    .onDisappear {
      downloader.cancel()
    }
    .sheet(item: $shareIPAItem) { item in
      ActivityView(items: [item.url])
        .presentationDetents([.medium, .large])
    }
  }

  // MARK: - 新版本升级卡片

  private func updateAvailableSection(_ update: AppUpdateRelease) -> some View {
    let hasCachedIPA = downloader.cachedIPAURL(for: update) != nil

    return Section {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          StatusPill(Text(verbatim: "发现新版本 v\(update.version)"), tone: .attention)
          if let sizeText = update.formattedIPASize {
            KindTag(verbatim: sizeText)
          }
          Spacer(minLength: 4)
        }

        if !update.notes.isEmpty {
          Text(verbatim: update.notes)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }

        downloadActionBlock(for: update, hasCachedIPA: hasCachedIPA)
      }
      .padding(.vertical, 4)

      if let ipaURL = update.ipaDownloadURL {
        ForEach(installedTools) { tool in
          Button {
            if let installURL = tool.installURL(for: ipaURL) {
              openURL(installURL)
            }
          } label: {
            HStack(spacing: 10) {
              Label("在 \(tool.title) 中直接安装", systemImage: tool.systemImage)
                .labelStyle(FormTintedLabelStyle())
              Spacer()
              Image(systemName: "arrow.up.right")
                .font(SubStoreTypography.icon(13, .semibold))
                .foregroundStyle(SubStorePalette.faint)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }

        Button {
          UIPasteboard.general.string = ipaURL.absoluteString
          notifications.show(
            title: "IPA 下载链接已复制",
            kind: .success,
            channel: "about.update.copy"
          )
        } label: {
          HStack {
            Text("复制 IPA 下载链接")
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            Image(systemName: "doc.on.doc")
              .font(SubStoreTypography.icon(13, .medium))
              .foregroundStyle(SubStorePalette.faint)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }

      externalLinkRow("在浏览器查看更新说明", url: update.releaseURL.absoluteString)
    } header: {
      Text("软件更新")
    } footer: {
      FormFootnoteMark {
        Text("下载 IPA 后在系统弹出面板中选择 LCSign、轻松签、Feather 或巨魔等签名工具即可覆盖升级，本地配置不会丢失。")
      }
    }
  }

  @ViewBuilder
  private func downloadActionBlock(
    for update: AppUpdateRelease,
    hasCachedIPA: Bool
  ) -> some View {
    switch downloader.state {
    case .downloading(let progress, let writtenBytes, let expectedBytes):
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(
            verbatim: progress > 0
              ? "正在下载 IPA… \(Int((progress * 100).rounded()))%"
              : "正在连接下载服务器…"
          )
          .font(SubStoreTypography.facts)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink2)
          Spacer()
          if expectedBytes > 0 {
            Text(
              verbatim:
                "\(ByteCountFormatter.string(fromByteCount: writtenBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: expectedBytes, countStyle: .file))"
            )
            .font(SubStoreTypography.pill)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
          }
        }

        if progress > 0 {
          ProgressView(value: progress)
            .tint(SubStorePalette.control)
        } else {
          ProgressView()
            .controlSize(.small)
        }

        Button {
          downloader.cancel()
        } label: {
          Label("取消下载", systemImage: "xmark")
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }

    case .failed(let message):
      VStack(alignment: .leading, spacing: 8) {
        SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
          Text(verbatim: message)
        }
        Button {
          downloader.startDownload(for: update)
        } label: {
          Label("重新下载 IPA", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.primary(.regular, fill: true))
      }

    case .idle, .completed:
      if update.ipaDownloadURL != nil {
        Button {
          downloader.startDownload(for: update)
        } label: {
          Label(
            hasCachedIPA ? "用签名工具打开已下载的 IPA" : "下载 IPA 并跳转签名工具",
            systemImage: hasCachedIPA ? "square.and.arrow.up" : "arrow.down.circle.fill"
          )
        }
        .buttonStyle(.primary(.regular, fill: true))
        .accessibilityIdentifier("下载并升级IPA")
      } else {
        Button {
          openURL(update.releaseURL)
        } label: {
          Label("前往发布页下载更新", systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.primary(.regular, fill: true))
      }
    }
  }

  private var checkUpdateRow: some View {
    Button {
      Task { await performManualUpdateCheck() }
    } label: {
      HStack(spacing: 8) {
        Text("检查更新")
          .foregroundStyle(SubStorePalette.ink)
        Spacer()
        if appState.isCheckingUpdate {
          ProgressView()
            .controlSize(.small)
        } else if let update = appState.availableUpdate {
          StatusPill(Text(verbatim: "v\(update.version)"), tone: .attention)
        } else if let checkStatusText {
          Text(verbatim: checkStatusText)
            .font(SubStoreTypography.formValue)
            .foregroundStyle(SubStorePalette.ink3)
        } else {
          Image(systemName: "arrow.clockwise")
            .font(SubStoreTypography.icon(13, .medium))
            .foregroundStyle(SubStorePalette.faint)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(appState.isCheckingUpdate)
    .accessibilityIdentifier("手动检查更新")
  }

  private func performManualUpdateCheck() async {
    let result = await appState.checkForUpdatesManually()
    switch result {
    case .updateAvailable(let release):
      checkStatusText = nil
      notifications.show(
        title: "发现新版本 v\(release.version)",
        kind: .information,
        channel: "about.update.check"
      )
    case .upToDate:
      checkStatusText = "已是最新版本"
      notifications.show(
        title: "当前已是最新版本 v\(version)",
        kind: .success,
        channel: "about.update.check"
      )
    case .failed(let message):
      checkStatusText = "检查失败"
      notifications.show(
        title: message,
        kind: .error,
        channel: "about.update.check"
      )
    }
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

private struct DownloadedIPAItem: Identifiable {
  let id = UUID()
  let url: URL
}
