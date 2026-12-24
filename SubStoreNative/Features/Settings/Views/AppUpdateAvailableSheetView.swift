import SwiftUI
import UIKit

/// 发现新版本更新弹窗（Apple 原生 What's New + Coop 精致风格，适配深浅双色与 15 套主题色）。
struct AppUpdateAvailableSheetView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.colorScheme) private var colorScheme
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications

  let release: AppUpdateRelease
  let currentVersion: String
  let onLater: @MainActor () -> Void

  @State private var downloader = AppUpdateDownloader()
  @State private var installedTools: [SideloadInstallTool] = []
  @State private var shareIPAItem: UpdateSheetDownloadedIPAItem?

  private var parsedSections: [ReleaseNotesSection] {
    ReleaseNotesSectionParser.parse(release.notes)
  }

  private var accentInk: Color {
    SubStorePalette.primaryInk
  }

  private var accentButtonFill: Color {
    SubStorePalette.solidChipBackground(for: colorScheme, palette: preferences.themePalette)
  }

  private var accentButtonInk: Color {
    SubStorePalette.onSolidChipInk(for: colorScheme, palette: preferences.themePalette)
  }

  private var bulletDotColor: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: preferences.themePalette)
  }

  private var hasCachedIPA: Bool {
    downloader.cachedIPAURL(for: release) != nil
  }

  var body: some View {
    let _ = preferences.themeRevision

    VStack(spacing: 0) {
      topHeader
        .padding(.top, 32)
        .padding(.bottom, 18)
        .padding(.horizontal, 24)

      releaseNotesScrollArea

      bottomActionsArea
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .subStoreSheet(desk: false)
    .onAppear {
      installedTools = SideloadInstallTool.installedTools()
    }
    .onChange(of: downloader.state) { _, newState in
      if case .completed(let fileURL) = newState {
        shareIPAItem = UpdateSheetDownloadedIPAItem(url: fileURL)
      }
    }
    .onDisappear {
      downloader.cancel()
    }
    .sheet(item: $shareIPAItem) { item in
      ActivityView(items: [item.url])
        .presentationDetents([.medium, .large])
    }
    .accessibilityIdentifier("发现新版本弹窗")
  }

  // MARK: - 顶部居中区域（72×72 图标 + 大标题 + 版本胶囊对比）

  private var topHeader: some View {
    VStack(spacing: 14) {
      Image(
        preferences.brandFollowsIcon
          ? preferences.selectedAppIcon.previewAssetName : "BrandAppIcon"
      )
      .renderingMode(.original)
      .resizable()
      .scaledToFit()
      .frame(width: 72, height: 72)
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
      }
      .shadow(color: SubStorePalette.raiseContactShadow, radius: 10, x: 0, y: 4)

      Text(L10n.tr("发现新版本"))
        .font(SubStoreTypography.scaled(26, .bold, relativeTo: .title))
        .foregroundStyle(SubStorePalette.ink)
        .multilineTextAlignment(.center)
        .accessibilityAddTraits(.isHeader)

      versionComparisonRow
    }
    .frame(maxWidth: .infinity)
  }

  private var versionComparisonRow: some View {
    HStack(spacing: 8) {
      Text(verbatim: SemanticVersionComparator.normalizedVersion(from: currentVersion))
        .font(SubStoreTypography.scaled(13.5, .semibold, relativeTo: .footnote))
        .monospacedDigit()
        .foregroundStyle(SubStorePalette.ink2)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(SubStorePalette.subtle, in: Capsule())

      Image(systemName: "chevron.right")
        .font(SubStoreTypography.icon(11, .bold))
        .foregroundStyle(SubStorePalette.faint)

      Text(verbatim: SemanticVersionComparator.normalizedVersion(from: release.version))
        .font(SubStoreTypography.scaled(13.5, .semibold, relativeTo: .footnote))
        .monospacedDigit()
        .foregroundStyle(accentInk)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(SubStorePalette.primaryBg, in: Capsule())
        .overlay {
          Capsule()
            .strokeBorder(
              SubStorePalette.primaryBorder,
              lineWidth: SubStoreMetrics.Size.hairline
            )
        }
    }
    .accessibilityElement(children: .combine)
  }

  // MARK: - 中间可滚动更新内容区（带底部渐隐遮罩）

  private var releaseNotesScrollArea: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: 20) {
        if parsedSections.isEmpty {
          emptyNotesPlaceholder
        } else {
          ForEach(parsedSections) { section in
            releaseNotesSectionView(section)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 6)
      .padding(.bottom, 30)
    }
    .scrollBounceBehavior(.basedOnSize)
    .mask(
      VStack(spacing: 0) {
        Color.black
        LinearGradient(
          colors: [.black, .clear],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 28)
      }
    )
  }

  private func releaseNotesSectionView(_ section: ReleaseNotesSection) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      if let title = section.title, !title.isEmpty {
        Text(verbatim: title)
          .font(SubStoreTypography.scaled(14, .semibold, relativeTo: .subheadline))
          .foregroundStyle(accentInk)
          .fixedSize(horizontal: false, vertical: true)
      }

      VStack(alignment: .leading, spacing: 10) {
        ForEach(section.items) { item in
          releaseNotesItemRow(item)
        }
      }
    }
  }

  private func releaseNotesItemRow(_ item: ReleaseNotesItem) -> some View {
    let attributed = ReleaseNotesSectionParser.attributedString(
      from: item.text,
      bodyFont: SubStoreTypography.scaled(15, .regular, relativeTo: .callout),
      boldFont: SubStoreTypography.scaled(15, .semibold, relativeTo: .callout),
      codeFont: SubStoreTypography.mono(13.5, relativeTo: .footnote),
      bodyColor: SubStorePalette.ink2,
      boldColor: SubStorePalette.ink,
      codeColor: SubStorePalette.ink,
      codeBackground: SubStorePalette.subtle
    )

    return HStack(alignment: .top, spacing: 10) {
      if item.isBullet {
        Circle()
          .fill(bulletDotColor)
          .frame(width: 6, height: 6)
          .padding(.top, 7.5)
      }

      Text(attributed)
        .lineSpacing(3.5)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var emptyNotesPlaceholder: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(L10n.tr("此版本包含体验优化与问题修复，可前往 GitHub 查看完整发布说明。"))
        .font(SubStoreTypography.scaled(15, .regular, relativeTo: .callout))
        .foregroundStyle(SubStorePalette.ink2)
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 8)
  }

  // MARK: - 底部固定操作区

  private var bottomActionsArea: some View {
    VStack(spacing: 10) {
      if release.ipaDownloadURL != nil {
        ipaPrimaryActionArea
        secondaryOptionsRow
      } else {
        capsulePrimaryButton(
          title: L10n.tr("前往 GitHub 更新"),
          systemImage: "arrow.up.forward.square"
        ) {
          openURL(release.releaseURL)
        }
        .accessibilityIdentifier("发现新版本前往GitHub更新按钮")
      }

      Button {
        onLater()
        dismiss()
      } label: {
        Text(L10n.tr("稍后"))
          .font(SubStoreTypography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(SubStorePalette.ink3)
          .frame(minWidth: 88, minHeight: SubStoreMetrics.Size.minHitTarget)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("发现新版本稍后按钮")
    }
  }

  @ViewBuilder
  private var ipaPrimaryActionArea: some View {
    switch downloader.state {
    case .downloading(let progress, let writtenBytes, let expectedBytes):
      downloadingProgressCapsule(
        progress: progress,
        writtenBytes: writtenBytes,
        expectedBytes: expectedBytes
      )

    case .failed(let message):
      VStack(spacing: 10) {
        SubStoreBanner(tone: .bad, systemImage: "exclamationmark.triangle.fill") {
          Text(verbatim: message)
        }
        capsulePrimaryButton(
          title: L10n.tr("重新下载 IPA"),
          systemImage: "arrow.clockwise"
        ) {
          downloader.startDownload(for: release)
        }
        .accessibilityIdentifier("发现新版本下载IPA按钮")
      }

    case .idle, .completed:
      capsulePrimaryButton(
        title: hasCachedIPA ? L10n.tr("打开已下载的 IPA 安装") : L10n.tr("下载 IPA 安装"),
        systemImage: hasCachedIPA ? "square.and.arrow.up" : "arrow.down.circle.fill",
        trailingBadge: hasCachedIPA ? nil : release.formattedIPASize
      ) {
        downloader.startDownload(for: release)
      }
      .accessibilityIdentifier("发现新版本下载IPA按钮")
    }
  }

  private func downloadingProgressCapsule(
    progress: Double,
    writtenBytes: Int64,
    expectedBytes: Int64
  ) -> some View {
    let percent = Int((progress * 100).rounded())
    return VStack(spacing: 8) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(
              verbatim: progress > 0
                ? L10n.tr("正在下载 IPA… %lld%%", Int64(percent))
                : L10n.tr("正在连接下载服务器…")
            )
            .font(SubStoreTypography.scaled(14, .semibold, relativeTo: .subheadline))
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink)

            Spacer(minLength: 4)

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
              .tint(bulletDotColor)
          } else {
            ProgressView()
              .controlSize(.small)
          }
        }

        Button {
          downloader.cancel()
        } label: {
          Image(systemName: "xmark")
            .font(SubStoreTypography.icon(13, .semibold))
            .foregroundStyle(SubStorePalette.ink2)
            .frame(width: 32, height: 32)
            .background(SubStorePalette.subtle, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("取消下载"))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .frame(minHeight: 52)
      .background(
        SubStorePalette.subtle.opacity(0.65),
        in: RoundedRectangle(cornerRadius: 26, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
          .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
      }
    }
  }

  private var secondaryOptionsRow: some View {
    HStack(spacing: 10) {
      if let ipaURL = release.ipaDownloadURL, !installedTools.isEmpty {
        Menu {
          ForEach(installedTools) { tool in
            Button {
              if let installURL = tool.installURL(for: ipaURL) {
                openURL(installURL)
              }
            } label: {
              Label(L10n.tr("在 %@ 中直接安装", tool.title), systemImage: tool.systemImage)
            }
          }

          Divider()

          Button {
            UIPasteboard.general.string = ipaURL.absoluteString
            notifications.show(
              title: L10n.tr("IPA 下载链接已复制"),
              kind: .success,
              channel: "about.update.copy"
            )
          } label: {
            Label(L10n.tr("复制 IPA 下载链接"), systemImage: "doc.on.doc")
          }
        } label: {
          Label(L10n.tr("其他安装方式"), systemImage: "ellipsis.circle")
            .font(SubStoreTypography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(SubStorePalette.ink2)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(SubStorePalette.subtle, in: Capsule())
        }
        .buttonStyle(.plain)
      }

      Button {
        openURL(release.releaseURL)
      } label: {
        Label(L10n.tr("前往 GitHub 更新"), systemImage: "arrow.up.forward.square")
          .font(SubStoreTypography.scaled(14, .medium, relativeTo: .subheadline))
          .foregroundStyle(SubStorePalette.ink2)
          .frame(maxWidth: .infinity, minHeight: 42)
          .background(SubStorePalette.subtle, in: Capsule())
      }
      .buttonStyle(PressScaleButtonStyle(scale: 0.98))
      .accessibilityIdentifier("发现新版本前往GitHub更新按钮")
    }
  }

  private func capsulePrimaryButton(
    title: String,
    systemImage: String,
    trailingBadge: String? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 7) {
        Image(systemName: systemImage)
          .font(SubStoreTypography.icon(16, .semibold))
        Text(verbatim: title)
          .font(SubStoreTypography.scaled(16, .semibold, relativeTo: .callout))
        if let trailingBadge, !trailingBadge.isEmpty {
          Text(verbatim: "· \(trailingBadge)")
            .font(SubStoreTypography.scaled(13.5, .medium, relativeTo: .footnote))
            .monospacedDigit()
            .opacity(0.86)
        }
      }
      .foregroundStyle(accentButtonInk)
      .frame(maxWidth: .infinity, minHeight: 52)
      .padding(.horizontal, 18)
      .background(accentButtonFill, in: Capsule())
    }
    .buttonStyle(PressScaleButtonStyle(scale: 0.98))
  }
}

private struct UpdateSheetDownloadedIPAItem: Identifiable {
  let id = UUID()
  let url: URL
}
