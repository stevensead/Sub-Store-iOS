import SwiftUI

/// 卡片式节点即时预览与对比视图（彻底取代横向 520pt `PreviewCompareTable`）：
/// - 顶部分段切换「保留节点 (`N`)」与「已过滤 (`M`)」
/// - 搜索框实时过滤节点名、原名、服务器地址、协议类型
/// - 支持「对比原名」删除线开关与紧凑能力微标（`UDP` / `TFO` / `SCERT` / `AEAD`）
struct SubscriptionPreviewView: View {
  enum Mode: String, CaseIterable, Identifiable {
    case processed
    case original
    case compare

    var id: Self { self }

    var title: String {
      switch self {
      case .processed: L10n.tr("处理后")
      case .original: L10n.tr("处理前")
      case .compare: L10n.tr("对比")
      }
    }
  }

  enum Segment: String, CaseIterable, Identifiable {
    case retained
    case filtered

    var id: Self { self }
  }

  @Environment(\.dismiss) private var dismiss
  let store: SubscriptionsStore
  let onRefresh: (@MainActor () async throws -> SubscriptionPreviewResult)?

  @State private var result: SubscriptionPreviewResult
  @State private var segment = Segment.retained
  @State private var searchText = ""
  @State private var showsOriginalNameDiff = true
  @State private var selectedNode: NodePresentation?
  @State private var showsNames = false
  @State private var namesMode = Mode.processed
  @State private var showsLogs = false
  @State private var isRefreshing = false
  @State private var refreshError: String?

  init(
    result: SubscriptionPreviewResult,
    store: SubscriptionsStore,
    onRefresh: (@MainActor () async throws -> SubscriptionPreviewResult)? = nil
  ) {
    _result = State(initialValue: result)
    self.store = store
    self.onRefresh = onRefresh
  }

  private var comparison: PreviewNodeComparison {
    PreviewNodeComparison(result: result)
  }

