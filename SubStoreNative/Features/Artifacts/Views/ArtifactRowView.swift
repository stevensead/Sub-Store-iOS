import SwiftUI

/// 同步产物列表行视图（Flat App 风格，左侧图标、中部名称与平台/副文/Cron，右侧直控 `SoftSwitch`）。
struct ArtifactRowView: View {
  let artifact: Artifact
  let isSelectionMode: Bool
  let isSelected: Bool
  let showsCustomIcon: Bool
  let defaultIconColor: Bool
  let defaultIconFit: ImageFitMode
  let onOpen: () -> Void
  let onToggleSync: (Bool) -> Void

  init(
    artifact: Artifact,
    isSelectionMode: Bool = false,
    isSelected: Bool = false,
    showsCustomIcon: Bool,
    defaultIconColor: Bool,
    defaultIconFit: ImageFitMode,
    onOpen: @escaping () -> Void,
    onToggleSync: @escaping (Bool) -> Void
  ) {
    self.artifact = artifact
    self.isSelectionMode = isSelectionMode
    self.isSelected = isSelected
    self.showsCustomIcon = showsCustomIcon
    self.defaultIconColor = defaultIconColor
    self.defaultIconFit = defaultIconFit
    self.onOpen = onOpen
    self.onToggleSync = onToggleSync
  }

  var body: some View {
    HStack(spacing: 12) {
      Button(action: onOpen) {
        HStack(spacing: 12) {
          if isSelectionMode {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(SubStoreTypography.icon(21, .medium))
              .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
              .frame(width: 24, height: 24)
          }

          ResourceIconView(
            urlString: showsCustomIcon ? artifact.icon : nil,
            name: artifact.displayTitle,
            isIconColor: artifact.isIconColor ?? defaultIconColor,
            iconFit: artifact.iconFit ?? defaultIconFit,
            fallbackSystemImage: artifact.type?.systemImage ?? "arrow.triangle.2.circlepath",
            size: 36,
            cornerRadius: 10
          )

          VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
              Text(verbatim: artifact.displayTitle)
                .font(SubStoreTypography.rowTitle)
                .foregroundStyle(SubStorePalette.ink)
                .lineLimit(1)

              let artifactTags = orderedUniqueTags([artifact.tag ?? []])
              if !artifactTags.isEmpty {
                ResourceCardTagStrip(tags: artifactTags)
              }
            }

            HStack(spacing: 6) {
              Text(verbatim: subtitleText)
                .font(SubStoreTypography.facts)
                .monospacedDigit()
                .foregroundStyle(SubStorePalette.ink3)
                .lineLimit(1)

              if let cron = artifact.cron?.trimmingCharacters(in: .whitespacesAndNewlines),
                !cron.isEmpty
              {
                Text(verbatim: "·")
                  .font(SubStoreTypography.facts)
                  .foregroundStyle(SubStorePalette.faint)
                Label {
                  Text(verbatim: cron)
                    .font(SubStoreTypography.pill)
                    .monospacedDigit()
                } icon: {
                  Image(systemName: "clock")
                    .font(SubStoreTypography.icon(10, .semibold))
                }
                .foregroundStyle(SubStorePalette.ink3)
                .lineLimit(1)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("Artifact-\(artifact.name)")

      if !isSelectionMode {
        SoftSwitch(
          on: Binding(
            get: { artifact.sync == true },
            set: { onToggleSync($0) }
          )
        )
        .accessibilityLabel(L10n.tr("加入全部同步"))
        .accessibilityIdentifier("Artifact同步开关-\(artifact.name)")
      }
    }
    .resourceListCardSurface()
  }

  private var subtitleText: String {
    var parts: [String] = []
    if let platformTitle = artifact.platform?.title {
      parts.append(platformTitle)
    }
    if let type = artifact.type {
      let sourceName = artifact.source?.trimmingCharacters(in: .whitespacesAndNewlines)
      let displaySource = sourceName?.isEmpty == false ? sourceName! : L10n.tr("未设置")
      parts.append(L10n.tr("%@「%@」", type.title, displaySource))
    } else {
      parts.append(L10n.tr("从 Gist 恢复 · 待补全"))
    }

    if let date = artifact.lastUpdated {
      parts.append(
        date.formatted(
          Date.RelativeFormatStyle(presentation: .named).locale(AppLocalization.currentLocale)
        )
      )
    } else {
      parts.append(L10n.tr("尚未同步"))
    }
    return parts.joined(separator: " · ")
  }
}
