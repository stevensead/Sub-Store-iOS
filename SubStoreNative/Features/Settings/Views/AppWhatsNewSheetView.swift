import SwiftUI

/// 更新到新版本首次打开的 What's New 弹窗（经典 Apple 原生风格，适配深浅双色与 15 套主题色）。
struct AppWhatsNewSheetView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @Environment(AppPreferences.self) private var preferences

  let release: AppWhatsNewRelease
  let onAcknowledge: @MainActor () -> Void

  private var accentColor: Color {
    SubStorePalette.tabBarSelectionTint(for: colorScheme, palette: preferences.themePalette)
  }

  private var accentButtonFill: Color {
    SubStorePalette.solidChipBackground(for: colorScheme, palette: preferences.themePalette)
  }

  private var accentButtonInk: Color {
    SubStorePalette.onSolidChipInk(for: colorScheme, palette: preferences.themePalette)
  }

  var body: some View {
    let _ = preferences.themeRevision

    VStack(spacing: 0) {
      topTitleHeader
        .padding(.top, 34)
        .padding(.bottom, 18)
        .padding(.horizontal, 24)

      featuresScrollArea

      bottomButtonArea
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 18)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .subStoreSheet(desk: false)
    .accessibilityIdentifier("本版本新功能弹窗")
  }

  // MARK: - 顶部左对齐大号粗体标题

  private var topTitleHeader: some View {
    Text(verbatim: L10n.tr("Sub-Store %@ 的新功能", release.version))
      .font(SubStoreTypography.scaled(28, .bold, relativeTo: .largeTitle))
      .foregroundStyle(SubStorePalette.ink)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityAddTraits(.isHeader)
  }

  // MARK: - 可滚动分组特性列表（带底部渐隐遮罩）

  private var featuresScrollArea: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: 24) {
        ForEach(release.sections) { section in
          sectionBlock(section)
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

  private func sectionBlock(_ section: AppWhatsNewSection) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(verbatim: section.category.title)
        .font(SubStoreTypography.scaled(13.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(accentColor)

      VStack(alignment: .leading, spacing: 18) {
        ForEach(section.items) { feature in
          featureRow(feature)
        }
      }
    }
  }

  private func featureRow(_ feature: AppWhatsNewFeature) -> some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: feature.systemImage)
        .font(SubStoreTypography.icon(21, .medium))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(accentColor)
        .frame(width: 28, height: 28, alignment: .center)
        .padding(.top, 1)

      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: feature.title)
          .font(SubStoreTypography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(SubStorePalette.ink)
          .fixedSize(horizontal: false, vertical: true)

        Text(verbatim: feature.description)
          .font(SubStoreTypography.scaled(14.5, .regular, relativeTo: .subheadline))
          .foregroundStyle(SubStorePalette.ink2)
          .lineSpacing(3.5)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: - 底部全宽胶囊主按钮

  private var bottomButtonArea: some View {
    Button {
      onAcknowledge()
      dismiss()
    } label: {
      Text(L10n.tr("知道了"))
        .font(SubStoreTypography.scaled(16, .semibold, relativeTo: .callout))
        .foregroundStyle(accentButtonInk)
        .frame(maxWidth: .infinity, minHeight: 52)
        .padding(.horizontal, 18)
        .background(accentButtonFill, in: Capsule())
    }
    .buttonStyle(PressScaleButtonStyle(scale: 0.98))
    .accessibilityIdentifier("新功能弹窗知道了按钮")
  }
}