  private var filteredPairs: [PreviewNodeComparison.Pair] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return comparison.pairs }
    return comparison.pairs.filter { pair in
      matches(pair.processed, keyword: keyword)
        || (pair.original.map { matches($0, keyword: keyword) } ?? false)
    }
  }

  private var filteredRemoved: [PreviewNodeComparison.FilteredNode] {
    let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else { return comparison.filteredOriginal }
    return comparison.filteredOriginal.filter { matches($0.value, keyword: keyword) }
  }

  var body: some View {
    NavigationStack {
      List {
        VStack(alignment: .leading, spacing: 10) {
          SubStoreSegmented(
            selection: $segment,
            options: Segment.allCases
          ) { item in
            switch item {
            case .retained:
              Text(L10n.tr("保留节点 (%lld)", Int64(comparison.pairs.count)))
            case .filtered:
              Text(L10n.tr("已过滤 (%lld)", Int64(comparison.filteredOriginal.count)))
            }
          }
          .accessibilityIdentifier("预览展示模式")

          SubStoreSearchField(L10n.tr("搜索节点名、服务器或协议"), text: $searchText)
            .accessibilityIdentifier("预览节点搜索")
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .plainRow()

        switch segment {
        case .retained:
          retainedContent
        case .filtered:
          filteredContent
        }
      }
      .plainList()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(L10n.tr("即时预览"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.tr("关闭"), systemImage: "xmark") { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          if segment == .retained {
            Button {
              withAnimation(.snappy(duration: 0.2)) {
                showsOriginalNameDiff.toggle()
              }
            } label: {
              Image(
                systemName: showsOriginalNameDiff
                  ? "text.badge.checkmark" : "text.badge.minus"
              )
              .foregroundStyle(
                showsOriginalNameDiff ? SubStorePalette.control : SubStorePalette.ink2
              )
            }
            .accessibilityLabel(L10n.tr("对比原名"))
            .accessibilityValue(showsOriginalNameDiff ? L10n.tr("已开启") : L10n.tr("已关闭"))
            .accessibilityIdentifier("对比原名开关")
          }

          Menu {
            Button(L10n.tr("查看处理后节点名 / AI 提示词"), systemImage: "list.bullet") {
              namesMode = .processed
              showsNames = true
            }
            .disabled(nodes(for: .processed).isEmpty)

            Button(L10n.tr("查看处理前节点名"), systemImage: "text.alignleft") {
              namesMode = .original
              showsNames = true
            }
            .disabled(nodes(for: .original).isEmpty)

            Button(L10n.tr("打开实时日志"), systemImage: "doc.text") {
              showsLogs = true
            }

            if onRefresh != nil {
              Divider()
              Button(L10n.tr("重新拉取预览"), systemImage: "arrow.clockwise") {
                Task { await refresh() }
              }
              .disabled(isRefreshing)
            }
          } label: {
            if isRefreshing {
              ProgressView()
                .controlSize(.small)
            } else {
              Image(systemName: "ellipsis")
            }
          }
          .accessibilityLabel(L10n.tr("预览更多操作"))
          .accessibilityIdentifier("预览更多操作")
        }
      }
      .sheet(item: $selectedNode) { node in
        NodeInfoPanelSheet(
          node: node.value,
          title: PreviewNodeComparison.name(of: node.value),
          store: store
        )
      }
      .sheet(isPresented: $showsNames) {
        PreviewNodeNamesSheet(mode: namesMode, nodes: nodes(for: namesMode))
      }
      .sheet(isPresented: $showsLogs) {
        BackendLogsSheet()
      }
      .alert(
        L10n.tr("刷新预览失败"),
        isPresented: Binding(
          get: { refreshError != nil },
          set: { if !$0 { refreshError = nil } }
        )
      ) {
        Button(L10n.tr("好"), role: .cancel) {}
      } message: {
        Text(refreshError ?? "")
      }
    }
  }

  @ViewBuilder
  private var retainedContent: some View {
    if filteredPairs.isEmpty {
      EmptyStateCard(
        systemImage: searchText.isEmpty ? "rectangle.stack.badge.minus" : "magnifyingglass",
        title: searchText.isEmpty ? L10n.tr("没有保留节点") : L10n.tr("没有匹配的节点"),
        message: searchText.isEmpty
          ? L10n.tr("当前操作链处理后没有保留任何节点。")
          : L10n.tr("请调整搜索关键词重试。"),
        actionTitle: searchText.isEmpty ? nil : L10n.tr("清除搜索"),
        action: searchText.isEmpty ? nil : { searchText = "" }
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.top, 16)
      .plainRow()
    } else {
      Section {
        ForEach(filteredPairs) { pair in
          nodeCardRow(
            node: pair.processed,
            originalName: pair.original.map(PreviewNodeComparison.name(of:)),
            index: pair.index,
            mode: .processed
          )
          .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          text: Text(L10n.tr("保留节点")),
          count: filteredPairs.count
        ) {
          Text(verbatim: comparison.remainSummary)
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.faint)
            .accessibilityIdentifier("保留节点摘要")
            .accessibilityValue(comparison.remainSummary)
        }
        .listRowInsets(EdgeInsets())
      }
    }
  }

  @ViewBuilder
  private var filteredContent: some View {
    if filteredRemoved.isEmpty {
      EmptyStateCard(
        systemImage: searchText.isEmpty ? "checkmark.circle" : "magnifyingglass",
        title: searchText.isEmpty ? L10n.tr("没有被过滤的节点") : L10n.tr("没有匹配的已过滤节点"),
        message: searchText.isEmpty
          ? L10n.tr("所有原始节点均已保留。")
          : L10n.tr("请调整搜索关键词重试。"),
        tone: searchText.isEmpty ? .ok : .neutral,
        actionTitle: searchText.isEmpty ? nil : L10n.tr("清除搜索"),
        action: searchText.isEmpty ? nil : { searchText = "" }
      )
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.top, 16)
      .plainRow()
    } else {
      Section {
        ForEach(filteredRemoved) { entry in
          nodeCardRow(
            node: entry.value,
            originalName: nil,
            index: entry.index,
            mode: .original
          )
          .plainRow()
        }
      } header: {
        SubStoreSectionTitle(
          text: Text(L10n.tr("已过滤节点")),
          count: filteredRemoved.count
        ) {
          Text(verbatim: comparison.filteredSummary)
            .font(SubStoreTypography.facts)
            .monospacedDigit()
            .foregroundStyle(SubStorePalette.faint)
            .accessibilityIdentifier("过滤节点摘要")
            .accessibilityValue(comparison.filteredSummary)
        }
        .listRowInsets(EdgeInsets())
      }
    }
  }

  /// 原生两行高可读对比卡片：协议标签 + 处理后节点名 +（可选删除线原名）+ 等宽 `server:port` + 活跃能力微标。
  private func nodeCardRow(
    node: JSONValue,
    originalName: String?,
    index: Int,
    mode: Mode
  ) -> some View {
    let displayName = PreviewNodeComparison.name(of: node)
    let protocolType = PreviewNodeComparison.type(of: node).uppercased()
    let endpoint = PreviewNodeComparison.endpoint(of: node)
    let activeBadges = capabilityBadges(for: node)
    let renamedFrom: String? =
      if showsOriginalNameDiff, let originalName, originalName != displayName {
        originalName
      } else {
        nil
      }

    return Button {
      selectedNode = NodePresentation(index: index, mode: mode, value: node)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          KindTag(verbatim: protocolType)
          Text(verbatim: displayName)
            .font(SubStoreTypography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "chevron.right")
            .font(SubStoreTypography.icon(12, .semibold))
            .foregroundStyle(SubStorePalette.faint)
        }

        if let renamedFrom {
          Text(verbatim: renamedFrom)
            .font(SubStoreTypography.pill)
            .strikethrough(true, color: SubStorePalette.faint)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
        }

        HStack(alignment: .center, spacing: 6) {
          Text(verbatim: endpoint.isEmpty ? L10n.tr("无地址信息") : endpoint)
            .font(SubStoreTypography.code)
            .foregroundStyle(SubStorePalette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer(minLength: 6)

          if !activeBadges.isEmpty {
            HStack(spacing: 4) {
              ForEach(activeBadges, id: \.self) { badge in
                KindTag(verbatim: badge)
              }
            }
          }
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.flatListHorizontal)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("对比节点-\(mode.rawValue)-\(index)")
  }

  private func capabilityBadges(for node: JSONValue) -> [String] {
    var badges: [String] = []
    if PreviewNodeComparison.flag(["udp"], in: node) { badges.append("UDP") }
    if PreviewNodeComparison.flag(["tfo", "fast-open"], in: node) { badges.append("TFO") }
    if PreviewNodeComparison.flag(["skip-cert-verify"], in: node) { badges.append("SCERT") }
    if PreviewNodeComparison.flag(["aead"], in: node) { badges.append("AEAD") }
    return badges
  }

  private func matches(_ node: JSONValue, keyword: String) -> Bool {
    PreviewNodeComparison.name(of: node).localizedCaseInsensitiveContains(keyword)
      || PreviewNodeComparison.type(of: node).localizedCaseInsensitiveContains(keyword)
      || PreviewNodeComparison.endpoint(of: node).localizedCaseInsensitiveContains(keyword)
  }

  private func nodes(for mode: Mode) -> [JSONValue] {
    let value = mode == .original ? result.original : result.processed
    if case .array(let values) = value { return values }
    return []
  }

  private func refresh() async {
    guard let onRefresh else { return }
    isRefreshing = true
    defer { isRefreshing = false }
    do {
      result = try await onRefresh()
    } catch is CancellationError {
      return
    } catch {
      refreshError = error.localizedDescription
    }
  }
}

private struct NodePresentation: Identifiable {
  let index: Int
  let mode: SubscriptionPreviewView.Mode
  let value: JSONValue
  var id: String { "\(mode.rawValue)-\(index)" }
}
