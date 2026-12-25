import Foundation

enum ShareResourceType: Hashable, Sendable {
  case subscription
  case collection
  case file
  case unknown(String)

  static let knownCases: [ShareResourceType] = [.subscription, .collection, .file]

  init(rawValue: String) {
    switch rawValue {
    case "sub": self = .subscription
    case "col": self = .collection
    case "file": self = .file
    default: self = .unknown(rawValue)
    }
  }

  var rawValue: String {
    switch self {
    case .subscription: "sub"
    case .collection: "col"
    case .file: "file"
    case .unknown(let value): value
    }
  }

  var title: String {
    switch self {
    case .subscription: L10n.tr("单条订阅")
    case .collection: L10n.tr("组合订阅")
    case .file: L10n.tr("文件")
    case .unknown(let value): value.isEmpty ? L10n.tr("未知来源") : L10n.tr("未知类型（%@）", value)
    }
  }

  var systemImage: String {
    switch self {
    case .subscription: "link"
    case .collection: "atom"
    case .file: "doc.text"
    case .unknown: "questionmark.folder"
    }
  }
}

extension ShareResourceType: Codable {
  init(from decoder: Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

enum ShareExpirationMode: Hashable, Sendable {
  case forever
  case duration
  case dateTime
  case count
  case unknown(String)

  static let editorCases: [ShareExpirationMode] = [.duration, .dateTime, .count]

  var rawValue: String? {
    switch self {
    case .forever: nil
    case .duration: "duration"
    case .dateTime: "datetime"
    case .count: "count"
    case .unknown(let value): value
    }
  }

  var title: String {
    switch self {
    case .forever: L10n.tr("永不过期")
    case .duration: L10n.tr("按时长")
    case .dateTime: L10n.tr("按日期时间")
    case .count: L10n.tr("按次数")
    case .unknown(let value): value.isEmpty ? L10n.tr("未知") : L10n.tr("未知（%@）", value)
    }
  }
}

extension ShareExpirationMode: Codable {
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    guard !container.decodeNil() else {
      self = .forever
      return
    }
    let value = try container.decode(String.self)
    switch value {
    case "duration": self = .duration
    case "datetime": self = .dateTime
    case "count": self = .count
    default: self = .unknown(value)
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    if let rawValue {
      try container.encode(rawValue)
    } else {
      try container.encodeNil()
    }
  }
}

enum ShareExpirationUnit: Hashable, Identifiable, Sendable {
  case day
  case month
  case season
  case year
  case lifetime
  case unknown(String)

  static let allCases: [ShareExpirationUnit] = [.day, .month, .season, .year, .lifetime]
  static let timedCases: [ShareExpirationUnit] = [.day, .month, .season, .year]

  var id: String { rawValue }

  init(rawValue: String) {
    switch rawValue {
    case "day": self = .day
    case "month": self = .month
    case "season": self = .season
    case "year": self = .year
    case "lifetime": self = .lifetime
    default: self = .unknown(rawValue)
    }
  }

  var rawValue: String {
    switch self {
    case .day: "day"
    case .month: "month"
    case .season: "season"
    case .year: "year"
    case .lifetime: "lifetime"
    case .unknown(let value): value
    }
  }

  var isLifetime: Bool {
    self == .lifetime
  }

  var title: String {
    switch self {
    case .day: L10n.tr("天")
    case .month: L10n.tr("月")
    case .season: L10n.tr("季")
    case .year: L10n.tr("年")
    case .lifetime: L10n.tr("长期有效")
    case .unknown(let value): value.isEmpty ? L10n.tr("未知") : value
    }
  }

  var dayMultiplier: Double? {
    switch self {
    case .day: 1
    case .month: 30
    case .season: 90
    case .year: 365
    case .lifetime, .unknown: nil
    }
  }
}

extension ShareExpirationUnit: Codable {
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    self.init(rawValue: try container.decode(String.self))
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

struct ShareRecord: Codable, Equatable, Sendable, Identifiable {
  var id: String {
    "\(type.rawValue)-\(name)-\(token ?? "missing-token")"
  }

  var type: ShareResourceType
  var name: String
  var displayName: String?
  var remark: String?
  var tag: [String]?
  var icon: String?
  var isIconColor: Bool?
  var iconFit: ImageFitMode?
  var token: String?
  var agePublicKey: String?
  var mode: ShareExpirationMode?
  var expiresIn: String?
  var expiresValue: String?
  var expiresUnit: ShareExpirationUnit?
  var expiresAt: Int64?
  var exp: Int64?
  var count: Int?
  var usedCount: Int?
  var createdAt: Int64?

  enum CodingKeys: String, CodingKey {
    case type, name, displayName, remark, tag, icon, isIconColor, iconFit, token, mode
    case expiresIn, expiresValue, expiresUnit, expiresAt, exp, count, usedCount, createdAt
    case agePublicKey = "age-public-key"
  }

  var displayTitle: String {
    displayName.flatMap { $0.isEmpty ? nil : $0 } ?? name
  }

  var isLifetimeExpiration: Bool {
    mode == .duration && expiresUnit == .lifetime
  }

  var effectiveExpirationMode: ShareExpirationMode {
    if let mode { return mode }
    if count != nil { return .count }
    if exp != nil { return .dateTime }
    if expiresIn != nil || expiresAt != nil || expiresUnit == .lifetime { return .duration }
    return .forever
  }

  var expirationDate: Date? {
    (exp ?? expiresAt).map(SubStoreTimestamp.date(from:))
  }

  var createdDate: Date? {
    createdAt.map(SubStoreTimestamp.date(from:))
  }

  enum ExpirationStatus: Equatable, Sendable {
    case valid
    case expiringSoon
    case expired

    var title: String {
      switch self {
      case .valid: L10n.tr("有效")
      case .expiringSoon: L10n.tr("即将过期")
      case .expired: L10n.tr("已过期")
      }
    }
  }

  var isExpired: Bool {
    if isLifetimeExpiration { return false }
    switch effectiveExpirationMode {
    case .dateTime, .duration:
      return expirationDate.map { $0 <= .now } ?? false
    case .count:
      guard let count else { return false }
      return (usedCount ?? 0) >= count
    default:
      return false
    }
  }

  var expirationStatus: ExpirationStatus {
    if isExpired { return .expired }
    if isLifetimeExpiration { return .valid }
    switch effectiveExpirationMode {
    case .dateTime, .duration:
      if let expirationDate {
        let remaining = expirationDate.timeIntervalSinceNow
        if remaining > 0 && remaining <= 7 * 86_400 {
          return .expiringSoon
        }
      }
      return .valid
    case .count:
      if let count, count > 0 {
        let used = usedCount ?? 0
        if Double(used) / Double(count) >= 0.8 {
          return .expiringSoon
        }
      }
      return .valid
    default:
      return .valid
    }
  }

  var expirationSummary: String {
    if isLifetimeExpiration {
      return L10n.tr("长期有效")
    }
    switch effectiveExpirationMode {
    case .forever:
      return L10n.tr("永不过期")
    case .duration:
      if let expirationDate {
        return L10n.tr("有效至 %@", Self.formattedDate(expirationDate))
      }
      return expiresIn.map { L10n.tr("有效时长 %@", $0) } ?? L10n.tr("按时长失效")
    case .dateTime:
      return expirationDate.map { L10n.tr("有效至 %@", Self.formattedDate($0)) }
        ?? L10n.tr("按日期时间失效")
    case .count:
      return L10n.tr("已使用 %lld / %lld 次", Int64(usedCount ?? 0), Int64(count ?? 0))
    case .unknown(let value):
      return value.isEmpty ? L10n.tr("失效方式未知") : L10n.tr("失效方式：%@", value)
    }
  }

  func publicURL(baseURL: URL) -> URL? {
    publicURL(baseURL: baseURL, target: .universal, options: .init())
  }

  /// 构造带客户端目标与导出参数的公开分享链接：
  /// `{baseURL}/share/{sub|col|file}/{name}?token={token}[&target=...&includeUnsupportedProxy=1&prettyYaml=1&noFlow=true]`
  func publicURL(
    baseURL: URL,
    target: ExportTarget,
    options: SubscriptionDownloadOptions = .init()
  ) -> URL? {
    guard let token, !token.isEmpty else { return nil }
    let pathURL =
      baseURL
      .appending(path: "share", directoryHint: .isDirectory)
      .appending(path: type.rawValue, directoryHint: .isDirectory)
      .appending(path: name, directoryHint: .notDirectory)
    var components = URLComponents(url: pathURL, resolvingAgainstBaseURL: false)
    var items = [URLQueryItem(name: "token", value: token)]
    if type != .file {
      items.append(contentsOf: options.queryItems(for: target))
    }
    components?.queryItems = items
    return components?.url
  }

  private static func formattedDate(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(AppLocalization.currentLocale)
    )
  }
}

extension ShareRecord {
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    type = try container.decode(ShareResourceType.self, forKey: .type)
    name = try container.decode(String.self, forKey: .name)
    displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
    remark = try container.decodeIfPresent(String.self, forKey: .remark)
    tag = try container.decodeFlexibleTagsIfPresent(forKey: .tag)
    icon = try container.decodeIfPresent(String.self, forKey: .icon)
    isIconColor = try container.decodeIfPresent(Bool.self, forKey: .isIconColor)
    iconFit = try container.decodeIfPresent(ImageFitMode.self, forKey: .iconFit)
    token = try container.decodeIfPresent(String.self, forKey: .token)
    agePublicKey = try container.decodeIfPresent(String.self, forKey: .agePublicKey)
    mode = try container.decodeIfPresent(ShareExpirationMode.self, forKey: .mode)
    expiresIn = try container.decodeIfPresent(String.self, forKey: .expiresIn)
    expiresValue = try container.decodeIfPresent(String.self, forKey: .expiresValue)
    expiresUnit = try container.decodeIfPresent(ShareExpirationUnit.self, forKey: .expiresUnit)
    expiresAt = try container.decodeIfPresent(Int64.self, forKey: .expiresAt)
    exp = try container.decodeIfPresent(Int64.self, forKey: .exp)
    count = try container.decodeIfPresent(Int.self, forKey: .count)
    usedCount = try container.decodeIfPresent(Int.self, forKey: .usedCount)
    createdAt = try container.decodeIfPresent(Int64.self, forKey: .createdAt)
  }
}

struct ShareCreationResult: Codable, Equatable, Sendable {
  let token: String
}

enum SharePublicURLError: Error, LocalizedError, Equatable, Sendable {
  case missingBaseURL
  case invalidSecretPath

