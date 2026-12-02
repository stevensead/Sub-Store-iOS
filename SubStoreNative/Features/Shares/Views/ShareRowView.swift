import SwiftUI

/// 分享列表行视图（Flat App 风格，展示图标、过期状态 `StatusPill`、剩余时长/次数等宽副文与多选圆点）。
struct ShareRowView: View, Equatable {
  let share: ShareRecord
  let isSelectionMode: Bool
  let isSelected: Bool
  let showsCustomIcon: Bool
  let defaultIconColor: Bool
  let defaultIconFit: ImageFitMode

  var body: some View {
    HStack(spacing: 12) {
      if isSelectionMode {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .font(SubStoreTypography.icon(21, .medium))
          .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
          .frame(width: 24, height: 24)
      }

      ResourceIconView(
        urlString: showsCustomIcon ? share.icon : nil,
        name: share.displayTitle,
        isIconColor: share.isIconColor ?? defaultIconColor,
        iconFit: share.iconFit ?? defaultIconFit,
        fallbackSystemImage: share.type.systemImage,
        size: 36,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: share.displayTitle)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)

          StatusPill(Text(verbatim: share.expirationStatus.title), tone: statusTone)
        }

        HStack(spacing: 6) {
          Text(verbatim: share.expirationSummary)
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)

          if let firstTag = share.tag?.first, !firstTag.isEmpty {
            Text(verbatim: "·")
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.faint)
            Text(verbatim: firstTag)
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
              .lineLimit(1)
          }
        }
      }

      Spacer(minLength: 4)

      if !isSelectionMode {
        Image(systemName: "chevron.right")
          .font(SubStoreTypography.icon(12, .semibold))
          .foregroundStyle(SubStorePalette.faint)
      }
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
    .padding(.vertical, 11)
    .contentShape(Rectangle())
  }

  private var statusTone: SubStoreTone {
    switch share.expirationStatus {
    case .valid: .ok
    case .expiringSoon: .warn
    case .expired: .bad
    }
  }
}
