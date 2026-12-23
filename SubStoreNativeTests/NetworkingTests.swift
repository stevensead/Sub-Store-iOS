import Foundation
import Testing

@testable import SubStoreNative

@Suite(.serialized)
struct NetworkingTests {
  @Test
  func 标准成功响应可以解码环境信息() throws {
    let data = Data(
      """
      {
        "status": "success",
        "data": {
          "backend": "Node",
          "version": "2.36.26",
          "feature": {"archive": true, "share": false},
          "meta": {}
        }
      }
      """.utf8
    )
    let response = try makeResponse(statusCode: 200)
    let endpoint = Endpoint<BackendEnvironment>.envelope(pathSegments: [])

    let environment = try endpoint.decode(data, response)

    #expect(environment.backend == "Node")
    #expect(environment.version == "2.36.26")
    #expect(environment.capabilities.archive)
    #expect(!environment.capabilities.share)
  }

  @Test
  func 业务失败即使返回五百也保留错误信息() throws {
    let data = Data(
      """
      {
        "status": "failed",
        "error": {
          "code": "RESOURCE_NOT_FOUND",
          "type": "ResourceNotFoundError",
          "message": "资源不存在"
        }
      }
      """.utf8
    )
    let response = try makeResponse(statusCode: 500)
    let endpoint = Endpoint<BackendEnvironment>.envelope(pathSegments: [])

    #expect(
      throws: NetworkError.business(
        APIErrorBody(
          code: "RESOURCE_NOT_FOUND",
          type: "ResourceNotFoundError",
          message: "资源不存在",
          details: nil
        )
      )
    ) {
      try endpoint.decode(data, response)
    }
  }

  @Test
  func 非JSON四零四映射为HTTP错误() throws {
    let data = Data("Not Found".utf8)
    let response = try makeResponse(statusCode: 404)
    let endpoint = Endpoint<BackendEnvironment>.envelope(pathSegments: [])

    #expect(throws: NetworkError.httpStatus(code: 404, message: "Not Found")) {
      try endpoint.decode(data, response)
    }
  }

  @Test
  func 四一三响应返回友好的后端体积上限提示并剥离HTML堆栈() throws {
    let expressHTML = """
      <!DOCTYPE html>
      <html lang="en">
      <head>
      <meta charset="utf-8">
      <title>Error</title>
      </head>
      <body>
      <pre>PayloadTooLargeError: request entity too large<br> &nbsp; &nbsp;at readStream (/app/node_modules/raw-body/index.js:163:17)<br> &nbsp; &nbsp;at getRawBody (/app/node_modules/raw-body/index.js:116:12)</pre>
      </body>
      </html>
      """
    let response = try makeResponse(statusCode: 413)
    let endpoint = Endpoint<EmptyResponse>.emptyEnvelope(method: .post, pathSegments: [])

    do {
      _ = try endpoint.decode(Data(expressHTML.utf8), response)
      Issue.record("预期抛出 HTTP 413 错误")
    } catch let error as NetworkError {
      #expect(
        error
          == .httpStatus(
            code: 413,
            message: "PayloadTooLargeError: request entity too large"
          )
      )
      let description = error.localizedDescription
      #expect(description.contains("SUB_STORE_BODY_JSON_LIMIT"))
      #expect(!description.contains("<html"))
      #expect(!description.contains("readStream"))
    }
  }

  @Test
  func html错误页仅保留简短摘要并按最大长度截断() throws {
    let stackHTML = """
      <!DOCTYPE html>
      <html>
      <head><title>500 Internal Server Error</title></head>
      <body>
      <pre>Error: failed &lt;sync&gt; &amp; &quot;backup&quot;<br> &nbsp; &nbsp;at handle (/app/server.js:42:9)<br> &nbsp; &nbsp;at processTicksAndRejections</pre>
      </body>
      </html>
      """
    let endpoint = Endpoint<BackendEnvironment>.envelope(pathSegments: [])
    #expect(
      throws: NetworkError.httpStatus(
        code: 500,
        message: #"Error: failed <sync> & "backup""#
      )
    ) {
      try endpoint.decode(Data(stackHTML.utf8), try makeResponse(statusCode: 500))
    }

    let titleOnlyHTML = """
      <html><head><title>502 Bad Gateway</title></head><body><center>nginx</center></body></html>
      """
    #expect(
      throws: NetworkError.httpStatus(code: 502, message: "502 Bad Gateway")
    ) {
      try endpoint.decode(Data(titleOnlyHTML.utf8), try makeResponse(statusCode: 502))
    }

    let longMessage = String(repeating: "A", count: 320)
    do {
      _ = try endpoint.decode(Data(longMessage.utf8), try makeResponse(statusCode: 503))
      Issue.record("预期抛出 HTTP 503 错误")
    } catch let NetworkError.httpStatus(code, message) {
      #expect(code == 503)
      let unwrapped = try #require(message)
      #expect(unwrapped.count == 160)
      #expect(unwrapped.hasSuffix("…"))
    }
  }

  @Test
  func 成功状态但响应格式错误会报告解码失败() throws {
    let response = try makeResponse(statusCode: 200)
    let endpoint = Endpoint<BackendEnvironment>.envelope(pathSegments: [])

    #expect(throws: NetworkError.decoding) {
      try endpoint.decode(Data("<html></html>".utf8), response)
    }
  }

  @Test
  func 原始数据模式不会强制解析JSON() throws {
    let data = Data("mixed-yaml-content".utf8)
    let response = try makeResponse(statusCode: 200)
    let endpoint = Endpoint<Data>.rawData(pathSegments: [])

    #expect(try endpoint.decode(data, response) == data)
  }

  @Test
  func 动态JSON可以无损往返() throws {
    let original: JSONValue = .object([
      "name": .string("示例"),
      "enabled": .bool(true),
      "count": .number(3),
      "items": .array([.null, .string("A")]),
    ])

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(JSONValue.self, from: data)

    #expect(decoded == original)
  }

  @Test
  func 日志脱敏不会保留令牌和私钥() {
    AppLocalization.withLanguage("zh-Hans") {
      let source =
        #"{"gistToken":"secret","age-secret-key":"AGE-SECRET-KEY-1ABC","password":"123456"}"#
      let redacted = SensitiveDataRedactor.redact(source)

      #expect(!redacted.contains(#""secret""#))
      #expect(!redacted.contains("AGE-SECRET-KEY-1ABC"))
      #expect(!redacted.contains("123456"))
      #expect(redacted.contains("<已脱敏>"))
    }
  }

  @Test(
    arguments: [
      (NetworkError.canceled, "请求已取消"),
      (NetworkError.timedOut, "连接超时，请检查网络或后端地址"),
      (
        NetworkError.transport(code: .secureConnectionFailed),
        "TLS 安全连接失败"
      ),
    ]
  )
  func 网络错误具有明确用户状态(error: NetworkError, message: String) {
    AppLocalization.withLanguage("zh-Hans") {
      #expect(error.localizedDescription == message)
    }
  }

  @Test(
    arguments: [
      (URLError.Code.timedOut, NetworkError.timedOut),
      (URLError.Code.cancelled, NetworkError.canceled),
      (
        URLError.Code.secureConnectionFailed,
        NetworkError.transport(code: .secureConnectionFailed)
      ),
    ]
  )
  func urlSession错误会映射为稳定领域状态(
    code: URLError.Code,
    expected: NetworkError
  ) async throws {
    StubURLProtocol.result = .failure(URLError(code))
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    let client = URLSessionAPIClient(session: URLSession(configuration: configuration))
    let endpoint = Endpoint<Data>.rawData(pathSegments: ["api", "utils", "env"])
    let baseURL = try #require(URL(string: "https://example.com/prefix"))

    await #expect(throws: expected) {
      try await client.send(endpoint, baseURL: baseURL)
    }
  }

  private func makeResponse(statusCode: Int) throws -> HTTPURLResponse {
    let url = try #require(URL(string: "https://example.com/api/utils/env"))
    return try #require(
      HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: "HTTP/1.1",
        headerFields: nil
      )
    )
  }
}

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var result: Result<(HTTPURLResponse, Data), Error>?

  override class func canInit(with request: URLRequest) -> Bool {
    true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let result = Self.result else {
      client?.urlProtocol(self, didFailWithError: URLError(.unknown))
      return
    }

    switch result {
    case .success(let value):
      let (response, data) = value
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    case .failure(let error):
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}
