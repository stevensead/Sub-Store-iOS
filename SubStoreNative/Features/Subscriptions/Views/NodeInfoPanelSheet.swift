import SwiftUI
import UIKit

/// 节点详情面板（迁移至 Phase 1 `FittedSheet(desk: true)` + `SubStoreSegmented`，彻底清除 `.ultraThinMaterial` 与局部 `AppBanner`）。
struct NodeInfoPanelSheet: View {
  enum Tab: String, CaseIterable, Identifiable {
    case overview
    case geoIP
    case json

    var id: Self { self }

    var title: String {
      switch self {
      case .overview: L10n.tr("概览")
      case .geoIP: "GeoIP"
      case .json: "JSON"
      }
    }
  }

  @Environment(AppNotificationCenter.self) private var notifications
  let node: JSONValue
  let title: String
  let store: SubscriptionsStore

  @State private var tab = Tab.overview
  @State private var nodeInfo: NodeInfoResult?
  @State private var errorMessage: String?
  @State private var loadRequestID = 0
  @State private var jsonSearchText = ""
  @State private var wrapsJSONLines = true

  var body: some View {
    FittedSheet(desk: true) {
      VStack(spacing: 0) {
        SheetHeader(
          title: Text(verbatim: title),
          note: Text(verbatim: headerSubtitle)
        ) {
          SheetCloseButton()
        }

        SubStoreSegmented(
          selection: $tab,
          options: Tab.allCases
        ) { item in
          Text(verbatim: item.title)
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
        .padding(.bottom, 10)
        .accessibilityIdentifier("节点详情分段")
      }
    } content: {
      Group {
        switch tab {
        case .overview:
          overviewContent
        case .geoIP:
          geoIPContent
        case .json:
          jsonContent
        }
      }
      .padding(.horizontal, SubStoreMetrics.Spacing.formHorizontalMargin)
      .padding(.bottom, 20)
    }
    .task(id: loadRequestID) {
      await loadNodeInfo()
    }
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
  }

  private var headerSubtitle: String {
    let type = PreviewNodeComparison.type(of: node).uppercased()
    let endpoint = PreviewNodeComparison.endpoint(of: node)
    return endpoint.isEmpty ? type : "\(type) · \(endpoint)"
  }

  // MARK: - 面板 1：概览与二维码

  private var overviewContent: some View {
    VStack(alignment: .leading, spacing: 14) {
      overviewCoreCard

      if let shareURL = nodeInfo?.shareURL, !shareURL.isEmpty {
        shareQRCodeCard(shareURL)
      }

      if !nodeRows.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("扩展字段"))
            .font(SubStoreTypography.section)
            .foregroundStyle(SubStorePalette.ink3)
            .padding(.horizontal, 12)

          groupedRowsCard(nodeRows)
        }
      }
    }
    .accessibilityIdentifier("节点原始信息")
  }

  private var overviewCoreCard: some View {
    let flags = capabilityFlags
    let rows: [(String, String)] = [
      (L10n.tr("节点名称"), PreviewNodeComparison.name(of: node)),
      (L10n.tr("协议类型"), PreviewNodeComparison.type(of: node).uppercased()),
      (L10n.tr("服务器与端口"), PreviewNodeComparison.endpoint(of: node).nilIfEmpty ?? L10n.tr("未提供")),
    ]

    return VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        let isFirst = index == 0
        let isLast = flags.isEmpty && index == rows.count - 1
        keyValueRow(key: row.0, value: row.1, first: isFirst, last: isLast)
      }
      if !flags.isEmpty {
        HStack {
          Text(L10n.tr("特性支持"))
            .font(SubStoreTypography.body)
            .foregroundStyle(SubStorePalette.ink)
          Spacer(minLength: 8)
          HStack(spacing: 5) {
            ForEach(flags, id: \.self) { flag in
              KindTag(verbatim: flag)
            }
          }
        }
        .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
        .padding(.vertical, 12)
        .background(FormCardSlice(first: false, last: true))
      }
    }
  }

  private func shareQRCodeCard(_ shareURL: String) -> some View {
    VStack(spacing: 12) {
      QRCodeImage(
        value: shareURL,
        maximumDimension: 180,
        accessibilityLabel: L10n.tr("节点链接二维码")
      )

      Text(verbatim: shareURL)
        .font(SubStoreTypography.code)
        .foregroundStyle(SubStorePalette.ink2)
        .textSelection(.enabled)
        .lineLimit(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .subStoreCodeSurface(
          in: RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.regularTile, style: .continuous),
          showsBorder: false
        )

      HStack(spacing: 10) {
        Button {
          UIPasteboard.general.string = shareURL
          notifications.show(title: L10n.tr("节点链接已复制"), kind: .success, channel: "node.copy")
        } label: {
          Label(L10n.tr("复制链接"), systemImage: "doc.on.doc")
        }
        .buttonStyle(.primary(.regular, fill: true))

        ShareLink(item: shareURL) {
          Label(L10n.tr("系统分享"), systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }
    }
    .frame(maxWidth: .infinity)
    .subStoreCard(padding: 16)
  }

  // MARK: - 面板 2：GeoIP 归属

  private var geoIPContent: some View {
    ZStack {
      if let nodeInfo {
        VStack(alignment: .leading, spacing: 14) {
          if networkRows.isEmpty {
            EmptyStateCard(
              systemImage: "globe",
              title: L10n.tr("暂无 GeoIP 归属信息"),
              message: L10n.tr("后端未返回该节点的归属与网络探测字段。")
            )
          } else {
            groupedRowsCard(networkRows)
          }

          if let shareURL = nodeInfo.shareURL, !shareURL.isEmpty {
            shareQRCodeCard(shareURL)
          }
        }
        .accessibilityIdentifier("节点网络信息内容")
        .transition(.opacity)
      } else if let errorMessage {
        EmptyStateCard(
          systemImage: "exclamationmark.triangle",
          title: L10n.tr("GeoIP 查询失败"),
          message: "\(errorMessage)",
          tone: .bad,
          actionTitle: L10n.tr("重试"),
          actionSystemImage: "arrow.clockwise"
        ) {
          loadRequestID += 1
        }
        .accessibilityIdentifier("重试节点网络信息")
        .transition(.opacity)
      } else {
        SubStoreSheetRowsSkeleton(
          rowCount: 4,
          accessibilityLabelText: L10n.tr("正在查询节点 GeoIP 信息")
        )
        .transition(.opacity)
      }
    }
    .subStoreContentReveal(value: nodeInfo != nil ? 2 : (errorMessage != nil ? 1 : 0))
  }

  // MARK: - 面板 3：JSON 源码

  private var jsonContent: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        SubStoreSearchField(L10n.tr("搜索 JSON 字段或值"), text: $jsonSearchText, desk: true)

        Button {
          wrapsJSONLines.toggle()
        } label: {
          Image(systemName: wrapsJSONLines ? "text.word.spacing" : "arrow.left.and.right.text.vertical")
            .font(SubStoreTypography.icon(15, .medium))
            .foregroundStyle(SubStorePalette.ink2)
            .frame(width: 38, height: 38)
            .background(SubStorePalette.selected, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(wrapsJSONLines ? L10n.tr("切换为横向滚动") : L10n.tr("切换为自动换行"))

        Button {
          UIPasteboard.general.string = formattedNode
          notifications.show(title: L10n.tr("JSON 已复制"), kind: .success, channel: "node.copy")
        } label: {
          Label(L10n.tr("复制 JSON"), systemImage: "doc.on.doc")
        }
        .buttonStyle(.primary(.regular))
        .accessibilityIdentifier("复制 JSON")
      }

      SubStoreCodeView(
        text: filteredJSON,
        language: .json,
        searchQuery: jsonSearchText,
        wrapsLines: wrapsJSONLines,
        contentAccessibilityIdentifier: "节点 JSON 内容"
      )
      .frame(minHeight: 260, maxHeight: 420)
      .clipShape(RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.option, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: SubStoreMetrics.Radius.option, style: .continuous)
          .strokeBorder(SubStorePalette.line, lineWidth: SubStoreMetrics.Size.hairline)
      }
    }
  }

  // MARK: - 辅助切片与数据

  private func groupedRowsCard(_ rows: [NodeInfoPanelRow]) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
        keyValueRow(
          key: row.key,
          value: NodeInfoPanelContract.displayText(for: row.value),
          first: index == 0,
          last: index == rows.count - 1
        )
      }
    }
  }

  private func keyValueRow(
    key: String,
    value: String,
    first: Bool,
    last: Bool
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(verbatim: key)
        .font(SubStoreTypography.body)
        .foregroundStyle(SubStorePalette.ink)
        .layoutPriority(1)
      Spacer(minLength: 8)
      Text(verbatim: value)
        .font(SubStoreTypography.code)
        .foregroundStyle(SubStorePalette.ink2)
        .multilineTextAlignment(.trailing)
        .textSelection(.enabled)
    }
    .padding(.horizontal, SubStoreMetrics.Spacing.formCardInnerHorizontal)
    .padding(.vertical, 12)
    .background(FormCardSlice(first: first, last: last))
    .overlay(alignment: .bottom) {
      if !last {
        Rectangle()
          .fill(SubStorePalette.line)
          .frame(height: SubStoreMetrics.Size.hairline)
          .padding(.leading, SubStoreMetrics.Spacing.formCardInnerHorizontal)
      }
    }
  }

  private var capabilityFlags: [String] {
    var result: [String] = []
    if PreviewNodeComparison.flag(["udp"], in: node) { result.append("UDP") }
    if PreviewNodeComparison.flag(["tfo", "fast-open"], in: node) { result.append("TFO") }
    if PreviewNodeComparison.flag(["skip-cert-verify"], in: node) { result.append("SCERT") }
    if PreviewNodeComparison.flag(["aead"], in: node) { result.append("AEAD") }
    return result
  }

  private var nodeRows: [NodeInfoPanelRow] {
    NodeInfoPanelContract.nodeRows(from: node)
  }

  private var networkRows: [NodeInfoPanelRow] {
    guard let nodeInfo else { return [] }
    return NodeInfoPanelContract.networkRows(from: nodeInfo.info)
  }

  private var formattedNode: String {
    NodeInfoPanelContract.formatted(node, pretty: true)
  }

  private var filteredJSON: String {
    NodeInfoPanelContract.filteredJSON(for: node, query: jsonSearchText)
  }

  private func loadNodeInfo() async {
    nodeInfo = nil
    errorMessage = nil
    do {
      nodeInfo = try await store.nodeInfo(node)
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

private extension String {
  var nilIfEmpty: String? {
    isEmpty ? nil : self
  }
}
