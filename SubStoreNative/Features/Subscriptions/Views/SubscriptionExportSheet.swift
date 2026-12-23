import SwiftUI
import UIKit

/// 订阅导出面板输入载体。
struct SubscriptionExportTargetItem: Identifiable, Equatable {
  let kind: SubscriptionResourceKind
  let name: String
  let displayTitle: String
  let subtitle: String
  let iconURL: String?
  let isIconColor: Bool
  let iconFit: ImageFitMode
  let fallbackSystemImage: String

  var id: String { "\(kind.rawValue):\(name)" }
}

/// 14 客户端目标导出 `FittedSheet`（严格对齐 v2.34.6 `PreviewPanel`）。
struct SubscriptionExportSheet: View {
  @Environment(AppState.self) private var appState
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(\.openURL) private var openURL

  let item: SubscriptionExportTargetItem
  let store: SubscriptionsStore

  @State private var showsQRCode = false
  @State private var qrTarget: ExportTarget = .universal
  @State private var copyFeedbackTrigger = 0
  @State private var rawPreview: RawOutputPreview?
  @State private var loadingPreviewTarget: ExportTarget?

  private var downloadOptions: SubscriptionDownloadOptions {
    preferences.subscriptionDownloadOptions
  }

  private var qrURL: URL? {
    store.downloadURL(
      kind: item.kind,
      name: item.name,
      target: qrTarget,
      options: downloadOptions,
      silentError: true
    )
  }

