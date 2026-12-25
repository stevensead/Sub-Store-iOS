import Foundation

struct SubscriptionProcess: Codable, Equatable, Sendable, Identifiable {
  var type: String
  var id: String?
  var customName: String?
  var args: JSONValue?
  var disabled: Bool?
}

enum SubscriptionSource: String, Codable, CaseIterable, Sendable {
  case remote
  case local

  var title: String {
    switch self {
    case .remote: L10n.tr("远程订阅")
    case .local: L10n.tr("本地订阅")
    }
  }
}

enum ImageFitMode: String, Codable, CaseIterable, Sendable {
  case contain
  case cover
  case fill
  case none
  case scaleDown = "scale-down"
  case inherit = "__inherit__"

  static var allCases: [ImageFitMode] {
    [.contain, .cover, .fill, .none, .scaleDown]
  }

  var title: String {
    switch self {
    case .contain: L10n.tr("完整显示")
    case .cover: L10n.tr("裁剪填充")
    case .fill: L10n.tr("拉伸填充")
    case .none: L10n.tr("原始尺寸")
    case .scaleDown: L10n.tr("自动缩小")
    case .inherit: L10n.tr("跟随全局设置")
    }
  }

  var resourceOverride: ImageFitMode? {
    self == .inherit ? nil : self
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let rawValue = try container.decode(String.self)
    self = ImageFitMode(rawValue: rawValue) ?? .inherit
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

struct Subscription: Codable, Equatable, Sendable, Identifiable {
  var id: String { name }

  var name: String
  var content: String?
  var displayName: String?
  var remark: String?
  var url: String?
  var source: SubscriptionSource
  var icon: String?
  var isIconColor: Bool?
  var iconFit: ImageFitMode?
  var ua: String?
  var passThroughUA: Bool?
  var mergeSources: String?
  var noCache: Bool?
  var noFlow: Bool?
  var subUserinfo: String?
  var proxy: String?
  var tag: [String]?
  var agePublicKey: String?
  var ignoreFailedRemoteSub: JSONValue?
  var process: [SubscriptionProcess]

  enum CodingKeys: String, CodingKey {
    case name, content, displayName, remark, url, source, icon, isIconColor, iconFit, ua
    case passThroughUA, mergeSources, noCache, noFlow, subUserinfo, proxy, tag, process
    case agePublicKey = "age-public-key"
    case ignoreFailedRemoteSub
  }

  /// 是否参与远程流量查询（与前端 `getFlowsUrlList.ts` 对齐）：
  /// - `noFlow == true` 时一律跳过；
  /// - 纯本地订阅（`source == .local` 且 `mergeSources` 非 `localFirst`/`remoteFirst`）跳过；
  /// - 远程订阅或启用远程合并来源的本地订阅参与流量查询。
  var supportsRemoteFlowQuery: Bool {
    guard noFlow != true else { return false }
    let mergesRemote = mergeSources == "localFirst" || mergeSources == "remoteFirst"
    return source == .remote || mergesRemote
  }
}

extension Subscription {
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    content = try container.decodeIfPresent(String.self, forKey: .content)
    displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
    remark = try container.decodeIfPresent(String.self, forKey: .remark)
    url = try container.decodeIfPresent(String.self, forKey: .url)
    source = try container.decode(SubscriptionSource.self, forKey: .source)
    icon = try container.decodeIfPresent(String.self, forKey: .icon)
    isIconColor = try container.decodeIfPresent(Bool.self, forKey: .isIconColor)
    iconFit = try container.decodeIfPresent(ImageFitMode.self, forKey: .iconFit)
    ua = try container.decodeIfPresent(String.self, forKey: .ua)
    passThroughUA = try container.decodeIfPresent(Bool.self, forKey: .passThroughUA)
    mergeSources = try container.decodeIfPresent(String.self, forKey: .mergeSources)
    noCache = try container.decodeIfPresent(Bool.self, forKey: .noCache)
    noFlow = try container.decodeIfPresent(Bool.self, forKey: .noFlow)
    subUserinfo = try container.decodeIfPresent(String.self, forKey: .subUserinfo)
    proxy = try container.decodeIfPresent(String.self, forKey: .proxy)
    tag = try container.decodeFlexibleTagsIfPresent(forKey: .tag)
    agePublicKey = try container.decodeIfPresent(String.self, forKey: .agePublicKey)
    ignoreFailedRemoteSub = try container.decodeIfPresent(
      JSONValue.self,
      forKey: .ignoreFailedRemoteSub
    )
    process = (try container.decodeIfPresent([SubscriptionProcess].self, forKey: .process)) ?? []
  }
}

struct Collection: Codable, Equatable, Sendable, Identifiable {
  var id: String { name }

