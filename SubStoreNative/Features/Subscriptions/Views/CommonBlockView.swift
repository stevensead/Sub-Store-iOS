import SwiftUI

/// 常用快捷配置区（`Quick Setting Operator` / CommonBlock）：
/// 顶部 9 枚 `SubStoreFilterChip` 一键启用/移除，下方仅渲染已启用项的 `FormCardSlice` 控件行。
struct CommonBlockView: View {
  @Binding var quickSetting: QuickSettingDraft
  @State private var isExpanded = true
  @State private var selectionFeedback = 0

  var body: some View {
    Section {
      if isExpanded {
        SubStoreFlowLayout(horizontalSpacing: 7, verticalSpacing: 8) {
          ForEach(QuickSettingOptionKey.allCases) { key in
            let active = quickSetting.isConfigured(key)
            SubStoreFilterChip(
              Text(verbatim: key.title),
              selected: active
            ) {
              withAnimation(.snappy(duration: 0.2)) {
                quickSetting.toggle(key)
              }
              selectionFeedback += 1
            }
            .accessibilityIdentifier("快捷配置芯片-\(key.rawValue)")
          }
        }
        .padding(.vertical, 4)

        ForEach(quickSetting.configuredKeys) { key in
          configuredRow(for: key)
        }
      }
    } header: {
      Button {
        withAnimation(.snappy(duration: 0.22)) {
          isExpanded.toggle()
        }
      } label: {
        HStack(spacing: 6) {
          Text(L10n.tr("常用快捷配置"))
          if quickSetting.configuredCount > 0 {
            Text(verbatim: "\(quickSetting.configuredCount) / \(QuickSettingOptionKey.allCases.count)")
              .monospacedDigit()
              .fontWeight(.regular)
              .foregroundStyle(SubStorePalette.faint)
          }
          Spacer(minLength: 4)
          Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
            .font(SubStoreTypography.icon(11, .semibold))
            .foregroundStyle(SubStorePalette.faint)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("常用快捷配置折叠开关")
    } footer: {
      if isExpanded {
        FormFootnoteMark {
          Text(L10n.tr("点选上方标签快速开启或关闭对应选项；已启用项会在操作链最先执行，未勾选项目保持节点原设置。"))
        }
      }
    }
    .sensoryFeedback(.selection, trigger: selectionFeedback)
  }

  private func configuredRow(for key: QuickSettingOptionKey) -> some View {
    let binding = Binding<String>(
      get: { quickSetting.value(for: key) },
      set: { quickSetting.setValue($0, for: key) }
    )

    return HStack(spacing: 10) {
      Text(verbatim: key.title)
        .font(SubStoreTypography.body)
        .foregroundStyle(SubStorePalette.ink)
        .lineLimit(1)
        .layoutPriority(1)

      Spacer(minLength: 8)

      switch key.controlKind {
      case .segmented:
        let choiceValues = key.choices.map(\.value)
        SubStoreSegmented(
          selection: binding,
          options: choiceValues,
          small: true
        ) { rawValue in
          let title = key.choices.first { $0.value == rawValue }?.title ?? rawValue
          return Text(verbatim: title)
        }
        .frame(width: choiceValues.count >= 3 ? 162 : 116)
        .accessibilityIdentifier("快捷配置控件-\(key.rawValue)")

      case .picker:
        Menu {
          ForEach(key.choices) { choice in
            Button {
              binding.wrappedValue = choice.value
            } label: {
              if binding.wrappedValue == choice.value {
                Label(choice.title, systemImage: "checkmark")
              } else {
                Text(choice.title)
              }
            }
          }
        } label: {
          HStack(spacing: 5) {
            Text(verbatim: key.choices.first { $0.value == binding.wrappedValue }?.title ?? binding.wrappedValue)
              .font(SubStoreTypography.formValue)
              .foregroundStyle(SubStorePalette.ink)
              .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
              .font(SubStoreTypography.icon(11, .semibold))
              .foregroundStyle(SubStorePalette.ink3)
          }
          .padding(.horizontal, 10)
          .frame(minHeight: 30)
          .background(SubStorePalette.subtle, in: Capsule())
        }
        .accessibilityIdentifier("快捷配置控件-\(key.rawValue)")
      }

      Button {
        withAnimation(.snappy(duration: 0.2)) {
          quickSetting.remove(key)
        }
        selectionFeedback += 1
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(SubStoreTypography.icon(16))
          .foregroundStyle(SubStorePalette.faint)
          .frame(width: 28, height: 28)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(L10n.tr("移除 %@", key.title))
      .accessibilityIdentifier("移除快捷配置-\(key.rawValue)")
    }
    .padding(.vertical, 2)
  }
}