  var errorDescription: String? {
    switch self {
    case .missingBaseURL:
      L10n.tr("尚未配置后端地址")
    case .invalidSecretPath:
      L10n.tr("SUB_STORE_FRONTEND_BACKEND_PATH 必须以 / 开头，当前分享链接异常，请检查运行环境或在后端配置中设置独立分享地址")
    }
  }
}

/// 严格对齐 Sub-Store 前端 `src/utils/share.ts` 中 `getSharePublicUrl` 的公开分享基址解析规则：
/// 1. 优先使用用户显式配置的 `shareBaseURL`（去末尾 `/`）；
/// 2. 未配置 `shareBaseURL` 时，要求后端返回的 `secretPath` 必须以 `/` 开头，否则拒绝生成公开链接；
/// 3. 若后端地址 `baseURL` 以 `secretPath` 结尾，剥离末尾 `secretPath`，防止将隐藏管理路径（中间 token）泄漏到分享链接、二维码或预览中。
enum SharePublicURLResolver {
  nonisolated static func resolvePublicBaseURL(
    baseURL: URL?,
    shareBaseURL: URL?,
    secretPath: String?
  ) -> Result<URL, SharePublicURLError> {
    if let shareBaseURL {
      let normalized = trimTrailingSlashes(shareBaseURL.absoluteString)
      if let url = URL(string: normalized), !normalized.isEmpty {
        return .success(url)
      }
    }

    guard let baseURL else {
      return .failure(.missingBaseURL)
    }

    let trimmedSecretPath = secretPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard trimmedSecretPath.hasPrefix("/") else {
      return .failure(.invalidSecretPath)
    }

    let normalizedHost = trimTrailingSlashes(baseURL.absoluteString)
    let normalizedSecret =
      trimmedSecretPath == "/" ? "/" : trimTrailingSlashes(trimmedSecretPath)

    let publicHost: String
    if normalizedSecret != "/", normalizedHost.hasSuffix(normalizedSecret) {
      publicHost = String(normalizedHost.dropLast(normalizedSecret.count))
    } else {
      publicHost = normalizedHost
    }

    guard let resolvedURL = URL(string: publicHost), !publicHost.isEmpty else {
      return .failure(.invalidSecretPath)
    }
    return .success(resolvedURL)
  }

  nonisolated private static func trimTrailingSlashes(_ value: String) -> String {
    var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
    while result.hasSuffix("/") {
      result.removeLast()
    }
    return result
  }
}