  var body: some View {
    FittedSheet(desk: true, prefersLarge: true) {
      header
    } content: {
      VStack(alignment: .leading, spacing: 14) {
        optionChipsRow

        if showsQRCode {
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
        urlString: item.iconURL,
        name: item.displayTitle,
        isIconColor: item.isIconColor,
        iconFit: item.iconFit,
        fallbackSystemImage: item.fallbackSystemImage,
        size: 36,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: item.displayTitle)
          .font(SubStoreTypography.navTitle)
          .foregroundStyle(SubStorePalette.ink)
          .lineLimit(1)
        Text(verbatim: item.subtitle)
          .font(SubStoreTypography.facts)
          .foregroundStyle(SubStorePalette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .layoutPriority(1)

      HStack(spacing: 8) {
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
        .accessibilityIdentifier("切换导出二维码")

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
        .accessibilityIdentifier("导出参数-含不支持协议")

        SubStoreFilterChip(
          L10n.tr("格式化 YAML"),
          selected: preferences.exportPrettyYaml,
          desk: true
        ) {
          preferences.exportPrettyYaml.toggle()
        }
        .accessibilityIdentifier("导出参数-格式化YAML")

        SubStoreFilterChip(
          L10n.tr("不查询流量"),
          selected: preferences.exportNoFlow,
          desk: true
        ) {
          preferences.exportNoFlow.toggle()
        }
        .accessibilityIdentifier("导出参数-不查询流量")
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
      .accessibilityIdentifier("导出目标-\(target.displayName)")

      // 固定右侧双槽位对齐：第 1 槽恒为原文预览，第 2 槽为一键导入或等宽占位，消除纵向 Z 字错位。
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
        .disabled(loadingPreviewTarget != nil)
        .accessibilityLabel(L10n.tr("预览 %@ 原文", target.displayName))
        .accessibilityIdentifier("预览原文-\(target.displayName)")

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
          .accessibilityLabel(L10n.tr("一键导入到 %@", target.displayName))
          .accessibilityIdentifier("一键导入-\(target.displayName)")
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
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(ExportTarget.allCases) { target in
            SubStoreFilterChip(
              Text(verbatim: target.displayName),
              selected: qrTarget == target,
              desk: true
            ) {
              qrTarget = target
            }
          }
        }
      }
      .scrollIndicators(.hidden)

      VStack(spacing: 12) {
        if let qrURL {
          QRCodeImage(
            value: qrURL.absoluteString,
            maximumDimension: 210,
            accessibilityLabel: L10n.tr("%@ %@ 订阅二维码", item.displayTitle, qrTarget.displayName)
          )

          Text(verbatim: qrURL.absoluteString)
            .font(SubStoreTypography.code)
            .foregroundStyle(SubStorePalette.ink2)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity)
            .subStoreCodeSurface(
              in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.regularTile, style: .continuous),
              showsBorder: false
            )

          HStack(spacing: 10) {
            Button {
              copyTargetURL(qrTarget)
            } label: {
              Label(L10n.tr("复制链接"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.primary(.regular, fill: true))

            ShareLink(item: qrURL) {
              Label(L10n.tr("系统分享"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.secondary(.regular, fill: true))
          }
        } else {
          EmptyStateCard(
            systemImage: "qrcode",
            title: L10n.tr("无法生成链接"),
            message: L10n.tr("尚未连接到可用的后端地址。")
          )
        }
      }
      .frame(maxWidth: .infinity)
      .subStoreCard(padding: 16)
    }
    .accessibilityIdentifier("导出二维码区域")
  }

  private func copyTargetURL(_ target: ExportTarget) {
    guard
      let url = store.downloadURL(
        kind: item.kind,
        name: item.name,
        target: target,
        options: downloadOptions,
        silentError: true
      )
    else {
      notifications.show(title: L10n.tr("尚未连接后端，无法生成链接"), kind: .error, channel: "subscriptions.export")
      return
    }
    UIPasteboard.general.string = url.absoluteString
    copyFeedbackTrigger += 1
    let supportsShare = appState.environment?.supportsShare != false
    notifications.show(
      title: L10n.tr("已复制 %@ 订阅链接", target.displayName),
      content: supportsShare
        ? L10n.tr("使用分享/同步功能可不泄露路径")
        : L10n.tr("使用同步功能可不泄露路径"),
      kind: .success,
      channel: "subscriptions.export"
    )
  }

  private func openInClientApp(_ target: ExportTarget) {
    guard
      let downloadURL = store.downloadURL(
        kind: item.kind,
        name: item.name,
        target: target,
        options: downloadOptions,
        silentError: true
      ),
      let appURL = SubscriptionDownloadURLBuilder.importAppURL(
        for: target,
        downloadURL: downloadURL,
        displayName: item.displayTitle
      )
    else {
      notifications.show(title: L10n.tr("无法生成导入链接"), kind: .error, channel: "subscriptions.export")
      return
    }

    openURL(appURL) { accepted in
      if !accepted {
        UIPasteboard.general.string = downloadURL.absoluteString
        copyFeedbackTrigger += 1
        notifications.show(
          title: L10n.tr("未检测到 %@，已为您复制链接", target.displayName),
          kind: .warning,
          channel: "subscriptions.export"
        )
      }
    }
  }

  private func openRawPreview(for target: ExportTarget) async {
    loadingPreviewTarget = target
    defer { loadingPreviewTarget = nil }
    do {
      let content = try await store.fetchDownloadPreview(
        kind: item.kind,
        name: item.name,
        target: target,
        options: downloadOptions
      )
      rawPreview = RawOutputPreview(
        title: "\(item.displayTitle) · \(target.displayName)",
        content: content
      )
    } catch is CancellationError {
      return
    } catch {
      notifications.show(
        title: L10n.tr("拉取原文失败：%@", error.localizedDescription),
        kind: .error,
        channel: "subscriptions.export"
      )
    }
  }
}

struct RawOutputPreview: Identifiable {
  let id = UUID()
  let title: String
  let content: String
}

/// 导出原文只读预览弹窗：接入 `SubStoreCodeView`（自动词法高亮 + 动态行号 + 搜索定位 + 换行切换）。
struct ExportRawOutputSheet: View {
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(\.dismiss) private var dismiss
  let preview: RawOutputPreview

  @State private var searchText = ""
  @State private var wrapsLines = true

  private var detectedLanguage: SubStoreCodeLanguage {
    SubStoreCodeLanguage.detect(content: preview.content, filenameHint: preview.title)
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          SubStoreSearchField(L10n.tr("搜索导出原文"), text: $searchText, desk: true)

          Button {
            wrapsLines.toggle()
          } label: {
            Image(systemName: wrapsLines ? "text.word.spacing" : "arrow.left.and.right.text.vertical")
              .font(SubStoreTypography.icon(15, .medium))
              .foregroundStyle(SubStorePalette.ink2)
              .frame(width: 38, height: 38)
              .subStoreCardMaterial(
                in: RoundedRectangle(cornerRadius: 10, style: .continuous),
                solidFill: SubStorePalette.selected,
                allowsNativeGlass: true,
                interactive: true
              )
          }
          .buttonStyle(.plain)
          .accessibilityLabel(wrapsLines ? L10n.tr("切换为横向滚动") : L10n.tr("切换为自动换行"))
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.vertical, 10)

        SubStoreCodeView(
          text: preview.content,
          language: detectedLanguage,
          searchQuery: searchText,
          wrapsLines: wrapsLines
        )
      }
      .deskGround()
      .navigationTitle(preview.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("关闭")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.tr("复制全文"), systemImage: "doc.on.doc") {
            UIPasteboard.general.string = preview.content
            notifications.show(title: L10n.tr("已复制导出原文"), kind: .success, channel: "subscriptions.export")
          }
        }
      }
      .overlay(alignment: .bottom) {
        SubStoreToastHost(bottomPadding: 18)
      }
    }
    .subStoreSheet(desk: true)
  }
}
