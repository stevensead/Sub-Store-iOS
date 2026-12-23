import SwiftUI
import UIKit

/// 分享二维码弹窗（升级为 Phase 1 `FittedSheet`，白卡圆角展示高清二维码 + 脱敏/完整链接切换 + 复制与系统分享）。
struct ShareQRCodeSheet: View {
  @Environment(AppNotificationCenter.self) private var notifications

  let title: String
  let url: URL

  @State private var revealsFullURL = false
  @State private var copyFeedbackTrigger = 0

  var body: some View {
    FittedSheet(desk: true) {
      SheetHeader(
        title: Text(verbatim: title),
        note: Text(L10n.tr("扫码或在客户端粘贴公开分享链接"))
      )
    } content: {
      VStack(spacing: 14) {
        VStack(spacing: 14) {
          QRCodeImage(
            value: url.absoluteString,
            maximumDimension: 240,
            accessibilityLabel: L10n.tr("分享二维码")
          )

          VStack(spacing: 8) {
            Text(verbatim: revealsFullURL ? url.absoluteString : redactedURLString)
              .font(SubStoreTypography.code)
              .foregroundStyle(SubStorePalette.ink2)
              .multilineTextAlignment(.center)
              .textSelection(.enabled)
              .lineLimit(4)

            Button {
              withAnimation(.snappy(duration: 0.2)) {
                revealsFullURL.toggle()
              }
            } label: {
              Label(
                revealsFullURL ? L10n.tr("隐藏 Token 脱敏显示") : L10n.tr("显示完整分享链接"),
                systemImage: revealsFullURL ? "eye.slash" : "eye"
              )
            }
            .buttonStyle(.quiet(.small))
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.card)

        HStack(spacing: 10) {
          Button {
            UIPasteboard.general.string = url.absoluteString
            copyFeedbackTrigger += 1
            notifications.show(
              title: L10n.tr("分享链接已复制"),
              kind: .success,
              channel: "shares.qrcode.copy"
            )
          } label: {
            Label(L10n.tr("复制链接"), systemImage: "doc.on.doc")
          }
          .buttonStyle(.secondary(.large, fill: true))

          ShareLink(item: url, subject: Text(title)) {
            Label(L10n.tr("系统分享"), systemImage: "square.and.arrow.up")
          }
          .buttonStyle(.primary(.large, fill: true))
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 20)
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
  }

  private var redactedURLString: String {
    SensitiveDataRedactor.redact(url.absoluteString)
  }
}
