import Foundation

/// `/api/tags*` 原子标签服务的结构化错误，精准区分乐观校验冲突与旧后端不支持场景。
enum TagServiceError: Error, LocalizedError, Equatable, Sendable {
  case impactChanged(message: String)
  case duplicateTag(message: String)
  case unsupportedBackend
  case invalidOperation(code: String?, message: String)
  case underlying(NetworkError)

  var isImpactChanged: Bool {
    if case .impactChanged = self { return true }
    return false
  }

  var errorDescription: String? {
    switch self {
    case .impactChanged(let message):
      message.isEmpty ? L10n.tr("影响范围已变化，请查看最新预览后再提交。") : message
    case .duplicateTag(let message):
      message.isEmpty ? L10n.tr("该标签已存在") : message
    case .unsupportedBackend:
      L10n.tr("当前后端版本暂不支持集中标签管理接口")
    case .invalidOperation(_, let message):
      message
    case .underlying(let error):
      error.errorDescription
    }
  }
}

/// 封装 Sub-Store >= 2.46.0 后端 `/api/tags*` 全套原子接口：
/// - `GET /api/tags`
/// - `POST /api/tags`
/// - `POST /api/tags/preview`
/// - `POST /api/tags/rename`
/// - `POST /api/tags/merge`
/// - `POST /api/tags/delete`
/// - `POST /api/tags/order`
struct TagService: Sendable {
  private let client: any APIClient

  init(client: any APIClient) {
    self.client = client
  }

  func getTags(baseURL: URL) async throws -> RemoteTagsSummaryResponse {
    try await send(
      .envelope(
        RemoteTagsSummaryResponse.self,
        method: .get,
        pathSegments: ["api", "tags"]
      ),
      baseURL: baseURL
    )
  }

  func createTag(name: String, baseURL: URL) async throws -> TagCreateResponse {
    let body = try JSONEncoder().encode(CreateTagPayload(name: name))
    return try await send(
      .envelope(
        TagCreateResponse.self,
        method: .post,
        pathSegments: ["api", "tags"],
        body: body
      ),
      baseURL: baseURL
    )
  }

  func preview(
    mutation: TagMutation,
    scopes: [BackendTagScope]? = nil,
    baseURL: URL
  ) async throws -> TagMutationImpact {
    let body = try JSONEncoder().encode(
      TagMutationPayload(mutation: mutation, scopes: scopes, expectedImpact: nil)
    )
    return try await send(
      .envelope(
        TagMutationImpact.self,
        method: .post,
        pathSegments: ["api", "tags", "preview"],
        body: body
      ),
      baseURL: baseURL
    )
  }

  func rename(
    from: String,
    to: String,
    scopes: [BackendTagScope]? = nil,
    expectedImpact: TagMutationImpact? = nil,
    baseURL: URL
  ) async throws -> TagMutationResponse {
    try await mutate(
      .rename(from: from, to: to),
      scopes: scopes,
      expectedImpact: expectedImpact,
      baseURL: baseURL
    )
  }

  func merge(
    sources: [String],
    target: String,
    scopes: [BackendTagScope]? = nil,
    expectedImpact: TagMutationImpact? = nil,
    baseURL: URL
  ) async throws -> TagMutationResponse {
    try await mutate(
      .merge(sources: sources, target: target),
      scopes: scopes,
      expectedImpact: expectedImpact,
      baseURL: baseURL
    )
  }

  func delete(
    tags: [String],
    scopes: [BackendTagScope]? = nil,
    expectedImpact: TagMutationImpact? = nil,
    baseURL: URL
  ) async throws -> TagMutationResponse {
    try await mutate(
      .delete(tags: tags),
      scopes: scopes,
      expectedImpact: expectedImpact,
      baseURL: baseURL
    )
  }

  func mutate(
    _ mutation: TagMutation,
    scopes: [BackendTagScope]? = nil,
    expectedImpact: TagMutationImpact? = nil,
    baseURL: URL
  ) async throws -> TagMutationResponse {
    let body = try JSONEncoder().encode(
      TagMutationPayload(
        mutation: mutation,
        scopes: scopes,
        expectedImpact: expectedImpact
      )
    )
    return try await send(
      .envelope(
        TagMutationResponse.self,
        method: .post,
        pathSegments: ["api", "tags", mutation.actionKey],
        body: body
      ),
      baseURL: baseURL
    )
  }

  func updateTagOrder(
    _ tagOrder: [String],
    baseURL: URL
  ) async throws -> TagOrderResponse {
    let body = try JSONEncoder().encode(
      UpdateTagOrderPayload(tagOrder: orderedUniqueTags([tagOrder]))
    )
    return try await send(
      .envelope(
        TagOrderResponse.self,
        method: .post,
        pathSegments: ["api", "tags", "order"],
        body: body
      ),
      baseURL: baseURL
    )
  }

  private func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    do {
      return try await client.send(endpoint, baseURL: baseURL)
    } catch let error as NetworkError {
      throw Self.mapError(error)
    }
  }

  nonisolated static func mapError(_ error: NetworkError) -> TagServiceError {
    switch error {
    case .business(let body):
      switch body.code {
      case "TAG_IMPACT_CHANGED":
        return .impactChanged(message: body.message)
      case "DUPLICATE_TAG":
        return .duplicateTag(message: body.message)
      case "INVALID_TAG_NAME", "INVALID_TAG_OPERATION", "INVALID_TAG_SCOPES",
        "INVALID_TAG_ORDER", "INVALID_CUSTOM_TAGS":
        return .invalidOperation(code: body.code, message: body.message)
      default:
        return .underlying(error)
      }
    case .httpStatus(let code, _) where code == 404 || code == 405:
      return .unsupportedBackend
    default:
      return .underlying(error)
    }
  }
}

private struct CreateTagPayload: Encodable, Sendable {
  let name: String
}

private struct UpdateTagOrderPayload: Encodable, Sendable {
  let tagOrder: [String]
}

private struct TagMutationPayload: Encodable, Sendable {
  let mutation: TagMutation
  let scopes: [BackendTagScope]?
  let expectedImpact: TagMutationImpact?

  private enum CodingKeys: String, CodingKey {
    case action
    case from
    case to
    case sources
    case target
    case tags
    case scopes
    case expectedImpact
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(mutation.actionKey, forKey: .action)
    switch mutation {
    case .rename(let from, let to):
      try container.encode(from, forKey: .from)
      try container.encode(to, forKey: .to)
    case .merge(let sources, let target):
      try container.encode(sources, forKey: .sources)
      try container.encode(target, forKey: .target)
    case .delete(let tags):
      try container.encode(tags, forKey: .tags)
    }
    if let scopes {
      try container.encode(scopes, forKey: .scopes)
    }
    if let expectedImpact {
      try container.encode(expectedImpact, forKey: .expectedImpact)
    }
  }
}
