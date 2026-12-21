import Foundation

enum ResourceImportKind: Equatable, Sendable {
  case subscriptions
  case files
  case backup
}

enum ResourceImportClassifier {
  private static let backupFilenameMarkers = [
    "backup",
    "sub-store_data",
    "sub-store-data",
  ]

  private static let backupRootKeys: Set<String> = [
    "settings",
    "subs",
    "collections",
    "files",
    "artifacts",
    "shares",
  ]

  static func classify(data: Data, filename: String) -> ResourceImportKind {
    if isBackupFilename(filename) {
      return .backup
    }
    if let object = decodeJSONObject(from: data) {
      return classifyJSONObject(object)
    }
    if let base64JSON = decodeBase64JSONObject(from: data),
      let dictionary = base64JSON as? [String: Any],
      isBackupDictionary(dictionary)
    {
      return .backup
    }
    return .files
  }

  private static func isBackupFilename(_ filename: String) -> Bool {
    backupFilenameMarkers.contains { marker in
      filename.localizedCaseInsensitiveContains(marker)
    }
  }

  private static func classifyJSONObject(_ object: Any) -> ResourceImportKind {
    if let dictionary = object as? [String: Any] {
      if isBackupDictionary(dictionary) {
        return .backup
      }
      return isFileDefinition(dictionary) ? .files : .subscriptions
    }
    if let items = object as? [[String: Any]],
      items.contains(where: isFileDefinition)
    {
      return .files
    }
    return .subscriptions
  }

  private static func isBackupDictionary(_ dictionary: [String: Any]) -> Bool {
    if backupRootKeys.contains(where: { dictionary[$0] != nil }) {
      return true
    }
    if let subscriptions = dictionary["subscriptions"] {
      // 组合订阅定义包含 `name: String` 与 `subscriptions: [String]`，其余情况视为备份快照。
      if dictionary["name"] is String, subscriptions is [String] {
        return false
      }
      return true
    }
    return false
  }

  private static func decodeJSONObject(from data: Data) -> Any? {
    let normalized = strippingUTF8BOM(data)
    return try? JSONSerialization.jsonObject(with: normalized)
  }

  private static func decodeBase64JSONObject(from data: Data) -> Any? {
    guard let raw = String(data: strippingUTF8BOM(data), encoding: .utf8) else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var compact = String()
    compact.reserveCapacity(trimmed.count)
    for scalar in trimmed.unicodeScalars {
      if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        continue
      }
      let isBase64Scalar =
        (scalar.value >= 0x41 && scalar.value <= 0x5A)
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || (scalar.value >= 0x30 && scalar.value <= 0x39)
        || scalar == "+"
        || scalar == "/"
        || scalar == "="
      guard isBase64Scalar else { return nil }
      compact.unicodeScalars.append(scalar)
    }
    guard !compact.isEmpty, let decoded = Data(base64Encoded: compact) else {
      return nil
    }
    return decodeJSONObject(from: decoded)
  }

  private static func strippingUTF8BOM(_ data: Data) -> Data {
    if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
      return data.dropFirst(3)
    }
    return data
  }

  private static func isFileDefinition(_ value: [String: Any]) -> Bool {
    guard let type = value["type"] as? String else { return false }
    return ["file", "mihomoConfig", "mihomoProfile"].contains(type)
  }
}
