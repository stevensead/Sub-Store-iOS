import SwiftUI
import UIKit

/// 图标仓库选择器（原生 Sheet + `SubStoreSearchField` + 18 套图标集 `FittedSheet` 选择器 + `ResourceIconView` 缓存网格，彻底清零 `.ultraThinMaterial`）。
struct IconLibrarySheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications

  @Binding var iconURL: String
  var browseOnly = false

  @State private var store = IconLibraryStore()
  @State private var showsCollectionPicker = false
  @State private var showsCustomCollection = false
  @State private var copyFeedbackTrigger = 0

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        headerControls
        content
      }
      .deskGround()
      .navigationTitle(L10n.tr("图标仓库"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("关闭")) { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          if !browseOnly {
            Button(L10n.tr("清除图标"), systemImage: "xmark.circle") {
              iconURL = ""
              dismiss()
            }
          }
          Menu(L10n.tr("更多"), systemImage: "ellipsis") {
            Button(L10n.tr("自定义图标集 URL"), systemImage: "link") {
              withAnimation(.snappy(duration: 0.2)) {
                showsCustomCollection.toggle()
              }
            }
            Button(L10n.tr("恢复默认仓库"), systemImage: "arrow.counterclockwise") {
              Task { await store.resetCollections() }
            }
          }
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button(L10n.tr("完成")) {
            dismissKeyboard()
          }
          .fontWeight(.medium)
        }
      }
    }
    .tint(SubStorePalette.control)
    .subStoreSheet(desk: true)
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
    .sheet(isPresented: $showsCollectionPicker) {
      collectionPickerSheet
    }
    .task {
      store.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL
      )
      await store.loadInitial()
    }
  }

  // MARK: - 顶部搜索与仓库选择区

  private var headerControls: some View {
    @Bindable var store = store
    return VStack(alignment: .leading, spacing: 10) {
      SubStoreSearchField(L10n.tr("搜索图标名称"), text: $store.searchText, desk: true)
        .accessibilityIdentifier("搜索图标")

      Button {
        showsCollectionPicker = true
      } label: {
        HStack(spacing: 12) {
          SubStoreTile(systemImage: "photo.stack", tone: .blue, size: .small)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(verbatim: currentCollectionTitle)
                .font(SubStoreTypography.rowTitle)
                .foregroundStyle(SubStorePalette.ink)
                .lineLimit(1)
              if store.proxyIsActive {
                StatusPill("Proxy", tone: .ok)
              }
            }
            if let description = store.collection?.description, !description.isEmpty {
              Text(verbatim: description)
                .font(SubStoreTypography.facts)
                .foregroundStyle(SubStorePalette.ink3)
                .lineLimit(1)
            } else {
              Text(verbatim: L10n.tr("共 %lld 套图标集可选", Int64(store.options.count)))
                .font(SubStoreTypography.facts)
                .monospacedDigit()
                .foregroundStyle(SubStorePalette.ink3)
            }
          }

          Spacer(minLength: 4)

          Image(systemName: "chevron.up.chevron.down")
            .font(SubStoreTypography.icon(12, .semibold))
            .foregroundStyle(SubStorePalette.faint)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        .padding(.vertical, 10)
        .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.option)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("切换图标仓库")

      if showsCustomCollection {
        HStack(spacing: 8) {
          TextField(L10n.tr("粘贴自定义图标集 JSON URL"), text: $store.customCollectionURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .font(SubStoreTypography.code)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .subStoreCardMaterial(
              in: RoundedRectangle(cornerRadius: 10, style: .continuous),
              solidFill: SubStorePalette.card,
              allowsNativeGlass: false
            )
            .accessibilityIdentifier("自定义图标仓库 URL")

          Button {
            dismissKeyboard()
            Task { await store.loadCustomCollection() }
          } label: {
            Label(L10n.tr("加载"), systemImage: "arrow.down.circle")
          }
          .buttonStyle(.primary(.small))
          .accessibilityIdentifier("加载自定义图标仓库")
        }
      }
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
    .padding(.vertical, 10)
  }

  private var currentCollectionTitle: String {
    if let collection = store.collection, !collection.name.isEmpty {
      return collection.name
    }
    if let option = store.options.first(where: { $0.url == store.selectedCollectionURL }) {
      return option.name
    }
    return L10n.tr("选择图标仓库")
  }

  // MARK: - 18 套图标集 FittedSheet 选择器

  private var collectionPickerSheet: some View {
    FittedSheet(desk: true) {
      SheetHeader(
        title: Text(L10n.tr("选择图标集")),
        note: Text(L10n.tr("内置 %lld 套社区图标仓库，点击即切换", Int64(store.options.count)))
      )
    } content: {
      VStack(spacing: 0) {
        ForEach(Array(store.options.enumerated()), id: \.element.id) { index, option in
          let isFirst = index == 0
          let isLast = index == store.options.count - 1
          let isSelected = option.url == store.selectedCollectionURL

          Button {
            showsCollectionPicker = false
            Task { await store.selectCollection(option.url) }
          } label: {
            HStack(spacing: 10) {
              Text(verbatim: option.name)
                .font(SubStoreTypography.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(SubStorePalette.ink)
                .lineLimit(1)
              Spacer(minLength: 8)
              if isSelected {
                Image(systemName: "checkmark")
                  .font(SubStoreTypography.icon(13, .semibold))
                  .foregroundStyle(SubStorePalette.control)
              }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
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

  // MARK: - 图标网格

  private var content: some View {
    ZStack {
      switch store.loadState {
      case .idle, .loading:
        SubStoreIconGridSkeleton()
          .transition(.opacity)
      case .failed(let message):
        ScrollView {
          EmptyStateCard(
            systemImage: "exclamationmark.triangle",
            title: L10n.tr("仓库加载失败"),
            message: "\(message)",
            tone: .bad,
            actionTitle: L10n.tr("重试"),
            actionSystemImage: "arrow.clockwise"
          ) {
            Task { await store.selectCollection(store.selectedCollectionURL) }
          }
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          .padding(.top, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .transition(.opacity)
      case .empty:
        ScrollView {
          EmptyStateCard(
            systemImage: "photo.on.rectangle.angled",
            title: L10n.tr("暂无图标数据"),
            message: L10n.tr("请切换其他图标仓库或加载自定义图标集 URL。"),
            tone: .neutral
          )
          .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
          .padding(.top, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .transition(.opacity)
      case .loaded:
        iconGrid
          .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
  }

  private var iconGrid: some View {
    ScrollView {
      if store.filteredIcons.isEmpty {
        EmptyStateCard(
          systemImage: "magnifyingglass",
          title: L10n.tr("没有匹配的图标"),
          message: L10n.tr("请尝试其他关键词或切换图标仓库。"),
          tone: .neutral,
          actionTitle: L10n.tr("清除搜索"),
          actionSystemImage: "xmark.circle"
        ) {
          store.searchText = ""
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.top, 20)
      } else {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 78), spacing: 10)],
          spacing: 10
        ) {
          ForEach(store.filteredIcons) { item in
            Button {
              select(item)
            } label: {
              VStack(spacing: 6) {
                ResourceIconView(
                  urlString: item.systemImage == nil
                    ? (store.displayURL(for: item)?.absoluteString ?? item.url)
                    : nil,
                  name: item.name,
                  isIconColor: true,
                  iconFit: .contain,
                  fallbackSystemImage: item.systemImage ?? "photo",
                  size: 40,
                  cornerRadius: 10
                )

                Text(verbatim: item.name)
                  .font(SubStoreTypography.pill)
                  .foregroundStyle(SubStorePalette.ink2)
                  .lineLimit(2)
                  .multilineTextAlignment(.center)
                  .frame(maxWidth: .infinity)
              }
              .frame(minHeight: 86)
              .padding(6)
              .subStoreCard(padding: 0, radius: SubStoreMetrics.Radius.option)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("选择图标-\(item.name)")
          }
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.vertical, 8)
      }
    }
    .scrollDismissesKeyboard(.interactively)
  }

  private func select(_ item: IconLibraryItem) {
    if browseOnly {
      UIPasteboard.general.string = item.url
      copyFeedbackTrigger += 1
      notifications.show(
        title: L10n.tr("已复制「%@」图标链接", item.name),
        kind: .success,
        channel: "iconlibrary.copy"
      )
    } else {
      iconURL = item.url
      dismiss()
    }
  }

  private func dismissKeyboard() {
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder),
      to: nil,
      from: nil,
      for: nil
    )
  }
}
