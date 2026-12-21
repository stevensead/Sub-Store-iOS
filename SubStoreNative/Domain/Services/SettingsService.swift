import Foundation

struct SettingsService: Sendable {
  let client: any APIClient

  func get(baseURL: URL) async throws -> RemoteSettings {
    try await client.send(
      .envelope(pathSegments: ["api", "settings"]),
      baseURL: baseURL
    )
  }

  func update(
    _ values: [String: JSONValue],
    baseURL: URL
  ) async throws -> RemoteSettings {
    try await client.send(
      .envelope(
        method: .patch,
        pathSegments: ["api", "settings"],
        body: try JSONEncoder().encode(SettingsPatch(values: values))
      ),
      baseURL: baseURL
    )
  }

  func syncGist(
    action: GistSyncAction,
    keep: [String] = [],
    encode: GistUploadMode? = nil,
    tokenStrategy: GistDownloadTokenStrategy? = nil,
    baseURL: URL
  ) async throws {
    var query = [URLQueryItem(name: "action", value: action.rawValue)]
    let resolvedKeep: [String]
    if action == .download, keep.isEmpty, let tokenStrategy, tokenStrategy != .ask {
      resolvedKeep = Self.downloadKeepKeys(for: tokenStrategy)
    } else {
      resolvedKeep = keep
    }
    if !resolvedKeep.isEmpty {
      query.append(URLQueryItem(name: "keep", value: resolvedKeep.joined(separator: ",")))
    }
    if action == .upload, let encode {
      query.append(URLQueryItem(name: "encode", value: encode.rawValue))
    }
    if action == .download, let tokenStrategy, tokenStrategy != .ask {
      query.append(URLQueryItem(name: "tokenStrategy", value: tokenStrategy.rawValue))
    }
    _ = try await client.send(
      .emptyEnvelope(
        method: .get,
        pathSegments: ["api", "utils", "backup"],
        queryItems: query,
        timeout: 120
      ),
      baseURL: baseURL
    )
  }

  static func downloadKeepKeys(for tokenStrategy: GistDownloadTokenStrategy) -> [String] {
    switch tokenStrategy {
    case .keep:
      ["settings.gistDownloadTokenStrategy", "settings.gistToken"]
    case .overwrite:
      ["settings.gistDownloadTokenStrategy"]
    case .ask:
      []
    }
  }

  func downloadStorage(baseURL: URL) async throws -> DownloadedFile {
    try await client.send(
      .downloadedFile(
        pathSegments: ["api", "storage"],
        timeout: 120
      ),
      baseURL: baseURL
    )
  }

  func restoreStorage(content: String, baseURL: URL) async throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let body = try encoder.encode(StorageRestoreRequest(content: content))
    _ = try await client.send(
      .emptyEnvelope(
        method: .post,
        pathSegments: ["api", "storage"],
        body: body,
        timeout: 120
      ),
      baseURL: baseURL
    )
  }

  func refresh(baseURL: URL) async throws {
    _ = try await client.send(
      .emptyEnvelope(
        method: .get,
        pathSegments: ["api", "utils", "refresh"],
        timeout: 60
      ),
      baseURL: baseURL
    )
  }
}

enum GistSyncAction: String, Sendable {
  case upload
  case download
}

private struct StorageRestoreRequest: Encodable {
  let content: String
}
