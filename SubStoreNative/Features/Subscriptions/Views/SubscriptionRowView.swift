import SwiftUI

/// 订阅与组合订阅统一平铺列表行（Flat App 美学，实现 `Equatable` 降低重绘开销）。
/// 流量文本、右侧 `LimitRing` 与卡片进度背景均拆分为独立单 Key 观察子视图，避免单条流量更新触发整表刷新。
struct SubscriptionRowView: View, Equatable {
  let displayTitle: String
  let rawName: String
  let iconURL: String?
  let isIconColor: Bool
  let iconFit: ImageFitMode
  let fallbackSystemImage: String
  let tags: [String]
  let fallbackCaption: String
  let flowKey: String?
  let flowStates: ObservedByKey<String, FlowState>
  let isPreviewing: Bool
  let isSelectionMode: Bool
  let isSelected: Bool
  let showsQuotaRing: Bool
  let showsQuotaText: Bool
  let usesProgressBackground: Bool

  nonisolated static func == (lhs: SubscriptionRowView, rhs: SubscriptionRowView) -> Bool {
    lhs.displayTitle == rhs.displayTitle
      && lhs.rawName == rhs.rawName
      && lhs.iconURL == rhs.iconURL
      && lhs.isIconColor == rhs.isIconColor
      && lhs.iconFit == rhs.iconFit
      && lhs.fallbackSystemImage == rhs.fallbackSystemImage
      && lhs.tags == rhs.tags
      && lhs.fallbackCaption == rhs.fallbackCaption
      && lhs.flowKey == rhs.flowKey
      && lhs.isPreviewing == rhs.isPreviewing
      && lhs.isSelectionMode == rhs.isSelectionMode
      && lhs.isSelected == rhs.isSelected
      && lhs.showsQuotaRing == rhs.showsQuotaRing
      && lhs.showsQuotaText == rhs.showsQuotaText
      && lhs.usesProgressBackground == rhs.usesProgressBackground
  }

  init(
    subscription: Subscription,
    flowStates: ObservedByKey<String, FlowState>,
    isPreviewing: Bool,
    isSelectionMode: Bool = false,
    isSelected: Bool = false,
    showsQuotaRing: Bool,
    showsQuotaText: Bool = true,
    usesProgressBackground: Bool = false,
    showsCustomIcon: Bool = true,
    defaultIconColor: Bool = true,
    defaultIconFit: ImageFitMode = .contain
  ) {
    let trimmedDisplay = subscription.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.displayTitle = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? subscription.name
    self.rawName = subscription.name
    self.iconURL = showsCustomIcon ? subscription.icon : nil
    self.isIconColor = subscription.isIconColor ?? defaultIconColor
    self.iconFit = subscription.iconFit ?? defaultIconFit
    self.fallbackSystemImage = subscription.source == .remote ? "link" : "doc.plaintext"
    self.tags = orderedUniqueTags([subscription.tag ?? []])
    let trimmedRemark = subscription.remark?.trimmingCharacters(in: .whitespacesAndNewlines)
    if subscription.noFlow == true {
      self.fallbackCaption = L10n.tr("不查询流量")
      self.flowKey = nil
    } else {
      if let trimmedRemark, !trimmedRemark.isEmpty {
        self.fallbackCaption = trimmedRemark
      } else if !subscription.supportsRemoteFlowQuery {
        self.fallbackCaption = L10n.tr("本地订阅")
      } else {
        self.fallbackCaption = subscription.name
      }
      self.flowKey = subscription.supportsRemoteFlowQuery ? subscription.name : nil
    }
    self.flowStates = flowStates
    self.isPreviewing = isPreviewing
    self.isSelectionMode = isSelectionMode
    self.isSelected = isSelected
    self.showsQuotaRing = showsQuotaRing
    self.showsQuotaText = showsQuotaText
    self.usesProgressBackground = usesProgressBackground
  }

