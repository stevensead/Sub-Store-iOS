import Foundation

struct Endpoint<Response: Sendable>: Sendable {
  typealias Decoder = @Sendable (Data, HTTPURLResponse) throws -> Response

  let method: HTTPMethod
  let pathSegments: [String]
  let queryItems: [URLQueryItem]
  let body: Data?
  let timeout: TimeInterval
  let decode: Decoder

  init(
    method: HTTPMethod,
    pathSegments: [String],
    queryItems: [URLQueryItem] = [],
    body: Data? = nil,
    timeout: TimeInterval = 30,
    decode: @escaping Decoder
  ) {
    self.method = method
    self.pathSegments = pathSegments
    self.queryItems = queryItems
    self.body = body
    self.timeout = timeout
    self.decode = decode
  }
}

extension Endpoint where Response: Decodable {
  static func envelope(
    _ responseType: Response.Type = Response.self,
    method: HTTPMethod = .get,
    pathSegments: [String],
    queryItems: [URLQueryItem] = [],
    body: Data? = nil,
    timeout: TimeInterval = 30,
    decoder: JSONDecoder = JSONDecoder()
  ) -> Endpoint<Response> {
    Endpoint(
      method: method,
      pathSegments: pathSegments,
      queryItems: queryItems,
      body: body,
      timeout: timeout
    ) { data, response in
      try ResponseDecoder.decodeEnvelope(
        responseType,
        data: data,
        response: response,
        decoder: decoder
      )
    }
  }
}

extension Endpoint where Response == Data {
  static func rawData(
    method: HTTPMethod = .get,
    pathSegments: [String],
    queryItems: [URLQueryItem] = [],
    body: Data? = nil,
    timeout: TimeInterval = 60
  ) -> Endpoint<Data> {
    Endpoint(
      method: method,
      pathSegments: pathSegments,
      queryItems: queryItems,
      body: body,
      timeout: timeout
    ) { data, response in
      try ResponseDecoder.validateHTTP(data: data, response: response)
      return data
    }
  }
}

extension Endpoint where Response == DownloadedFile {
  static func downloadedFile(
    method: HTTPMethod = .get,
    pathSegments: [String],
    queryItems: [URLQueryItem] = [],
    body: Data? = nil,
    timeout: TimeInterval = 60
  ) -> Endpoint<DownloadedFile> {
    Endpoint(
      method: method,
      pathSegments: pathSegments,
      queryItems: queryItems,
      body: body,
      timeout: timeout
    ) { data, response in
      try ResponseDecoder.validateHTTP(data: data, response: response)
      return DownloadedFile(
        data: data,
        suggestedFilename: ResponseDecoder.filename(from: response),
        headers: response.allHeaderFields.reduce(into: [:]) { result, item in
          result[String(describing: item.key)] = String(describing: item.value)
        }
      )
    }
  }
}

extension Endpoint where Response == EmptyResponse {
  static func emptyEnvelope(
    method: HTTPMethod,
    pathSegments: [String],
    queryItems: [URLQueryItem] = [],
    body: Data? = nil,
    timeout: TimeInterval = 30
  ) -> Endpoint<EmptyResponse> {
    Endpoint(
      method: method,
      pathSegments: pathSegments,
      queryItems: queryItems,
      body: body,
      timeout: timeout
    ) { data, response in
      try ResponseDecoder.decodeEmptyEnvelope(data: data, response: response)
    }
  }
}

private enum ResponseDecoder {
  static func decodeEnvelope<Value: Decodable & Sendable>(
    _ type: Value.Type,
    data: Data,
    response: HTTPURLResponse,
    decoder: JSONDecoder
  ) throws -> Value {
    guard (200..<300).contains(response.statusCode) else {
      throw httpError(data: data, statusCode: response.statusCode, decoder: decoder)
    }

    let envelope: APIEnvelope<Value>
    do {
      envelope = try decoder.decode(APIEnvelope<Value>.self, from: data)
    } catch {
      throw NetworkError.decoding
    }

    guard envelope.status == "success" else {
      if let error = envelope.error {
        throw NetworkError.business(error)
      }
      throw NetworkError.invalidResponse
    }

    guard let value = envelope.data else {
      throw NetworkError.missingData
    }
    return value
  }

  static func validateHTTP(data: Data, response: HTTPURLResponse) throws {
    guard (200..<300).contains(response.statusCode) else {
      throw httpError(data: data, statusCode: response.statusCode, decoder: JSONDecoder())
    }
  }

