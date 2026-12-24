import SwiftUI
import UIKit

/// 关于页面（Grouped Desk 风格，内置 GitHub Release 更新检测、应用内 IPA 下载与签名工具跳转安装）。
struct AboutView: View {
  @Environment(\.openURL) private var openURL
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(AppTabStores.self) private var tabStores

  @State private var downloader = AppUpdateDownloader()
  @State private var installedTools: [SideloadInstallTool] = []
  @State private var shareIPAItem: DownloadedIPAItem?
  @State private var checkStatusText: String?
  @State private var showsWhatsNewSheet = false

  var body: some View {
    Form {
      Section {
        VStack(spacing: 10) {
          Image(
            preferences.brandFollowsIcon
              ? preferences.selectedAppIcon.previewAssetName : "BrandAppIcon"
          )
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

          Text(verbatim: L10n.tr("版本 %@（%@）", version, build))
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

      Section(L10n.tr("项目信息")) {
        LabeledContent(L10n.tr("iOS 客户端"), value: "v\(version)（\(build)）")
        whatsNewRow
        checkUpdateRow
        githubTokenRow
        LabeledContent(
          appState.environment?.backend ?? L10n.tr("后端"),
          value: appState.environment?.version.map { "v\($0)" } ?? L10n.tr("未连接")
        )
        externalLinkRow(
          L10n.tr("Sub-Store iOS 源码"), url: "https://github.com/stevensead/Sub-Store-iOS")
        externalLinkRow(
          L10n.tr("iOS 客户端发布说明"),
          url: "https://github.com/stevensead/Sub-Store-iOS/releases"
        )
        externalLinkRow(
          L10n.tr("Sub-Store 后端源码"), url: "https://github.com/sub-store-org/Sub-Store")
        externalLinkRow(
          L10n.tr("后端发布说明"),
          url: "https://github.com/sub-store-org/Sub-Store/releases"
        )
        externalLinkRow(
          L10n.tr("Sub-Store 前端源码"),
          url: "https://github.com/sub-store-org/Sub-Store-Front-End"
        )
        externalLinkRow(
          L10n.tr("前端发布说明"),
          url: "https://github.com/sub-store-org/Sub-Store-Front-End/releases"
        )
      }

      Section(L10n.tr("社区与文档")) {
        externalLinkRow(L10n.tr("开发团队"), url: "https://github.com/sub-store-org")
        externalLinkRow(L10n.tr("项目 Wiki"), url: "https://github.com/sub-store-org/Sub-Store/wiki")
        externalLinkRow(L10n.tr("Telegram 社区"), url: "https://telegram.me/cool_scripts")
        externalLinkRow(L10n.tr("脚本教程"), url: "https://telegram.me/zhetengsha/214")
      }

      Section(L10n.tr("许可与架构")) {
        LabeledContent(L10n.tr("技术栈"), value: L10n.tr("原生 SwiftUI · Swift 6.0"))
        LabeledContent(L10n.tr("第三方运行时依赖"), value: L10n.tr("无"))
        Text(L10n.tr("Sub-Store 各上游项目的版权与许可归其作者所有。"))
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
      }

      Section {
        LabeledContent(L10n.tr("行为跟踪"), value: L10n.tr("无"))
        LabeledContent(L10n.tr("第三方分析／崩溃 SDK"), value: L10n.tr("无"))
        ShareLink(item: AppDiagnostics.report(appState: appState)) {
          Label(L10n.tr("分享脱敏诊断摘要"), systemImage: "stethoscope")
        }
      } header: {
        Text(L10n.tr("隐私与诊断"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("诊断摘要不会包含后端地址、Token、私钥、资源正文或设备标识。"))
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("关于 Sub-Store"))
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
    .sheet(isPresented: $showsWhatsNewSheet) {
      AppWhatsNewSheetView(
        release: AppWhatsNewCatalog.resolvedRelease(for: version),
        onAcknowledge: {}
      )
      .environment(preferences)
      .environment(\.locale, preferences.effectiveLocale)
    }
  }

  // MARK: - 新版本升级卡片

  private func updateAvailableSection(_ update: AppUpdateRelease) -> some View {
    let hasCachedIPA = downloader.cachedIPAURL(for: update) != nil

    return Section {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          StatusPill(Text(verbatim: L10n.tr("发现新版本 v%@", update.version)), tone: .attention)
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

      Button {
        appState.presentUpdateAvailableSheet()
      } label: {
        HStack(spacing: 10) {
          Label(L10n.tr("查看更新详情"), systemImage: "sparkles")
            .labelStyle(FormTintedLabelStyle())
          Spacer()
          Image(systemName: "chevron.right")
            .font(SubStoreTypography.icon(13, .semibold))
            .foregroundStyle(SubStorePalette.faint)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("查看更新详情按钮")

      if let ipaURL = update.ipaDownloadURL {
        ForEach(installedTools) { tool in
          Button {
            if let installURL = tool.installURL(for: ipaURL) {
              openURL(installURL)
            }
          } label: {
            HStack(spacing: 10) {
              Label(L10n.tr("在 %@ 中直接安装", tool.title), systemImage: tool.systemImage)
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
            title: L10n.tr("IPA 下载链接已复制"),
            kind: .success,
            channel: "about.update.copy"
          )
        } label: {
          HStack {
            Text(L10n.tr("复制 IPA 下载链接"))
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

      externalLinkRow(L10n.tr("在浏览器查看更新说明"), url: update.releaseURL.absoluteString)
    } header: {
      Text(L10n.tr("软件更新"))
    } footer: {
      FormFootnoteMark {
        Text(L10n.tr("下载 IPA 后在系统弹出面板中选择 LCSign、轻松签、Feather 或巨魔等签名工具即可覆盖升级，本地配置不会丢失。"))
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
              ? L10n.tr("正在下载 IPA… %lld%%", Int64(Int((progress * 100).rounded())))
              : L10n.tr("正在连接下载服务器…")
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
          Label(L10n.tr("取消下载"), systemImage: "xmark")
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
          Label(L10n.tr("重新下载 IPA"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(.primary(.regular, fill: true))
      }

    case .idle, .completed:
      if update.ipaDownloadURL != nil {
        Button {
          downloader.startDownload(for: update)
        } label: {
          Label(
            hasCachedIPA ? L10n.tr("用签名工具打开已下载的 IPA") : L10n.tr("下载 IPA 并跳转签名工具"),
            systemImage: hasCachedIPA ? "square.and.arrow.up" : "arrow.down.circle.fill"
          )
        }
        .buttonStyle(.primary(.regular, fill: true))
        .accessibilityIdentifier("下载并升级IPA")
      } else {
        Button {
          openURL(update.releaseURL)
        } label: {
          Label(L10n.tr("前往发布页下载更新"), systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.primary(.regular, fill: true))
      }
    }
  }

  private var whatsNewRow: some View {
    Button {
      showsWhatsNewSheet = true
    } label: {
      HStack(spacing: 8) {
        Text(L10n.tr("本版本新功能"))
          .foregroundStyle(SubStorePalette.ink)
        Spacer()
        Image(systemName: "sparkles")
          .font(SubStoreTypography.icon(13, .medium))
          .foregroundStyle(SubStorePalette.primaryInk)
        Image(systemName: "chevron.right")
          .font(SubStoreTypography.icon(12, .semibold))
          .foregroundStyle(SubStorePalette.faint)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("本版本新功能入口")
  }

  private var checkUpdateRow: some View {
    Button {
      Task { await performManualUpdateCheck() }
    } label: {
      HStack(spacing: 8) {
        Text(L10n.tr("检查更新"))
          .foregroundStyle(SubStorePalette.ink)
        Spacer()
        if appState.isCheckingUpdate {
          ProgressView()
            .controlSize(.small)
        } else if let update = appState.availableUpdate {
          StatusPill(Text(verbatim: "v\(update.version)"), tone: .attention)
        } else if appState.lastUpdateFailure?.isRateLimited == true {
          StatusPill(L10n.tr("访问受限"), tone: .warn)
        } else if appState.lastUpdateFailure?.isInvalidToken == true {
          StatusPill(L10n.tr("令牌无效"), tone: .bad)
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

  private var githubTokenRow: some View {
    let _ = appState.currentProfile?.id
    let _ = tabStores.settings.loadState
    let _ = tabStores.settings.writeState

    return NavigationLink {
      AppGitHubTokenSettingsView(
        onDidUpdateTokenConfiguration: {
          if appState.lastUpdateFailure?.isActionableAuthOrRateLimit == true {
            Task { await performManualUpdateCheck() }
          }
        }
      )
      .toolbarVisibility(.hidden, for: .tabBar)
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(L10n.tr("GitHub 令牌"))
            .foregroundStyle(SubStorePalette.ink)
          Text(verbatim: appState.updateService.tokenStatusSummary)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(2)
        }
        Spacer(minLength: 4)
      }
      .padding(.vertical, 2)
    }
    .accessibilityIdentifier("GitHub令牌设置入口")
  }

  private func performManualUpdateCheck() async {
    let result = await appState.checkForUpdatesManually()
    switch result {
    case .updateAvailable:
      checkStatusText = nil
    case .upToDate:
      checkStatusText = L10n.tr("已是最新版本")
      notifications.show(
        title: L10n.tr("当前已是最新版本 v%@", version),
        kind: .success,
        channel: "about.update.check"
      )
    case .failed(let message):
      if appState.lastUpdateFailure?.isRateLimited == true {
        checkStatusText = L10n.tr("访问受限")
      } else if appState.lastUpdateFailure?.isInvalidToken == true {
        checkStatusText = L10n.tr("令牌无效")
      } else {
        checkStatusText = L10n.tr("检查失败")
        notifications.show(
          title: message,
          kind: .error,
          channel: "about.update.check"
        )
      }
    }
  }

  private var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
  }

  private var build: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
  }

  private func externalLinkRow(_ title: String, url: String) -> some View {
    Button {
      if let target = URL(string: url) { openURL(target) }
    } label: {
      HStack {
        Text(verbatim: title)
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
