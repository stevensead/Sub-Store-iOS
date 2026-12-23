import SwiftUI

/// Web 端同步偏好独立二级页：收敛全部 12+ 项仅在浏览器 Web 前端生效的后端配置，
/// 既 100% 保持与后端设置字段的读写兼容，又彻底消除 iOS 主外观页的假开关误导。
struct WebPreferencesSettingsView: View {
  let store: SettingsStore
  @Binding var draft: SettingsDraft

  var body: some View {
    Form {
      Section {
        SubStoreBanner(tone: .blue, systemImage: "globe") {
          Text(L10n.tr("以下配置仅同步至后端供浏览器 Web 前端使用，不影响 iOS 原生界面的布局与交互。"))
        }
        .formBareRow()
      }

      Section(L10n.tr("Web 简洁模式")) {
        Toggle(L10n.tr("简洁模式"), isOn: $draft.isSimpleMode)
        Toggle(L10n.tr("简洁模式显示刷新图标"), isOn: $draft.isSimpleReicon)
        Toggle(L10n.tr("简洁模式显示备注"), isOn: $draft.isSimpleShowRemark)
        Toggle(L10n.tr("恢复默认图标"), isOn: $draft.isDefaultIcon)
      }

      Section(L10n.tr("Web 列表与布局")) {
        Toggle(L10n.tr("右滑呼出操作"), isOn: $draft.isLeftRight)
        Toggle(L10n.tr("折叠订阅项菜单"), isOn: $draft.isSubItemMenuFold)
        Picker(L10n.tr("Web 订阅流量进度样式"), selection: $draft.subProgressStyle) {
          ForEach(SubscriptionProgressStyle.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        Picker(L10n.tr("手机 Web 列表布局"), selection: $draft.listPageViewMode) {
          ForEach(ListPageViewMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        Picker(
          L10n.tr("宽屏窄导航列表布局"),
          selection: $draft.listPageViewModeInWideScreenNarrowMode
        ) {
          ForEach(ListPageViewMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        Toggle(L10n.tr("宽屏使用窄导航"), isOn: $draft.useNarrowModeOnWideScreen)
      }

      Section(L10n.tr("Web 预览与编辑器")) {
        Toggle(L10n.tr("在页面内预览"), isOn: $draft.displayPreviewInWebPage)
        Picker(L10n.tr("详情页分组"), selection: $draft.editorGroupingMode) {
          ForEach(EditorGroupingMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        .accessibilityIdentifier("详情页分组选择")
        Picker(L10n.tr("常用配置显示"), selection: $draft.editorCommonDisplayMode) {
          ForEach(EditorCommonDisplayMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        Picker(L10n.tr("操作按钮密度"), selection: $draft.actionButtonsDisplayMode) {
          ForEach(ActionButtonsDisplayMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        Picker(L10n.tr("手动订阅区域"), selection: $draft.manualSubscriptionsDisplayMode) {
          ForEach(EditorSectionFoldMode.allCases) { value in
            Text(value.title).tag(value)
          }
        }
      }

      Section(L10n.tr("Web 新建与悬浮按钮")) {
        Picker(L10n.tr("新条目插入位置"), selection: $draft.createItemPosition) {
          ForEach(CreateItemPosition.allCases) { value in
            Text(value.title).tag(value)
          }
        }
        .accessibilityIdentifier("新条目插入位置选择")
        Toggle(L10n.tr("显示悬浮刷新按钮"), isOn: $draft.showFloatingRefreshButton)
        Toggle(L10n.tr("显示悬浮添加按钮"), isOn: $draft.showFloatingAddButton)
      }

      Section {
        Toggle(L10n.tr("隐藏 Gist 同步入口"), isOn: $draft.hidesGistEntry)
        Toggle(L10n.tr("隐藏文件入口"), isOn: $draft.hidesFilesEntry)
        Toggle(L10n.tr("隐藏分享入口"), isOn: $draft.hidesShareEntry)
      } header: {
        Text(L10n.tr("Web 底部导航栏显隐"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("iOS 端主导航固定为四栏；此处开关仅控制浏览器 Web 端底部 Tab 显示。"))
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("Web 端同步偏好"))
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      FormBottomActionBar {
        Button {
          Task { _ = await store.saveAppearance(draft) }
        } label: {
          if isSubmitting {
            ProgressView()
              .tint(SubStorePalette.primaryInk)
          } else {
            Label(L10n.tr("同步至后端"), systemImage: "checkmark")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(isSubmitting)
        .accessibilityIdentifier("保存Web端偏好")
      }
    }
  }

  private var isSubmitting: Bool {
    if case .submitting = store.writeState { return true }
    return false
  }
}
