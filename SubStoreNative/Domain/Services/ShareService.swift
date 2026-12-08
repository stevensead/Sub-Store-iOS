import Foundation

struct ShareService: Sendable {
  let client: any APIClient

  func list(
    type: ShareResourceType? = nil,
    name: String? = nil,
    baseURL: URL
  ) async throws -> [ShareRecord] {
    var queryItems: [URLQueryItem] = []
    if let type {
      queryItems.append(URLQueryItem(name: "type", value: type.rawValue))
    }
    if let name {
      queryItems.append(URLQueryItem(name: "name", value: name))
    }
    return try await client.send(
      .envelope(pathSegments: ["api", "tokens"], queryItems: queryItems),
      baseURL: baseURL
    )
  }

  func create(_ draft: ShareDraft, baseURL: URL) async throws -> ShareCreationResult {
    try await client.send(
      .envelope(
        method: .post,
        pathSegments: ["api", "token"],
        body: try JSONEncoder().encode(ShareCreateRequest(draft: draft))
      ),
      baseURL: baseURL
    )
  }

  func delete(
    token: String,
    type: ShareResourceType,
    name: String,
    mode: DeleteMode?,
    baseURL: URL
  ) async throws {
    var queryItems = [
      URLQueryItem(name: "type", value: type.rawValue),
      URLQueryItem(name: "name", value: name),
    ]
    if let mode {
      queryItems.append(URLQueryItem(name: "mode", value: mode.rawValue))
    }
    _ = try await client.send(
      .emptyEnvelope(
        method: .delete,
        pathSegments: ["api", "token", token],
        queryItems: queryItems
      ),
      baseURL: baseURL
    )
  }

  func sort(ids: [String], baseURL: URL) async throws -> [ShareRecord] {
    try await client.send(
      .envelope(
        method: .post,
        pathSegments: ["api", "sort", "tokens"],
        body: try JSONEncoder().encode(ids)
      ),
      baseURL: baseURL
    )
  }

  /// 拉取公开分享链接对应的原始导出内容（供分享导出面板的「预览原文」使用）。
  func download(
    share: ShareRecord,
    target: ExportTarget = .universal,
    options: SubscriptionDownloadOptions = .init(),
    publicBaseURL: URL
  ) async throws -> DownloadedFile {
    guard let token = share.token, !token.isEmpty else {
      throw NetworkError.invalidResponse
    }
    var queryItems = [URLQueryItem(name: "token", value: token)]
    if share.type != .file {
      queryItems.append(contentsOf: options.queryItems(for: target))
    }
    return try await client.send(
      .downloadedFile(
        pathSegments: ["share", share.type.rawValue, share.name],
        queryItems: queryItems
      ),
      baseURL: publicBaseURL
    )
  }
}