  static func decodeEmptyEnvelope(data: Data, response: HTTPURLResponse) throws -> EmptyResponse {
    guard (200..<300).contains(response.statusCode) else {
      throw httpError(data: data, statusCode: response.statusCode, decoder: JSONDecoder())
    }
    guard
      let object = try? JSONDecoder().decode(APIEnvelope<JSONValue>.self, from: data),
      object.status == "success"
    else {
      throw NetworkError.invalidResponse
    }
    return EmptyResponse()
  }

  static func filename(from response: HTTPURLResponse) -> String? {
    guard
      let disposition = response.value(forHTTPHeaderField: "Content-Disposition"),
      !disposition.isEmpty
    else {
      return nil
    }
    let pattern = #"filename\*?=(?:UTF-8''|")?([^";\r\n]+)"#
    guard
      let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
      let match = regex.firstMatch(
        in: disposition,
        range: NSRange(disposition.startIndex..<disposition.endIndex, in: disposition)
      ),
      let range = Range(match.range(at: 1), in: disposition)
    else {
      return nil
    }
    let raw = String(disposition[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    return raw.removingPercentEncoding ?? raw
  }

  private static let maxErrorMessageLength = 160

  private static func httpError(
    data: Data,
    statusCode: Int,
    decoder: JSONDecoder
  ) -> NetworkError {
    if let envelope = try? decoder.decode(APIEnvelope<JSONValue>.self, from: data),
      let error = envelope.error
    {
      return .business(error)
    }

    let rawText = String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let summary = rawText.flatMap { summarizedErrorMessage(from: $0) }
    return .httpStatus(code: statusCode, message: summary)
  }

  private static func summarizedErrorMessage(from rawText: String) -> String? {
    guard !rawText.isEmpty else { return nil }
    let extracted: String
    if looksLikeHTML(rawText) {
      extracted = extractHTMLSummary(from: rawText) ?? ""
    } else {
      extracted = rawText
    }
    let normalized = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return nil }
    return truncate(normalized, maxLength: maxErrorMessageLength)
  }

  private static func looksLikeHTML(_ text: String) -> Bool {
    let lowercased = text.lowercased()
    return lowercased.contains("<!doctype html")
      || lowercased.contains("<html")
      || lowercased.contains("<body")
      || lowercased.contains("<pre>")
      || lowercased.contains("<pre ")
  }

  private static func extractHTMLSummary(from html: String) -> String? {
    if let preContent = firstRegexCapture(in: html, pattern: #"(?is)<pre\b[^>]*>(.*?)</pre>"#),
      let firstLine = firstCleanLine(fromHTMLFragment: preContent)
    {
      return firstLine
    }
    if let titleContent = firstRegexCapture(
      in: html,
      pattern: #"(?is)<title\b[^>]*>(.*?)</title>"#
    ),
      let cleanTitle = firstCleanLine(fromHTMLFragment: titleContent)
    {
      return cleanTitle
    }
    let withoutScripts = replacingRegex(
      in: html,
      pattern: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#,
      with: "\n"
    )
    return firstCleanLine(fromHTMLFragment: withoutScripts)
  }

  private static func firstCleanLine(fromHTMLFragment fragment: String) -> String? {
    let withNewlines = replacingRegex(
      in: fragment,
      pattern: #"(?i)<br\s*/?>|</(?:p|div|li|h[1-6]|tr)>"#,
      with: "\n"
    )
    let withoutTags = replacingRegex(in: withNewlines, pattern: #"<[^>]+>"#, with: "")
    let decoded = decodeCommonHTMLEntities(withoutTags)
    for line in decoded.components(separatedBy: .newlines) {
      let collapsed = line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
      if !collapsed.isEmpty {
        return collapsed
      }
    }
    return nil
  }

  private static func decodeCommonHTMLEntities(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&nbsp;", with: " ")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
      .replacingOccurrences(of: "&apos;", with: "'")
      .replacingOccurrences(of: "&amp;", with: "&")
  }

  private static func firstRegexCapture(in text: String, pattern: String) -> String? {
    guard
      let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(
        in: text,
        range: NSRange(text.startIndex..<text.endIndex, in: text)
      ),
      match.numberOfRanges > 1,
      let range = Range(match.range(at: 1), in: text)
    else {
      return nil
    }
    return String(text[range])
  }

  private static func replacingRegex(
    in text: String,
    pattern: String,
    with template: String
  ) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
      return text
    }
    return regex.stringByReplacingMatches(
      in: text,
      range: NSRange(text.startIndex..<text.endIndex, in: text),
      withTemplate: template
    )
  }

  private static func truncate(_ text: String, maxLength: Int) -> String {
    guard text.count > maxLength else { return text }
    let prefix = String(text.prefix(max(1, maxLength - 1)))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return "\(prefix)…"
  }
}