  init(
    collection: Collection,
    flowStates: ObservedByKey<String, FlowState>,
    isPreviewing: Bool,
    isSelectionMode: Bool = false,
    isSelected: Bool = false,
    showsQuotaRing: Bool,
    showsQuotaText: Bool = true,
    usesProgressBackground: Bool = false,
    showsCustomIcon: Bool = true,
    defaultIconColor: Bool = true,
    defaultIconFit: ImageFitMode = .contain
  ) {
    let trimmedDisplay = collection.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.displayTitle = (trimmedDisplay?.isEmpty == false ? trimmedDisplay : nil) ?? collection.name
    self.rawName = collection.name
    self.iconURL = showsCustomIcon ? collection.icon : nil
    self.isIconColor = collection.isIconColor ?? defaultIconColor
    self.iconFit = collection.iconFit ?? defaultIconFit
    self.fallbackSystemImage = "square.stack.3d.up"
    self.tags = orderedUniqueTags([collection.tag ?? []])
    let trimmedRemark = collection.remark?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.fallbackCaption =
      (trimmedRemark?.isEmpty == false ? trimmedRemark : nil)
      ?? L10n.tr("%lld 条关联订阅", Int64(collection.subscriptions.count))
    self.flowKey =
      (collection.noFlow != true && collection.firstSubFlow != false)
      ? collection.subscriptions.first
      : nil
    self.flowStates = flowStates
    self.isPreviewing = isPreviewing
    self.isSelectionMode = isSelectionMode
    self.isSelected = isSelected
    self.showsQuotaRing = showsQuotaRing
    self.showsQuotaText = showsQuotaText
    self.usesProgressBackground = usesProgressBackground
  }

  var body: some View {
    rowContent
      .resourceListCardSurface {
        if usesProgressBackground {
          SubscriptionFlowProgressBackground(key: flowKey, flowStates: flowStates)
        } else {
          Color.clear
        }
      }
  }

  private var rowContent: some View {
    HStack(alignment: .center, spacing: SubStoreMetrics.Spacing.rowIconGap) {
      if isSelectionMode {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .font(SubStoreTypography.icon(21, .medium))
          .foregroundStyle(isSelected ? SubStorePalette.control : SubStorePalette.faint)
          .frame(width: 24, height: 24)
      }

      ResourceIconView(
        urlString: iconURL,
        name: displayTitle,
        isIconColor: isIconColor,
        iconFit: iconFit,
        fallbackSystemImage: fallbackSystemImage,
        size: SubStoreMetrics.Size.resourceIconRegular,
        cornerRadius: 10
      )

      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .center, spacing: 6) {
          Text(verbatim: displayTitle)
            .font(SubStoreTypography.rowTitle)
            .foregroundStyle(SubStorePalette.ink)
            .lineLimit(1)

          if !tags.isEmpty {
            ResourceCardTagStrip(tags: tags)
          } else {
            Spacer(minLength: 4)
          }

          if !isPreviewing, showsQuotaRing, let flowKey {
            SubscriptionFlowCornerRing(key: flowKey, flowStates: flowStates)
          }
        }
        .padding(.vertical, SubStoreMetrics.Spacing.lineHeightTitlePad)

        SubscriptionFlowCaption(
          key: showsQuotaText ? flowKey : nil,
          flowStates: flowStates,
          fallbackText: fallbackCaption,
          showsFailureNotice: usesProgressBackground
        )
        .padding(.vertical, SubStoreMetrics.Spacing.lineHeightFactsPad)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if isPreviewing {
        ProgressView()
          .controlSize(.small)
          .tint(SubStorePalette.control)
          .frame(width: 24, height: 24)
      }
    }
  }
}

