import Foundation

struct FileDefinition: Codable, Equatable, Sendable, Identifiable {
  var id: String { name }

  var name: String
  var displayName: String?
  var remark: String?
  var type: String?
  var source: String?
  var content: String?
  var url: String?
  var userAgent: String?
  var proxy: String?
  var mergeSources: String?
  var noCache: Bool?
  var subscriptionInfoURL: String?
  var subscriptionInfoUserAgent: String?
  var ignoreFailedRemoteFile: JSONValue?
  var download: JSONValue?
  var process: [SubscriptionProcess]?
  var tag: [String]?
  var icon: String?
  var isIconColor: Bool?
  var iconFit: ImageFitMode?
  var editorLanguage: String?
  var agePublicKey: String?
  var sourceType: String?
  var sourceName: String?
  var mode: String?
  var includeUnsupportedProxy: Bool?
  var produceType: String?

  enum CodingKeys: String, CodingKey {
    case name, displayName, remark, type, source, content, url, proxy, mergeSources, noCache
    case download, process, tag, icon, isIconColor, iconFit, editorLanguage
    case sourceType, sourceName, mode, includeUnsupportedProxy, produceType
    case userAgent = "ua"
    case subscriptionInfoURL = "subInfoUrl"
    case subscriptionInfoUserAgent = "subInfoUserAgent"
    case ignoreFailedRemoteFile
    case agePublicKey = "age-public-key"
  }

  var normalizedType: FileKind {
    FileKind(rawBackendValue: type)
  }

  var displayTitle: String {
    displayName.flatMap { $0.isEmpty ? nil : $0 } ?? name
  }
}

extension FileDefinition {
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
    remark = try container.decodeIfPresent(String.self, forKey: .remark)
    type = try container.decodeIfPresent(String.self, forKey: .type)
    source = try container.decodeIfPresent(String.self, forKey: .source)
    content = try container.decodeIfPresent(String.self, forKey: .content)
    url = try container.decodeIfPresent(String.self, forKey: .url)
    userAgent = try container.decodeIfPresent(String.self, forKey: .userAgent)
    proxy = try container.decodeIfPresent(String.self, forKey: .proxy)
    mergeSources = try container.decodeIfPresent(String.self, forKey: .mergeSources)
    noCache = try container.decodeIfPresent(Bool.self, forKey: .noCache)
    subscriptionInfoURL = try container.decodeIfPresent(String.self, forKey: .subscriptionInfoURL)
    subscriptionInfoUserAgent = try container.decodeIfPresent(
      String.self,
      forKey: .subscriptionInfoUserAgent
    )
    ignoreFailedRemoteFile = try container.decodeIfPresent(
      JSONValue.self,
      forKey: .ignoreFailedRemoteFile
    )
    download = try container.decodeIfPresent(JSONValue.self, forKey: .download)
    process = try container.decodeIfPresent([SubscriptionProcess].self, forKey: .process)
    tag = try container.decodeFlexibleTagsIfPresent(forKey: .tag)
    icon = try container.decodeIfPresent(String.self, forKey: .icon)
    isIconColor = try container.decodeIfPresent(Bool.self, forKey: .isIconColor)
    iconFit = try container.decodeIfPresent(ImageFitMode.self, forKey: .iconFit)
    editorLanguage = try container.decodeIfPresent(String.self, forKey: .editorLanguage)
    agePublicKey = try container.decodeIfPresent(String.self, forKey: .agePublicKey)
    sourceType = try container.decodeIfPresent(String.self, forKey: .sourceType)
    sourceName = try container.decodeIfPresent(String.self, forKey: .sourceName)
    mode = try container.decodeIfPresent(String.self, forKey: .mode)
    includeUnsupportedProxy = try container.decodeIfPresent(
      Bool.self,
      forKey: .includeUnsupportedProxy
    )
    produceType = try container.decodeIfPresent(String.self, forKey: .produceType)
  }
}

enum FileKind: String, CaseIterable, Identifiable, Sendable {
  case regular = "file"
  case mihomo = "mihomoConfig"

  var id: Self { self }
  var title: String { self == .regular ? L10n.tr("普通文件") : L10n.tr("Mihomo 配置") }
  var systemImage: String { self == .regular ? "doc.text" : "terminal" }

  init(rawBackendValue: String?) {
    switch rawBackendValue {
    case "mihomoConfig", "mihomoProfile":
      self = .mihomo
    default:
      self = .regular
    }
  }
}

enum FileSourceType: String, CaseIterable, Identifiable, Sendable {
  case subscription
  case collection
  case local
  case remote
  case none

  var id: Self { self }

  var title: String {
    switch self {
    case .subscription: L10n.tr("单条订阅")
    case .collection: L10n.tr("组合订阅")
    case .local: L10n.tr("本地文件")
    case .remote: L10n.tr("远程文件")
    case .none: L10n.tr("无")
    }
  }
}

enum EditorLanguage: String, CaseIterable, Identifiable, Sendable {
  case auto
  case json
  case yaml
  case javascript
  case text

  var id: Self { self }
  var title: String {
    switch self {
    case .auto: L10n.tr("自动识别")
    case .json: "JSON"
    case .yaml: "YAML"
    case .javascript: "JavaScript"
    case .text: L10n.tr("纯文本")
    }
  }
}

struct FilePreviewResult: Codable, Equatable, Sendable {
  let original: String?
  let processed: String
}
