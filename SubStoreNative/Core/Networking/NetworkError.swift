import Foundation

enum NetworkError: Error, Sendable, Equatable {
  case invalidBaseURL
  case invalidResponse
  case canceled
  case timedOut
  case transport(code: URLError.Code)
  case httpStatus(code: Int, message: String?)
  case business(APIErrorBody)
  case decoding
  case missingData
}

extension NetworkError: LocalizedError {
  var errorDescription: String? {
    switch self {
    case .invalidBaseURL:
      "后端地址无效"
    case .invalidResponse:
      "后端返回了无法识别的响应"
    case .canceled:
      "请求已取消"
    case .timedOut:
      "连接超时，请检查网络或后端地址"
    case .transport(let code):
      switch code {
      case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot:
        "TLS 安全连接失败"
      case .notConnectedToInternet:
        "当前设备未连接网络"
      case .cannotFindHost, .cannotConnectToHost:
        "无法连接到后端"
      default:
        "网络请求失败（\(code.rawValue)）"
      }
    case .httpStatus(let code, let message):
      if code == 413 {
        "请求体超过后端体积上限（默认 1 MB），请在后端调大环境变量 SUB_STORE_BODY_JSON_LIMIT（如 10mb）后重试"
      } else if let message {
        "后端返回 HTTP \(code)：\(message)"
      } else {
        "后端返回 HTTP \(code)"
      }
    case .business(let error):
      if let details = error.details?.trimmingCharacters(in: .whitespacesAndNewlines),
        !details.isEmpty,
        details != error.message
      {
        "\(error.message)\n\(details)"
      } else {
        error.message
      }
    case .decoding:
      "后端响应格式不兼容"
    case .missingData:
      "后端响应缺少必要数据"
    }
  }
}
