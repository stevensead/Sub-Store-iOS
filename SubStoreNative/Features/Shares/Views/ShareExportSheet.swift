import SwiftUI
import UIKit

/// 14 客户端分享导出 `FittedSheet`（复用 Phase 2 `ExportTarget`，优先拼接 `shareBaseURL`，支持一键切换二维码）。
struct ShareExportSheet: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(\.openURL) private var openURL

  let share: ShareRecord
  let store: SharesStore
  let onEdit: () -> Void

  @State private var showsQRCode = false
  @State private var qrTarget: ExportTarget = .universal
  @State private var copyFeedbackTrigger = 0
  @State private var rawPreview: RawOutputPreview?
  @State private var loadingPreviewTarget: ExportTarget?
  @State private var isLoadingFilePreview = false

  private var downloadOptions: SubscriptionDownloadOptions {
    preferences.subscriptionDownloadOptions
  }

  private var qrURL: URL? {
    store.exportURL(
      for: share,
      target: share.type == .file ? .universal : qrTarget,
      options: downloadOptions
    )
  }

  var body: some View {
    FittedSheet(desk: true, prefersLarge: share.type != .file) {
      header
    } content: {
      VStack(alignment: .leading, spacing: 14) {
        if share.type != .file {
          optionChipsRow
        }

        if showsQRCode || share.type == .file {
          qrCodeSection
        } else {
          targetsCard
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 24)
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
    .sheet(item: $rawPreview) { preview in
      ExportRawOutputSheet(preview: preview)
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      ResourceIconView(
        urlString: preferences.showResourceIcons ? share.icon : nil,
        name: share.displayTitle,
        isIconColor: share.isIconColor ?? preferences.defaultResourceIconColor,
        iconFit: share.iconFit ?? preferences.defaultResourceIconFit,
        fallbackSystemImage: share.type.systemImage,
        size: 36,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: share.displayTitle)
          .font(SubStoreTypography.navTitle)
          .foregroundStyle(SubStorePalette.ink)
          .lineLimit(1)
        Text(verbatim: "\(share.type.title) · \(share.expirationSummary)")
          .font(SubStoreTypography.facts)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .layoutPriority(1)

      HStack(spacing: 8) {
        Button {
          onEdit()
        } label: {
          SubStoreRoundIcon(
            systemImage: "pencil",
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
        .accessibilityLabel(L10n.tr("编辑分享"))
        .accessibilityIdentifier("导出面板编辑分享")

        if share.type != .file {
          Button {
            withAnimation(.snappy(duration: 0.22)) {
              showsQRCode.toggle()
            }
          } label: {
            SubStoreRoundIcon(
              systemImage: showsQRCode ? "list.bullet" : "qrcode",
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
          .accessibilityLabel(showsQRCode ? L10n.tr("返回客户端列表") : L10n.tr("切换二维码"))
          .accessibilityIdentifier("切换分享导出二维码")
        }

        SheetCloseButton()
      }
    }
    .padding(.leading, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 10)
    .frame(minHeight: 56)
  }

  private var optionChipsRow: some View {
    @Bindable var preferences = preferences
    return ScrollView(.horizontal) {
      HStack(spacing: 8) {
        SubStoreFilterChip(
          L10n.tr("含不支持协议"),
          selected: preferences.exportIncludeUnsupportedProxy,
          desk: true
        ) {
          preferences.exportIncludeUnsupportedProxy.toggle()
        }

        SubStoreFilterChip(
          L10n.tr("格式化 YAML"),
          selected: preferences.exportPrettyYaml,
          desk: true
        ) {
          preferences.exportPrettyYaml.toggle()
        }

        SubStoreFilterChip(
          L10n.tr("不查询流量"),
          selected: preferences.exportNoFlow,
          desk: true
        ) {
          preferences.exportNoFlow.toggle()
        }
        .accessibilityIdentifier("分享导出参数-不查询流量")
      }
    }
    .scrollIndicators(.hidden)
  }

  private var targetsCard: some View {
    let targets = ExportTarget.allCases
    return VStack(spacing: 0) {
      ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
        let isFirst = index == 0
        let isLast = index == targets.count - 1
        targetRow(target)
          .background(FormCardSlice(first: isFirst, last: isLast))
          .overlay(alignment: .bottom) {
            if !isLast {
              Rectangle()
                .fill(SubStorePalette.line)
                .frame(height: SubStoreMetrics.Size.hairline)
                .padding(.leading, 58)
            }
          }
      }
    }
  }

  private func targetRow(_ target: ExportTarget) -> some View {
    HStack(spacing: 10) {
      Button {
        copyTargetURL(target)
      } label: {
        HStack(spacing: 12) {
          ExportTargetIconView(target: target)

          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: target.displayName)
              .font(SubStoreTypography.body.weight(.medium))
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)
            Text(verbatim: target.subtitle)
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
              .lineLimit(1)
          }

          Spacer(minLength: 4)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("分享导出目标-\(target.displayName)")

      // 固定右侧双槽位对齐：第 1 槽恒为原文预览，第 2 槽为一键导入或等宽占位，消除纵向错位。
      HStack(spacing: 8) {
        Button {
          Task { await openRawPreview(for: target) }
        } label: {
          Group {
            if loadingPreviewTarget == target {
              ProgressView()
                .controlSize(.small)
            } else {
              Image(systemName: "doc.text.magnifyingglass")
                .font(SubStoreTypography.icon(15, .medium))
                .foregroundStyle(SubStorePalette.ink2)
            }
          }
          .frame(width: 34, height: 34)
          .background(SubStorePalette.subtle, in: Circle())
          .frame(
            width: SubStoreMetrics.Size.minHitTarget,
            height: SubStoreMetrics.Size.minHitTarget
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-5)
        .disabled(loadingPreviewTarget != nil || isLoadingFilePreview)
        .accessibilityLabel(L10n.tr("预览 %@ 原文", target.displayName))
        .accessibilityIdentifier("分享预览原文-\(target.displayName)")

        if target.supportsAppImport {
          Button {
            openInClientApp(target)
          } label: {
            Image(systemName: "arrow.up.forward.app")
              .font(SubStoreTypography.icon(15, .medium))
              .foregroundStyle(SubStorePalette.primaryInk)
              .frame(width: 34, height: 34)
              .background(SubStorePalette.primaryBg, in: Circle())
              .frame(
                width: SubStoreMetrics.Size.minHitTarget,
                height: SubStoreMetrics.Size.minHitTarget
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(-5)
          .accessibilityLabel(L10n.tr("在 %@ 中打开", target.displayName))
        } else {
          Color.clear
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
        }
      }
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
    .padding(.vertical, 3)
  }

  private var qrCodeSection: some View {
    VStack(spacing: 14) {
      if share.type != .file {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(ExportTarget.allCases) { target in
              SubStoreFilterChip(
                verbatim: target.displayName,
                selected: qrTarget == target,
                desk: true
              ) {
                qrTarget = target
              }
            }
          }
        }
        .scrollIndicators(.hidden)
      }

      if let qrURL {
        VStack(spacing: 14) {
          QRCodeImage(
            value: qrURL.absoluteString,
            maximumDimension: 230,
            accessibilityLabel: L10n.tr("分享二维码")
          )

          Text(verbatim: qrURL.absoluteString)
            .font(SubStoreTypography.code)
            .foregroundStyle(SubStorePalette.ink2)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            .lineLimit(4)

          HStack(spacing: 10) {
            Button {
              copyURL(qrURL, label: share.type == .file ? L10n.tr("文件分享") : qrTarget.displayName)
            } label: {
              Label(L10n.tr("复制链接"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.secondary(.regular, fill: true))

            ShareLink(item: qrURL, subject: Text(share.displayTitle)) {
              Label(L10n.tr("系统分享"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.primary(.regular, fill: true))
          }

          Button {
            Task {
              await openRawPreview(for: share.type == .file ? .universal : qrTarget)
            }
          } label: {
            if isLoadingFilePreview || loadingPreviewTarget == (share.type == .file ? .universal : qrTarget) {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.small)
                Text(L10n.tr("正在拉取原文…"))
              }
            } else {
              Label(L10n.tr("预览原文"), systemImage: "doc.text.magnifyingglass")
            }
          }
          .buttonStyle(.secondary(.regular, fill: true))
          .disabled(loadingPreviewTarget != nil || isLoadingFilePreview)
          .accessibilityIdentifier("分享二维码预览原文")
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.card)
        .accessibilityIdentifier("分享导出二维码区域")
      } else {
        EmptyStateCard(
          systemImage: "exclamationmark.triangle",
          title: L10n.tr("无法生成分享链接"),
          message: store.sharePublicURLIssue ?? L10n.tr("该分享缺少有效的 Token 或后端基础地址。"),
          tone: .warn
        )
      }
    }
  }

  private func copyTargetURL(_ target: ExportTarget) {
    guard let url = store.exportURL(for: share, target: target, options: downloadOptions) else {
      notifications.show(
        title: store.sharePublicURLIssue ?? L10n.tr("无法生成分享链接"),
        kind: .error,
        channel: "shares.export"
      )
      return
    }
    copyURL(url, label: target.displayName)
  }

  private func copyURL(_ url: URL, label: String) {
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制 %@ 分享链接", label),
      kind: .success,
      channel: "shares.export"
    )
  }

  private func openInClientApp(_ target: ExportTarget) {
    guard
      let url = store.exportURL(for: share, target: target, options: downloadOptions)
    else {
      notifications.show(
        title: store.sharePublicURLIssue ?? L10n.tr("无法生成分享链接"),
        kind: .error,
        channel: "shares.export"
      )
      return
    }
    guard
      let appURL = SubscriptionDownloadURLBuilder.importAppURL(
        for: target,
        downloadURL: url,
        displayName: share.displayTitle
      )
    else { return }
    openURL(appURL)
  }

  private func openRawPreview(for target: ExportTarget) async {
    if share.type == .file {
      isLoadingFilePreview = true
    } else {
      loadingPreviewTarget = target
    }
    defer {
      isLoadingFilePreview = false
      loadingPreviewTarget = nil
    }
    do {
      let content = try await store.fetchExportPreview(
        for: share,
        target: share.type == .file ? .universal : target,
        options: downloadOptions
      )
      let title =
        share.type == .file
        ? share.displayTitle
        : "\(share.displayTitle) · \(target.displayName)"
      rawPreview = RawOutputPreview(title: title, content: content)
    } catch is CancellationError {
      return
    } catch {
      notifications.show(
        title: L10n.tr("拉取原文失败：%@", error.localizedDescription),
        kind: .error,
        channel: "shares.export"
      )
    }
  }
}