/// 独立单 Key 观察的卡片剩余流量背景进度层：
/// - 严格按剩余流量比例 `remainingFraction = clamp(1 - fractionUsed, 0, 1)` 从左向右填充；
/// - 仅监听目标 `key` 的 `FlowState`，百条订阅列表滚动与回流更新零卡顿；
/// - 三档配色：正常（>30%）柔和蓝、预警（15%–30%）柔和琥珀、告急（<15%）柔和警示红；无流量/本地订阅不填充。
struct SubscriptionFlowProgressBackground: View {
  let key: String?
  let flowStates: ObservedByKey<String, FlowState>

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let state = key.flatMap { flowStates[$0] }
    let remaining: Double? =
      if case .available(let flow) = state {
        flow.remainingFraction
      } else {
        nil
      }

    ZStack(alignment: .leading) {
      Color.clear

      if let remaining, remaining > 0 {
        GeometryReader { proxy in
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Self.fillColor(forRemainingFraction: remaining))
            .frame(width: max(0, proxy.size.width * remaining), height: proxy.size.height)
            .animation(
              reduceMotion ? nil : .easeOut(duration: SubStoreMetrics.Motion.progressDuration),
              value: remaining
            )
        }
      }
    }
  }

  /// 按剩余流量比例返回三档柔和填充色（`>30%` 正常蓝、`15%–30%` 琥珀预警、`<15%` 红色告急）。
  static func fillColor(forRemainingFraction remaining: Double) -> Color {
    if remaining < 0.15 {
      return SubStorePalette.progressFillBad
    }
    if remaining <= 0.30 {
      return SubStorePalette.progressFillWarn
    }
    return SubStorePalette.progressFillOk
  }
}

/// 独立单 Key 观察的流量副文子视图：仅在目标 `key` 的 `FlowState` 变化时局部重绘。
struct SubscriptionFlowCaption: View {
  let key: String?
  let flowStates: ObservedByKey<String, FlowState>
  let fallbackText: String
  var showsFailureNotice = false

  var body: some View {
    let state = key.flatMap { flowStates[$0] }
    Text(verbatim: caption(for: state))
      .font(SubStoreTypography.facts)
      .monospacedDigit()
      .foregroundStyle(SubStorePalette.ink3)
      .lineLimit(1)
  }

  private func caption(for state: FlowState?) -> String {
    switch state {
    case .available(let flow):
      return Self.formatFlowSummary(flow)
    case .loading:
      return L10n.tr("正在获取流量…")
    case .failed:
      return showsFailureNotice ? L10n.tr("流量信息获取失败") : fallbackText
    case .unavailable, nil:
      return fallbackText
    }
  }

  static func formatFlowSummary(_ flow: SubscriptionFlow) -> String {
    let used = SubStoreByteFormatter.string(fromByteCount: flow.usage.upload + flow.usage.download)
    let total = SubStoreByteFormatter.string(fromByteCount: flow.total)
    var parts = ["\(used) / \(total)"]
    if let days = flow.remainingDays {
      parts.append(L10n.tr("剩 %lld 天", Int64(days)))
    } else if let date = flow.expiresDate {
      parts.append(
        date.formatted(
          Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale)
        )
      )
    }
    if let planName = flow.planName?.trimmingCharacters(in: .whitespacesAndNewlines),
      !planName.isEmpty
    {
      parts.append(planName)
    }
    return parts.joined(separator: " · ")
  }
}

/// 独立单 Key 观察的卡片右上角三档 `LimitRing`（18pt）+ 等宽百分比：`<70%` 蓝、`70–89%` 琥珀、`>=90%` 红。
private struct SubscriptionFlowCornerRing: View {
  let key: String
  let flowStates: ObservedByKey<String, FlowState>

  var body: some View {
    if case .available(let flow) = flowStates[key], let fraction = flow.fractionUsed {
      let level = QuotaLevel.level(forFraction: fraction)
      let percent = Int((fraction * 100).rounded())
      HStack(spacing: 5) {
        Text(verbatim: "\(percent)%")
          .font(SubStoreTypography.scaled(11.5, .semibold, relativeTo: .caption2))
          .monospacedDigit()
          .foregroundStyle(level == .ok ? SubStorePalette.ink2 : level.textColor)
        LimitRing(fraction: fraction, level: level, size: 18)
      }
      .fixedSize()
    }
  }
}
