import SwiftUI
import UIKit

/// 统一实时日志内容组件（承载 `LogsView` 与 `BackendLogsSheet`，零局部 `AppBanner`，统一走底部全局 Toast）。
struct SubStoreLogsContentView: View {
  let presentedInSheet: Bool

  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  @Environment(AppNotificationCenter.self) private var notifications

  @State private var store = LogsStore()
  @State private var showsClearConfirmation = false
  @State private var copyFeedbackTrigger = 0

  var body: some View {
    @Bindable var store = store

    VStack(spacing: 0) {
      filterHeader

      ZStack {
        switch store.loadState {
        case .idle, .loading:
          SubStoreCodeLinesSkeleton(
            lineCount: 14,
            cardStyle: false,
            accessibilityLabelText: L10n.tr("正在加载后端日志")
          )
          .transition(.opacity)
        case .failed(let message):
          ScrollView {
            EmptyStateCard(
              systemImage: "exclamationmark.triangle",
              title: L10n.tr("加载失败"),
              message: "\(message)",
              tone: .bad,
              actionTitle: L10n.tr("重试"),
              actionSystemImage: "arrow.clockwise"
            ) {
              Task { await store.load() }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
            .padding(.top, 20)
          }
          .scrollDismissesKeyboard(.interactively)
          .transition(.opacity)
        case .empty:
          ScrollView {
            EmptyStateCard(
              systemImage: "list.bullet.rectangle",
              title: L10n.tr("没有匹配的日志"),
              message: store.keyword.isEmpty
                ? L10n.tr("后端当前没有持久化日志记录。")
                : L10n.tr("请调整搜索关键词、正则规则或级别筛选条件。"),
              tone: .neutral,
              actionTitle: store.keyword.isEmpty ? L10n.tr("刷新") : L10n.tr("清除条件"),
              actionSystemImage: store.keyword.isEmpty ? "arrow.clockwise" : "xmark.circle"
            ) {
              if !store.keyword.isEmpty {
                store.keyword = ""
                store.levelFilter = .all
              }
              Task { await store.load() }
            }
            .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
            .padding(.top, 20)
          }
          .scrollDismissesKeyboard(.interactively)
          .transition(.opacity)
        case .loaded:
          logsScrollBody
            .transition(.opacity)
        }
      }
      .subStoreContentReveal(value: store.loadState.skeletonVisualStage)
    }
    .deskGround()
    .navigationTitle(L10n.tr("实时日志"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbarContent }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      selectionTray
    }
    .sensoryFeedback(.selection, trigger: copyFeedbackTrigger)
    .task(id: appState.connectionContextID) {
      store.configure(
        client: appState.apiClient,
        baseURL: appState.currentProfile?.baseURL
      )
      await store.load()
    }
    .task(id: store.autoRefreshInterval) {
      await runAutoRefresh()
    }
    .sheet(isPresented: $showsClearConfirmation) {
      SubStoreConfirmSheet.destructive(
        title: L10n.tr("清空全部后端日志"),
        subject: SubStoreConfirmSheet.Subject(
          icon: "list.bullet.rectangle",
          name: L10n.tr("当前后端持久化日志"),
          meta: L10n.tr("共 %lld 条日志记录", Int64(store.total))
        ),
        reason: L10n.tr("当前后端将清空全部持久化日志，此操作无法撤销。"),
        confirmTitle: L10n.tr("清空")
      ) {
        Task {
          if await store.clear() {
            notifications.show(
              title: L10n.tr("后端日志已清空"),
              kind: .success,
              channel: "logs.clear"
            )
          }
        }
      }
    }
    .alert(
      L10n.tr("操作失败"),
      isPresented: Binding(
        get: { store.writeError != nil },
        set: { if !$0 { store.clearError() } }
      )
    ) {
      Button(L10n.tr("确定")) {}
    } message: {
      Text(store.writeError ?? "")
    }
  }

  // MARK: - 顶栏工具按钮

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    if presentedInSheet {
      ToolbarItem(placement: .cancellationAction) {
        Button(L10n.tr("关闭")) { dismiss() }
      }
    }
    ToolbarItemGroup(placement: .topBarTrailing) {
      if store.isSelectionMode {
        Button(L10n.tr("完成")) {
          withAnimation(.snappy) {
            store.exitSelectionMode()
          }
        }
        .fontWeight(.semibold)
      } else {
        Button {
          Task { await store.load() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .accessibilityLabel(L10n.tr("刷新日志"))

        Menu {
          Button(L10n.tr("批量选择复制"), systemImage: "checkmark.circle") {
            withAnimation(.snappy) {
              store.isSelectionMode = true
            }
          }
          .disabled(store.visibleLogs.isEmpty)

          Button(L10n.tr("复制全部可见日志"), systemImage: "doc.on.doc") {
            copyAllVisible()
          }
          .disabled(store.visibleLogs.isEmpty)

          Divider()

          Button(L10n.tr("清空后端日志"), systemImage: "trash", role: .destructive) {
            showsClearConfirmation = true
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .accessibilityLabel(L10n.tr("更多日志操作"))
      }
    }
    ToolbarItemGroup(placement: .keyboard) {
      Spacer()
      Button(L10n.tr("搜索")) {
        dismissKeyboard()
        Task { await store.load() }
      }
      .fontWeight(.medium)
    }
  }

  // MARK: - 顶部搜索与多维筛选条

  private var filterHeader: some View {
    @Bindable var store = store
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        SubStoreSearchField(L10n.tr("关键词或正则（回车查询）"), text: $store.keyword, desk: true)
          .onSubmit {
            Task { await store.load() }
          }
          .accessibilityIdentifier("日志搜索框")

        Button {
          dismissKeyboard()
          Task { await store.load() }
        } label: {
          Image(systemName: "magnifyingglass")
            .font(SubStoreTypography.icon(15, .semibold))
            .foregroundStyle(SubStorePalette.primaryInk)
            .frame(width: 38, height: 38)
            .subStoreCardMaterial(
              in: RoundedRectangle(cornerRadius: 10, style: .continuous),
              solidFill: SubStorePalette.primaryBg,
              allowsNativeGlass: true,
              interactive: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("执行日志搜索"))
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)

      // 选项芯片：忽略大小写、正则、自动刷新
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          SubStoreFilterChip(L10n.tr("忽略大小写"), selected: store.ignoresCase, desk: true) {
            store.ignoresCase.toggle()
            Task { await store.load(showsProgress: false) }
          }

          SubStoreFilterChip(L10n.tr("正则"), selected: store.usesRegex, desk: true) {
            store.usesRegex.toggle()
            Task { await store.load(showsProgress: false) }
          }

          Menu {
            ForEach(LogsStore.AutoRefreshInterval.allCases) { interval in
              Button {
                store.autoRefreshInterval = interval
              } label: {
                if store.autoRefreshInterval == interval {
                  Label(interval.title, systemImage: "checkmark")
                } else {
                  Text(interval.title)
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "clock.arrow.circlepath")
                .font(SubStoreTypography.icon(12, .semibold))
              Text(
                store.autoRefreshInterval == .off
                  ? L10n.tr("自动刷新")
                  : L10n.tr("每 %@", store.autoRefreshInterval.title)
              )
              .font(SubStoreTypography.pill)
              .monospacedDigit()
            }
            .foregroundStyle(
              store.autoRefreshInterval == .off ? SubStorePalette.ink2 : SubStorePalette.primaryInk
            )
            .padding(.horizontal, 11)
            .frame(height: 30)
            .subStoreCardMaterial(
              in: Capsule(),
              solidFill: store.autoRefreshInterval == .off ? SubStorePalette.card : SubStorePalette.primaryBg,
              allowsNativeGlass: true,
              interactive: true
            )
            .overlay {
              if store.autoRefreshInterval != .off {
                Capsule()
                  .strokeBorder(SubStorePalette.control.opacity(0.32), lineWidth: SubStoreMetrics.Size.hairline)
                  .allowsHitTesting(false)
              }
            }
          }
          .accessibilityIdentifier("日志自动刷新")

          Divider()
            .frame(height: 16)

          ForEach(LogsStore.LevelFilter.allCases) { level in
            SubStoreFilterChip(
              verbatim: level.title,
              selected: store.levelFilter == level,
              desk: true
            ) {
              store.levelFilter = level
            }
          }
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      }
      .scrollIndicators(.hidden)

      // 数量概览
      HStack {
        Text(verbatim: L10n.tr("显示 %lld / 共 %lld 条", Int64(store.visibleLogs.count), Int64(store.total)))
          .font(SubStoreTypography.facts)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink3)
        Spacer()
        if store.maxCount > 0 {
          Text(verbatim: L10n.tr("持久上限 %lld", Int64(store.maxCount)))
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.ink3)
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
    }
    .padding(.top, 10)
    .padding(.bottom, 8)
  }

  // MARK: - 等宽 LazyVStack 日志流

  private var logsScrollBody: some View {
    ScrollView {
      if store.visibleLogs.isEmpty {
        EmptyStateCard(
          systemImage: "line.3.horizontal.decrease.circle",
          title: L10n.tr("当前级别下无日志"),
          message: L10n.tr("尝试切换为「全部」级别查看所有日志记录。"),
          tone: .neutral,
          actionTitle: L10n.tr("显示全部级别"),
          actionSystemImage: "arrow.uturn.backward"
        ) {
          store.levelFilter = .all
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.top, 16)
      } else {
        LazyVStack(spacing: 8) {
          ForEach(store.visibleLogs) { log in
            logCard(log)
          }
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.vertical, 8)
      }
    }
    .contentMargins(.bottom, SubStoreMetrics.Spacing.listBottomClearance, for: .scrollContent)
    .scrollDismissesKeyboard(.interactively)
    .refreshable {
      await store.load(showsProgress: false)
    }
  }

  private func logCard(_ log: BackendLog) -> some View {
    let isSelected = store.selectedIDs.contains(log.id)
    let tags = LogsStore.extractTags(from: log.message)
    let cardShape = RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.option, style: .continuous)

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        if store.isSelectionMode {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(SubStoreTypography.icon(18, .medium))
            .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
        }

        StatusPill(
          Text(verbatim: log.level.rawValue),
          tone: tone(for: log.level),
          systemImage: log.level.systemImage
        )

        if !tags.isEmpty {
          ScrollView(.horizontal) {
            HStack(spacing: 5) {
              ForEach(tags, id: \.self) { tag in
                Button {
                  store.keyword = tag
                  Task { await store.load() }
                } label: {
                  KindTag(verbatim: tag)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("按标签 %@ 筛选", tag))
              }
            }
          }
          .scrollIndicators(.hidden)
        }

        Spacer(minLength: 4)

        Text(
          verbatim: log.date.formatted(
            Date.FormatStyle(date: .omitted, time: .standard).locale(AppLocalization.currentLocale)
          )
        )
          .font(SubStoreTypography.pill)
          .monospacedDigit()
          .foregroundStyle(SubStorePalette.ink3)
      }

      Text(verbatim: log.message)
        .font(SubStoreTypography.code)
        .foregroundStyle(SubStorePalette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(12)
    .subStoreCardMaterial(
      in: cardShape,
      solidFill: isSelected ? SubStorePalette.selected : SubStorePalette.card,
      allowsNativeGlass: true
    )
    .overlay {
      if isSelected {
        cardShape
          .fill(SubStorePalette.primaryBg.opacity(0.28))
          .overlay {
            cardShape
              .strokeBorder(SubStorePalette.control, lineWidth: 1)
          }
          .allowsHitTesting(false)
      }
    }
    .contentShape(cardShape)
    .onTapGesture {
      if store.isSelectionMode {
        store.toggleSelection(log)
      } else {
        copy(log)
      }
    }
    .accessibilityIdentifier("后端日志-\(log.id)")
    .contentShape(.contextMenuPreview, cardShape)
    .contextMenu {
      Button(L10n.tr("复制这条日志"), systemImage: "doc.on.doc") {
        copy(log)
      }
      if !store.isSelectionMode {
        Button(L10n.tr("进入多选批量复制"), systemImage: "checkmark.circle") {
          store.isSelectionMode = true
          store.toggleSelection(log)
        }
      }
    }
  }

  // MARK: - 多选批量复制托盘

  @ViewBuilder
  private var selectionTray: some View {
    if store.isSelectionMode {
      HStack(spacing: 8) {
        Button(L10n.tr("全选")) {
          store.toggleSelectAllVisible()
        }
        .buttonStyle(.secondary(.regular))

        Spacer(minLength: 4)

        Button {
          copySelected()
        } label: {
          Label(L10n.tr("复制已选 (%lld)", Int64(store.selectedIDs.count)), systemImage: "doc.on.doc")
        }
        .buttonStyle(.primary(.regular))
        .disabled(store.selectedIDs.isEmpty)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .subStoreGlass(
        .tray,
        in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.tray, style: .continuous)
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 8)
    }
  }

  private func tone(for level: BackendLogLevel) -> SubStoreTone {
    switch level {
    case .debug: .neutral
    case .info: .blue
    case .warning: .warn
    case .error: .bad
    case .unknown: .neutral
    }
  }

  private func runAutoRefresh() async {
    let seconds = store.autoRefreshInterval.rawValue
    guard seconds > 0 else { return }
    while !Task.isCancelled {
      do {
        try await Task.sleep(for: .seconds(seconds))
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      await store.load(showsProgress: false)
    }
  }

  private func copy(_ log: BackendLog) {
    UIPasteboard.general.string = formatted(log)
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制 1 条日志"),
      kind: .success,
      channel: "logs.copy"
    )
  }

  private func copySelected() {
    let chosen = store.visibleLogs.filter { store.selectedIDs.contains($0.id) }
    guard !chosen.isEmpty else { return }
    UIPasteboard.general.string = chosen.map(formatted).joined(separator: "\n")
    copyFeedbackTrigger += 1
    store.exitSelectionMode()
    notifications.show(
      title: L10n.tr("已复制 %lld 条日志", Int64(chosen.count)),
      kind: .success,
      channel: "logs.copy"
    )
  }

  private func copyAllVisible() {
    guard !store.visibleLogs.isEmpty else { return }
    UIPasteboard.general.string = store.visibleLogs.map(formatted).joined(separator: "\n")
    copyFeedbackTrigger += 1
    notifications.show(
      title: L10n.tr("已复制 %lld 条日志", Int64(store.visibleLogs.count)),
      kind: .success,
      channel: "logs.copy"
    )
  }

  private func formatted(_ log: BackendLog) -> String {
    let timestamp = log.date.formatted(
      Date.FormatStyle(date: .numeric, time: .standard).locale(AppLocalization.currentLocale)
    )
    return "[\(timestamp)] [\(log.level.rawValue)] \(log.message)"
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
