import SwiftUI

/// 外观与语言设置页（彻底根治 15+ 假开关：主屏仅保留在 iOS 100% 真实生效项 + 接入 `WindowCrossFade.perform` 0.3s 无闪烁切肤 + 独立二级页承载 Web 专属同步偏好）。
struct AppearanceSettingsView: View {
  @Environment(AppPreferences.self) private var preferences
  @Environment(AppNotificationCenter.self) private var notifications
  @Environment(ResourceSyncBus.self) private var syncBus

  let store: SettingsStore

  private enum ActiveSheet: Identifiable {
    case imageFitHelp
    case confirmLocalClear
    case confirmBackendClear

    var id: Self { self }
  }

  @State private var draft = SettingsDraft()
  @State private var activeSheet: ActiveSheet?

  var body: some View {
    @Bindable var preferences = preferences

    let appearanceBinding = Binding<AppPreferences.Appearance>(
      get: { preferences.appearance },
      set: { next in
        guard next != preferences.appearance else { return }
        WindowCrossFade.perform {
          preferences.appearance = next
        }
      }
    )

    Form {
      // 区块 1：本机外观与语言（分段与单行带图标卡片分离，消除 0pt 粘连与左边缘锯齿）
      Section {
        SubStoreSegmented(
          selection: appearanceBinding,
          options: AppPreferences.Appearance.allCases
        ) { appearance in
          Text(verbatim: appearance.title)
        }
        .accessibilityIdentifier("外观模式分段")
        .formBareRow(bottom: 12)

        AppIconSettingsEntryRow()
        LanguagePickerButton(style: .settingsRow)
      } header: {
        Text(L10n.tr("外观与语言"))
      }

      // 区块 1B：主题配色（ClashSurf 同源 15 套双色体系；卡片与脚注同属一个 VStack，避免玻璃阴影被裁切）
      Section {
        AppearanceGlassSectionCard(
          footnote: L10n.tr("主题配色联动全局强调色与流光色系；切换配色时将保持当前的画布背景与卡片材质不变。")
        ) {
          ThemePalettePickerBlock()
        }
        .formBareRow(top: 0, bottom: 0)
      } header: {
        Text(L10n.tr("主题配色"))
      }

      // 区块 1C：画布背景与卡片材质（卡片与脚注同属一个 VStack，彻底根治流动速度滑条显隐导致与下方脚注偶发重叠）
      Section {
        AppearanceGlassSectionCard(
          footnote: L10n.tr("缓流渐变采用原生 GPU 4×4 曲面网格渲染，在后台、低电量或开启“减弱动态效果”时自动暂停；开启“降低透明度”时卡片自动退回纯色。")
        ) {
          BackdropAndMaterialBlock()
        }
        .formBareRow(top: 0, bottom: 0)
      } header: {
        Text(L10n.tr("流光背景与卡片材质"))
      }

      // 区块 2：本机显示与图标（统一无图标列对齐，说明文案作为标准 FormFootnote 置于卡片外下方）
      Section {
        Toggle(L10n.tr("极简纯图标底栏"), isOn: $preferences.useMinimalIconTabBar)
          .accessibilityIdentifier("极简纯图标底栏")

        Toggle(L10n.tr("底栏显示全局搜索"), isOn: $preferences.showTabBarSearch)
          .accessibilityIdentifier("底栏显示全局搜索")

        if preferences.showTabBarSearch {
          Toggle(L10n.tr("搜索按钮独立单列"), isOn: $preferences.separateTabBarSearchOrb)
            .accessibilityIdentifier("搜索按钮独立单列")
        }

        Picker(L10n.tr("底栏滚动收起"), selection: $preferences.tabBarScrollBehavior) {
          ForEach(TabBarScrollBehavior.allCases) { behavior in
            Text(verbatim: behavior.title).tag(behavior)
          }
        }
        .accessibilityIdentifier("底栏滚动收起")

        Picker(L10n.tr("订阅流量配额显示"), selection: $preferences.quotaDisplayMode) {
          ForEach(AppPreferences.QuotaDisplayMode.allCases) { mode in
            Text(verbatim: mode.title).tag(mode)
          }
        }
        .accessibilityIdentifier("订阅流量配额显示")

        Toggle(L10n.tr("显示资源自定义图标"), isOn: Binding(
          get: { preferences.showResourceIcons },
          set: { value in
            preferences.showResourceIcons = value
            draft.isShowIcon = value
          }
        ))

        Toggle(L10n.tr("自定义图标保留原色"), isOn: Binding(
          get: { preferences.defaultResourceIconColor },
          set: { value in
            preferences.defaultResourceIconColor = value
            draft.isIconColor = value
          }
        ))

        Picker(L10n.tr("默认图标填充模式"), selection: Binding(
          get: { preferences.defaultResourceIconFit },
          set: { value in
            preferences.defaultResourceIconFit = value
            draft.iconFit = value
          }
        )) {
          ForEach(ImageFitMode.allCases, id: \.self) { value in
            Text(value.title).tag(value)
          }
        }
        .accessibilityIdentifier("图标填充模式选择")

        Button {
          activeSheet = .imageFitHelp
        } label: {
          FormChevronRow {
            Text(L10n.tr("图标填充模式说明"))
              .foregroundStyle(SubStorePalette.ink)
          }
        }
        .buttonStyle(.plain)

        Toggle(L10n.tr("隐藏订阅官网快捷入口"), isOn: Binding(
          get: { preferences.hideSubscriptionHomepageButton },
          set: { value in
            preferences.hideSubscriptionHomepageButton = value
            draft.hidePublicLinkActionButton = value
          }
        ))
      } header: {
        Text(L10n.tr("本机显示与图标"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("以上设置均在当前 iOS 客户端即时生效；点击底部按钮可将图标与分享策略同步到后端。"))
        }
      }

      // 区块 3：后端共享策略（后端真实生效）
      Section {
        Toggle(L10n.tr("无效分享返回假节点"), isOn: $draft.invalidShareFakeNode)
      } header: {
        Text(L10n.tr("后端共享策略"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("当分享链接过期或次数耗尽时返回占位假节点，用于规避部分代理客户端反复重试或缓存旧节点。"))
        }
      }

      // 区块 4：Web 端同步偏好（独立二级页）
      Section {
        NavigationLink {
          WebPreferencesSettingsView(store: store, draft: $draft)
            .toolbarVisibility(.hidden, for: .tabBar)
        } label: {
          Label(L10n.tr("Web 端同步偏好"), systemImage: "globe")
        }
        .accessibilityIdentifier("Web端同步偏好入口")
      } header: {
        Text(L10n.tr("跨端偏好"))
      } footer: {
        FormFootnoteMark {
          Text(L10n.tr("仅同步至后端供浏览器 Web 前端使用，不影响 iOS 原生布局。"))
        }
      }

      // 区块 4：数据清理
      Section(L10n.tr("数据清理")) {
        FormDestructiveRow(title: Text(L10n.tr("清理本地界面偏好"))) {
          activeSheet = .confirmLocalClear
        }
        FormDestructiveRow(title: Text(L10n.tr("清空后端全部数据"))) {
          activeSheet = .confirmBackendClear
        }
      }
    }
    .deskForm()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(L10n.tr("外观与语言"))
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      bottomSaveTray
    }
    .sheet(item: $activeSheet) { sheet in
      switch sheet {
      case .imageFitHelp:
        imageFitHelpSheet
      case .confirmLocalClear:
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("清理本地界面偏好"),
          headingIcon: "paintbrush.fill",
          subject: SubStoreConfirmSheet.Subject(
            icon: "paintbrush",
            name: L10n.tr("本地界面偏好"),
            meta: L10n.tr("外观、语言与图标显示设置")
          ),
          reason: L10n.tr("将恢复系统外观、语言与图标显示设置，不会删除后端连接、资源或钥匙串数据。"),
          confirmTitle: L10n.tr("清理"),
          confirmIcon: "arrow.counterclockwise"
        ) {
          WindowCrossFade.perform {
            preferences.resetInterfacePreferences()
          }
          Task {
            _ = await preferences.applyAppIcon(.original)
          }
          notifications.show(
            title: L10n.tr("本地界面偏好已重置"),
            kind: .success,
            channel: "settings.local.reset"
          )
        }
      case .confirmBackendClear:
        SubStoreConfirmSheet.destructive(
          title: L10n.tr("永久清空后端全部数据"),
          headingIcon: "exclamationmark.triangle.fill",
          subject: SubStoreConfirmSheet.Subject(
            icon: "externaldrive.badge.xmark",
            name: L10n.tr("当前后端全部数据"),
            meta: L10n.tr("订阅、文件、Artifact、分享、归档与设置")
          ),
          reason: L10n.tr("订阅、文件、Artifact、分享、归档和设置都将被清空，且无法撤销。建议先导出完整备份。"),
          confirmTitle: L10n.tr("清空全部数据")
        ) {
          Task {
            if await store.clearBackendData() {
              syncBus.notifyAllChanged()
            }
          }
        }
      }
    }
    .onDisappear {
      NotificationCenter.default.post(name: .subStoreNativeTabBarRevealRequested, object: nil)
    }
    .task {
      draft = store.draft
      preferences.applyRemoteAppearance(draft)
    }
  }

  private var bottomSaveTray: some View {
    FormBottomActionBar {
      Button {
        Task {
          if await store.saveAppearance(draft) {
            preferences.applyRemoteAppearance(draft)
          }
        }
      } label: {
        if isSubmitting {
          ProgressView()
            .tint(SubStorePalette.primaryInk)
        } else {
          Label(L10n.tr("保存并同步远端设置"), systemImage: "checkmark")
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(isSubmitting)
      .accessibilityIdentifier("保存外观偏好")
    }
  }

  private var imageFitHelpSheet: some View {
    let items: [(String, String)] = [
      (L10n.tr("完整显示（contain）"), L10n.tr("保持原始宽高比完整展示，不裁切图标边缘")),
      (L10n.tr("裁切填满（cover）"), L10n.tr("保持比例填满容器，可能裁切超出部分")),
      (L10n.tr("拉伸填满（fill）"), L10n.tr("铺满容器区域，不强制保持原始宽高比")),
      (L10n.tr("原始尺寸（none）"), L10n.tr("按原图像素居中展示，不做缩放")),
      (L10n.tr("仅缩小（scale-down）"), L10n.tr("仅当原图超出容器尺寸时等比缩小")),
    ]

    return FittedSheet(desk: true) {
      SheetHeader(
        title: Text(L10n.tr("图标填充模式")),
        note: Text(L10n.tr("决定自定义资源图标在 36pt 列表容器中的缩放策略"))
      )
    } content: {
      VStack(spacing: 0) {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
          let isFirst = index == 0
          let isLast = index == items.count - 1
          VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.0)
              .font(SubStoreTypography.body.weight(.medium))
              .foregroundStyle(SubStorePalette.ink)
            Text(verbatim: item.1)
              .font(SubStoreTypography.facts)
              .foregroundStyle(SubStorePalette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
          .padding(.vertical, 12)
          .background(FormCardSlice(first: isFirst, last: isLast))
          .overlay(alignment: .bottom) {
            if !isLast {
              Rectangle()
                .fill(SubStorePalette.line)
                .frame(height: SubStoreMetrics.Size.hairline)
                .padding(.leading, SubStoreMetrics.Spacing.formCardInnerHorizontal)
            }
          }
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 16)
    }
  }

  private var isSubmitting: Bool {
    if case .submitting = store.writeState { return true }
    return false
  }
}
