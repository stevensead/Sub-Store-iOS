import SwiftUI

/// 文件列表行视图（Flat App 无分割线风格，支持图标、类型徽标、副信息与行尾预览菊花）。
struct FileRowView: View, Equatable {
  let file: FileDefinition
  let isPreviewing: Bool
  let isSelectionMode: Bool
  let isSelected: Bool
  let showsCustomIcon: Bool
  let defaultIconColor: Bool
  let defaultIconFit: ImageFitMode

  init(
    file: FileDefinition,
    isPreviewing: Bool,
    isSelectionMode: Bool = false,
    isSelected: Bool = false,
    showsCustomIcon: Bool,
    defaultIconColor: Bool,
    defaultIconFit: ImageFitMode
  ) {
    self.file = file
    self.isPreviewing = isPreviewing
    self.isSelectionMode = isSelectionMode
    self.isSelected = isSelected
    self.showsCustomIcon = showsCustomIcon
    self.defaultIconColor = defaultIconColor
    self.defaultIconFit = defaultIconFit
  }

  var body: some View {
    HStack(spacing: 12) {
      if isSelectionMode {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .font(SubStoreTypography.icon(21, .medium))
          .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
          .frame(width: 24, height: 24)
      }

      ResourceIconView(
        urlString: showsCustomIcon ? file.icon : nil,
        name: file.displayTitle,
        isIconColor: file.isIconColor ?? defaultIconColor,
        iconFit: file.iconFit ?? defaultIconFit,
        fallbackSystemImage: file.normalizedType == .mihomo ? "slider.horizontal.3" : "doc.text",
        size: 36,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: file.displayTitle)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)

          KindTag(verbatim: file.normalizedType.title)
        }

        HStack(spacing: 6) {
          Text(verbatim: subtitleText)
            .font(SubStoreTypography.facts)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)

          if let firstTag = file.tag?.first, !firstTag.isEmpty {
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

      Spacer(minLength: 8)

      if isPreviewing {
        ProgressView()
          .controlSize(.small)
          .tint(SubStorePalette.ink2)
          .accessibilityLabel("正在加载预览")
      }
    }
    .resourceListCard()
  }

  private var subtitleText: String {
    if let remark = file.remark?.trimmingCharacters(in: .whitespacesAndNewlines),
      !remark.isEmpty
    {
      return remark
    }
    var parts: [String] = []
    if file.normalizedType == .mihomo {
      let sourceType = FileSourceType(rawValue: file.sourceType ?? "") ?? .collection
      switch sourceType {
      case .subscription:
        if let name = file.sourceName, !name.isEmpty {
          parts.append("订阅「\(name)」")
        } else {
          parts.append("单条订阅")
        }
      case .collection:
        if let name = file.sourceName, !name.isEmpty {
          parts.append("组合「\(name)」")
        } else {
          parts.append("组合订阅")
        }
      case .remote:
        parts.append("远程")
      case .local:
        parts.append("本地")
      case .none:
        parts.append("无来源")
      }
    } else {
      parts.append(file.source == "remote" ? "远程" : "本地")
      if let language = file.editorLanguage.flatMap({ EditorLanguage(rawValue: $0) }),
        language != .auto
      {
        parts.append(language.title)
      }
    }
    if file.download?.boolValue == true {
      parts.append("启用下载")
    }
    return parts.joined(separator: " · ")
  }
}