  var name: String
  var displayName: String?
  var remark: String?
  var process: [SubscriptionProcess]
  var subscriptions: [String]
  var subscriptionTags: [String]?
  var firstSubFlow: Bool?
  var noFlow: Bool?
  var subUserinfo: String?
  var proxy: String?
  var icon: String?
  var isIconColor: Bool?
  var iconFit: ImageFitMode?
  var tag: [String]?
  var agePublicKey: String?

  enum CodingKeys: String, CodingKey {
    case name, displayName, remark, process, subscriptions, subscriptionTags, firstSubFlow, noFlow
    case subUserinfo, proxy, icon, isIconColor, iconFit, tag
    case agePublicKey = "age-public-key"
  }
}

extension Collection {
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
    remark = try container.decodeIfPresent(String.self, forKey: .remark)
    process = (try container.decodeIfPresent([SubscriptionProcess].self, forKey: .process)) ?? []
    subscriptions = (try container.decodeIfPresent([String].self, forKey: .subscriptions)) ?? []
    subscriptionTags = try container.decodeFlexibleTagsIfPresent(forKey: .subscriptionTags)
    firstSubFlow = try container.decodeIfPresent(Bool.self, forKey: .firstSubFlow)
    noFlow = try container.decodeIfPresent(Bool.self, forKey: .noFlow)
    subUserinfo = try container.decodeIfPresent(String.self, forKey: .subUserinfo)
    proxy = try container.decodeIfPresent(String.self, forKey: .proxy)
    icon = try container.decodeIfPresent(String.self, forKey: .icon)
    isIconColor = try container.decodeIfPresent(Bool.self, forKey: .isIconColor)
    iconFit = try container.decodeIfPresent(ImageFitMode.self, forKey: .iconFit)
    tag = try container.decodeFlexibleTagsIfPresent(forKey: .tag)
    agePublicKey = try container.decodeIfPresent(String.self, forKey: .agePublicKey)
  }
}

struct SubscriptionFlow: Codable, Hashable, Sendable {
  struct Usage: Codable, Hashable, Sendable {
    let upload: Int64
    let download: Int64
  }

  let planName: String?
  let appURL: String?
  let remainingDays: Int?
  let expires: Int64?
  let total: Int64
  let usage: Usage

  enum CodingKeys: String, CodingKey {
    case planName, remainingDays, expires, total, usage
    case appURL = "appUrl"
  }

  var fractionUsed: Double? {
    guard total > 0 else { return nil }
    return min(max(Double(usage.upload + usage.download) / Double(total), 0), 1)
  }

  /// 剩余流量比例（`0...1`），用于卡片进度背景从左向右填充。
  var remainingFraction: Double? {
    guard let fractionUsed else { return nil }
    return min(max(1 - fractionUsed, 0), 1)
  }

  /// 兼容 10 位秒级与 13 位毫秒级时间戳的过期日期。
  var expiresDate: Date? {
    expires.map(SubStoreTimestamp.date(from:))
  }

  var summary: String {
    let used = SubStoreByteFormatter.string(fromByteCount: usage.upload + usage.download)
    let totalText = SubStoreByteFormatter.string(fromByteCount: total)
    guard let date = expiresDate else { return "\(used) / \(totalText)" }
    let formattedDate = date.formatted(
      Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale)
    )
    return "\(used) / \(totalText) · \(formattedDate)"
  }
}

enum FlowState: Hashable, Sendable {
  case loading
  case available(SubscriptionFlow)
  case unavailable
  case failed
}

struct SubscriptionPreviewResult: Codable, Sendable, Equatable {
  let original: JSONValue
  let processed: JSONValue
}

struct NodeInfoResult: Codable, Sendable, Equatable {
  let shareURL: String?
  let info: JSONValue

  enum CodingKeys: String, CodingKey {
    case shareURL = "shareUrl"
    case info
  }
}
