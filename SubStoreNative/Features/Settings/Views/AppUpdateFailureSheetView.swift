import SwiftUI

/// 手动检查更新遇到 GitHub API 限流（403/429）或令牌无效（401）时的原生提示弹窗：
/// - 完整说明限流原因、配额重置时间与提额方式；
/// - 提供「配置 GitHub 令牌」「重试」「前往 GitHub Releases」一键快捷操作。
struct AppUpdateFailureSheetView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications

  let onConfigureToken: @MainActor () -> Void

  @State private var measuredHeight: CGFloat = 320

  private var detail: AppUpdateFailureDetail? {
    appState.lastUpdateFailure ?? appState.updateService.lastFailureDetail
  }

  private var isRateLimited: Bool {
    detail?.isRateLimited == true
  }

  private var isInvalidToken: Bool {
    detail?.isInvalidToken == true
  }

  private var tone: SubStoreTone {
    isRateLimited ? .warn : .bad
  }

  private var headingIcon: String {
    if isRateLimited {
      return "hourglass.bottomhalf.filled"
    }
    if isInvalidToken {
      return "key.slash.fill"
    }
    return "exclamationmark.triangle.fill"
  }

  private var headingTitle: String {
    if isRateLimited {
      return L10n.tr("GitHub API 访问频率受限")
    }
    if isInvalidToken {
      return L10n.tr("GitHub 令牌无效或已过期")
    }
    return L10n.tr("检查更新失败")
  }

  private var statusTagText: String {
    if isRateLimited {
      return L10n.tr("访问受限")
    }
    if isInvalidToken {
      return L10n.tr("令牌无效")
    }
    return L10n.tr("检查失败")
  }

  private var detailedMessage: String {
    detail?.detailedMessage(tokenSource: appState.updateService.githubTokenSource)
      ?? L10n.tr("检查更新失败，请稍后重试或前往 GitHub Releases 查看。")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      headingRow
      messageCard
      actionButtons
    }
    .padding(.horizontal, 18)
    .padding(.top, 22)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self, of: \.size.height) { newHeight in
      guard newHeight > 1 else { return }
      measuredHeight = newHeight
    }
    .presentationDetents([.height(max(measuredHeight, 260))])
    .subStoreSheet(desk: false)
    .accessibilityIdentifier("更新检查限流失败弹窗")
  }

  private var headingRow: some View {
    HStack(spacing: 11) {
      ZStack {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(tone.tint)
          .frame(width: 38, height: 38)
        Image(systemName: headingIcon)
          .font(SubStoreTypography.icon(17, .semibold))
          .foregroundStyle(tone.ink)
      }

      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: headingTitle)
          .font(SubStoreTypography.navTitle)
          .foregroundStyle(SubStorePalette.ink)
          .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: 6) {
          StatusPill(statusTagText, tone: tone)
          Text(verbatim: appState.updateService.tokenStatusSummary)
            .font(SubStoreTypography.pill)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
        }
      }

      Spacer(minLength: 0)
    }
  }

  private var messageCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      SubStoreBanner(tone: tone, systemImage: headingIcon) {
        Text(verbatim: detailedMessage)
          .fixedSize(horizontal: false, vertical: true)
      }

      if isRateLimited, let rate = appState.updateService.lastRateLimit {
        HStack(spacing: 8) {
          StatusPill(
            L10n.tr("剩余 %lld / %lld", Int64(rate.remaining), Int64(rate.limit)),
            tone: rate.remaining == 0 ? .bad : .warn
          )
          if let resetAt = rate.resetAt {
            Text(
              verbatim: L10n.tr(
                "配额重置时间：%@",
                AppUpdateService.formattedResetTime(resetAt)
              )
            )
            .font(SubStoreTypography.pill)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
          }
          Spacer(minLength: 0)
        }
      }
    }
  }

  private var actionButtons: some View {
    VStack(spacing: 10) {
      Button {
        onConfigureToken()
      } label: {
        Label(L10n.tr("配置 GitHub 令牌"), systemImage: "key.horizontal.fill")
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(appState.isCheckingUpdate)
      .accessibilityIdentifier("限流弹窗配置GitHub令牌按钮")

      HStack(spacing: 10) {
        Button {
          Task { await retryCheck() }
        } label: {
          if appState.isCheckingUpdate {
            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.small)
              Text(L10n.tr("检查中…"))
            }
          } else {
            Label(L10n.tr("重试"), systemImage: "arrow.clockwise")
          }
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .disabled(appState.isCheckingUpdate)
        .accessibilityIdentifier("限流弹窗重试按钮")

        Button {
          openURL(AppUpdateService.releasesPageURL)
        } label: {
          Label(L10n.tr("前往 GitHub Releases"), systemImage: "arrow.up.right")
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .accessibilityIdentifier("限流弹窗前往Releases按钮")
      }

      Button(L10n.tr("关闭")) {
        dismiss()
      }
      .buttonStyle(.quiet(.regular, fill: true))
      .disabled(appState.isCheckingUpdate)
    }
    .padding(.top, 2)
  }

  private func retryCheck() async {
    let result = await appState.checkForUpdatesManually(
      presentFailureSheetIfActionable: false
    )
    switch result {
    case .updateAvailable(let release):
      dismiss()
      notifications.show(
        title: L10n.tr("发现新版本 v%@", release.version),
        kind: .information,
        channel: "about.update.check"
      )
    case .upToDate(let currentVersion):
      dismiss()
      notifications.show(
        title: L10n.tr("当前已是最新版本 v%@", currentVersion),
        kind: .success,
        channel: "about.update.check"
      )
    case .failed(let message):
      if appState.lastUpdateFailure?.isActionableAuthOrRateLimit != true {
        dismiss()
        notifications.show(
          title: message,
          kind: .error,
          channel: "about.update.check"
        )
      }
    }
  }
}
