import SwiftUI

struct LanguagePickerButton: View {
  enum Style {
    case iconOnly
    case compact
    case glassCircle
    case settingsRow
  }

  @Environment(AppPreferences.self) private var preferences
  let style: Style
  @State private var isPresented = false

  init(style: Style = .compact) {
    self.style = style
  }

  var body: some View {
    Button {
      isPresented = true
    } label: {
      switch style {
      case .iconOnly:
        Image(systemName: "globe")
      case .glassCircle:
        Image(systemName: "globe")
          .font(SubStoreTypography.icon(17, .medium))
          .foregroundStyle(SubStorePalette.ink)
          .frame(
            minWidth: SubStoreMetrics.Size.glassCircleButton,
            minHeight: SubStoreMetrics.Size.glassCircleButton
          )
          .contentShape(Circle().inset(by: -1))
          .subStoreGlass(.surface, in: Capsule(), interactive: true)
      case .compact:
        Label {
          languageTitle
        } icon: {
          Image(systemName: "globe")
        }
        .font(SubStoreTypography.button)
        .foregroundStyle(SubStorePalette.ink)
        .padding(.horizontal, 12)
        .frame(minHeight: SubStoreMetrics.Size.glassCircleButton)
        .subStoreGlass(.surface, in: Capsule(), interactive: true)
      case .settingsRow:
        FormChevronRow {
          HStack {
            Label("应用语言", systemImage: "globe")
              .foregroundStyle(SubStorePalette.ink)
            Spacer()
            languageTitle
              .font(SubStoreTypography.formValue)
              .foregroundStyle(SubStorePalette.ink3)
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel("选择语言")
    .accessibilityValue(preferences.language.title)
    .accessibilityIdentifier("语言切换")
    .sheet(isPresented: $isPresented) {
      LanguagePickerSheet()
    }
  }

  @ViewBuilder
  private var languageTitle: some View {
    if preferences.language == .system {
      Text("跟随系统")
    } else {
      Text(verbatim: preferences.language.title)
    }
  }
}

struct LanguagePickerSheet: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(AppPreferences.Language.allCases) { language in
            Button {
              preferences.language = language
              dismiss()
            } label: {
              HStack(spacing: 12) {
                SubStoreTile(
                  systemImage: language == .system ? "gearshape" : "character.bubble",
                  tone: preferences.language == language ? .blue : .neutral,
                  size: .small
                )

                VStack(alignment: .leading, spacing: 2) {
                  if language == .system {
                    Text("跟随系统")
                      .font(SubStoreTypography.body.weight(.medium))
                      .foregroundStyle(SubStorePalette.ink)
                  } else {
                    Text(verbatim: language.title)
                      .font(SubStoreTypography.body.weight(.medium))
                      .foregroundStyle(SubStorePalette.ink)
                  }
                  Text(verbatim: language.localeIdentifier ?? Locale.autoupdatingCurrent.identifier)
                    .font(SubStoreTypography.facts)
                    .foregroundStyle(SubStorePalette.ink3)
                }

                Spacer(minLength: 4)

                if preferences.language == language {
                  Image(systemName: "checkmark")
                    .font(SubStoreTypography.icon(14, .semibold))
                    .foregroundStyle(SubStorePalette.control)
                }
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("语言选项-\(language.rawValue)")
          }
        }
      }
      .deskForm()
      .navigationTitle("选择语言")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { dismiss() }
            .fontWeight(.semibold)
        }
      }
    }
    .environment(\.locale, preferences.language.locale)
    .presentationDetents([.medium])
    .subStoreSheet(desk: true)
  }
}
