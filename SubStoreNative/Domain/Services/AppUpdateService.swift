import Foundation
import UIKit

/// GitHub Release 发布的 iOS 客户端新版本元数据。
nonisolated struct AppUpdateRelease: Equatable, Sendable {
  let tagName: String
  let version: String
  let title: String
  let notes: String
  let releaseURL: URL
  let ipaDownloadURL: URL?
  let ipaFileName: String?
  let ipaByteSize: Int64?
  let publishedAt: Date?

  /// 供 UI 展示的包体积文本（如 `3.4 MB`）。
  var formattedIPASize: String? {
    guard let ipaByteSize, ipaByteSize > 0 else { return nil }
    return ByteCountFormatter.string(fromByteCount: ipaByteSize, countStyle: .file)
  }
}

/// 手动检查更新的结果分类。
nonisolated enum AppUpdateCheckResult: Equatable, Sendable {
  case updateAvailable(AppUpdateRelease)
  case upToDate(currentVersion: String)
  case failed(message: String)
}

/// 语义化版本号解析与比较（兼容 `v` 前缀、任意段数与 `-prerelease` 标识）。
nonisolated enum SemanticVersionComparator {
  static func normalizedVersion(from raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
      return String(trimmed.dropFirst())
    }
    return trimmed
  }

  /// 返回 `remote` 是否严格新于 `current`。
  static func isNewer(_ remote: String, than current: String) -> Bool {
    compare(remote, current) == .orderedDescending
  }

  static func compare(_ lhsRaw: String, _ rhsRaw: String) -> ComparisonResult {
    let lhs = parse(lhsRaw)
    let rhs = parse(rhsRaw)

    let maxCount = max(lhs.core.count, rhs.core.count)
    for index in 0..<maxCount {
      let left = index < lhs.core.count ? lhs.core[index] : 0
      let right = index < rhs.core.count ? rhs.core[index] : 0
      if left != right {
        return left > right ? .orderedDescending : .orderedAscending
      }
    }

    // 正式版 > 预发布版（如 1.0.1 > 1.0.1-beta.1）
    switch (lhs.prerelease, rhs.prerelease) {
    case (nil, nil):
      return .orderedSame
    case (nil, _?):
      return .orderedDescending
    case (_?, nil):
      return .orderedAscending
    case (let lPre?, let rPre?):
      return lPre.localizedStandardCompare(rPre)
    }
  }

  private static func parse(_ raw: String) -> (core: [Int], prerelease: String?) {
    let normalized = normalizedVersion(from: raw)
    let withoutBuild = normalized.split(separator: "+", maxSplits: 1).first.map(String.init) ?? normalized
    let parts = withoutBuild.split(separator: "-", maxSplits: 1).map(String.init)
    let corePart = parts.first ?? ""
    let prerelease = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    let numbers = corePart
      .split(separator: ".")
      .map { segment -> Int in
        let digits = segment.prefix { $0.isNumber }
        return Int(digits) ?? 0
      }
    return (numbers.isEmpty ? [0] : numbers, prerelease)
  }
}

/// 支持通过 URL Scheme 直接拉起安装远程 IPA 的常见 iOS 自签/巨魔工具。
/// 注：LCSign、轻松签（ESign）、Feather 等基于 `.ipa` 文件关联的签名工具，
/// 则通过「应用内下载 IPA → 系统打开方式/分享面板」通用通道一键导入签名安装。
nonisolated enum SideloadInstallTool: String, CaseIterable, Identifiable, Sendable {
  case trollStore
  case sideStore
  case altStore

  var id: String { rawValue }

  var title: String {
    switch self {
    case .trollStore: "TrollStore"
    case .sideStore: "SideStore"
    case .altStore: "AltStore"
    }
  }

  var systemImage: String {
    switch self {
    case .trollStore: "sparkles.rectangle.stack"
    case .sideStore: "arrow.down.app"
    case .altStore: "square.and.arrow.down"
    }
  }

  var queryScheme: String {
    switch self {
    case .trollStore: "apple-magnifier"
    case .sideStore: "sidestore"
    case .altStore: "altstore"
    }
  }

  /// 构造直装 Deep Link（如 `apple-magnifier://install?url=<encoded>`）。
  func installURL(for ipaURL: URL) -> URL? {
    var components = URLComponents()
    components.scheme = queryScheme
    components.host = "install"
    components.queryItems = [URLQueryItem(name: "url", value: ipaURL.absoluteString)]
    return components.url
  }

  /// 在真机上通过 `UIApplication.canOpenURL` 探测实际已安装的直装签名工具。
  @MainActor
  static func installedTools() -> [SideloadInstallTool] {
    allCases.filter { tool in
      guard let probeURL = URL(string: "\(tool.queryScheme)://") else { return false }
      return UIApplication.shared.canOpenURL(probeURL)
    }
  }
}

/// GitHub Release 更新检测服务（零第三方依赖）。
nonisolated struct AppUpdateService: Sendable {
  static let defaultRepositoryOwner = "stevensead"
  static let defaultRepositoryName = "Sub-Store-iOS"

  static var defaultLatestReleaseEndpoint: URL {
    URL(string: "https://api.github.com/repos/\(defaultRepositoryOwner)/\(defaultRepositoryName)/releases/latest")!
  }

  private let endpoint: URL
  private let session: URLSession

  init(
    endpoint: URL = AppUpdateService.defaultLatestReleaseEndpoint,
    session: URLSession = .shared
  ) {
    self.endpoint = endpoint
    self.session = session
  }

  /// 请求最新 Release 并在远端版本高于 `currentVersion` 时返回 `AppUpdateRelease`。
  func checkLatestRelease(currentVersion: String) async throws -> AppUpdateRelease? {
    var request = URLRequest(url: endpoint)
    request.timeoutInterval = 12
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("SubStoreNative/\(currentVersion)", forHTTPHeaderField: "User-Agent")

    let (data, response) = try await session.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw AppUpdateError.invalidResponse
    }
    guard (200...299).contains(httpResponse.statusCode) else {
      throw AppUpdateError.httpStatus(httpResponse.statusCode)
    }

    guard let release = try Self.parseRelease(from: data) else {
      return nil
    }
    guard SemanticVersionComparator.isNewer(release.version, than: currentVersion) else {
      return nil
    }
    return release
  }

  /// 解析 GitHub `/releases/latest` JSON 响应，忽略草稿与预发布版本，自动挑选 `.ipa` 资产。
  static func parseRelease(from data: Data) throws -> AppUpdateRelease? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let payload = try decoder.decode(GitHubReleasePayload.self, from: data)
    if payload.draft == true || payload.prerelease == true {
      return nil
    }
    guard let releaseURL = URL(string: payload.htmlURL) else {
      return nil
    }

    let ipaAsset = payload.assets.first { asset in
      asset.name.lowercased().hasSuffix(".ipa")
    }
    let ipaURL = ipaAsset.flatMap { URL(string: $0.browserDownloadURL) }
    let normalizedVersion = SemanticVersionComparator.normalizedVersion(from: payload.tagName)
    let resolvedTitle =
      payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      ? payload.name!.trimmingCharacters(in: .whitespacesAndNewlines)
      : "Sub-Store v\(normalizedVersion)"

    return AppUpdateRelease(
      tagName: payload.tagName,
      version: normalizedVersion,
      title: resolvedTitle,
      notes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
      releaseURL: releaseURL,
      ipaDownloadURL: ipaURL,
      ipaFileName: ipaAsset?.name,
      ipaByteSize: ipaAsset?.size,
      publishedAt: payload.publishedAt
    )
  }

  private struct GitHubReleasePayload: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool?
    let prerelease: Bool?
    let publishedAt: Date?
    let assets: [Asset]

    struct Asset: Decodable {
      let name: String
      let size: Int64?
      let browserDownloadURL: String

      enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
      }
    }

    enum CodingKeys: String, CodingKey {
      case tagName = "tag_name"
      case name
      case body
      case htmlURL = "html_url"
      case draft
      case prerelease
      case publishedAt = "published_at"
      case assets
    }
  }
}

nonisolated enum AppUpdateError: LocalizedError, Sendable {
  case invalidResponse
  case httpStatus(Int)
  case missingIPAAsset
  case downloadCancelled

  var errorDescription: String? {
    switch self {
    case .invalidResponse:
      L10n.tr("无法解析更新服务器响应")
    case .httpStatus(let code):
      code == 403 ? L10n.tr("GitHub 接口请求频率受限，请稍后再试") : L10n.tr("检查更新失败（HTTP %lld）", Int64(code))
    case .missingIPAAsset:
      L10n.tr("该版本未附带可下载的 IPA 安装包")
    case .downloadCancelled:
      L10n.tr("已取消下载")
    }
  }
}

// MARK: - 应用内 IPA 下载器（带实时进度与本地缓存复用）

/// 应用内下载 `.ipa` 到临时更新目录，保留 `.ipa` 扩展名以便系统分享面板直接列出 LCSign / 轻松签 / Feather / 巨魔等工具。
@MainActor
@Observable
final class AppUpdateDownloader: NSObject {
  enum State: Equatable {
    case idle
    case downloading(progress: Double, writtenBytes: Int64, expectedBytes: Int64)
    case completed(URL)
    case failed(String)
  }

  private(set) var state: State = .idle

  @ObservationIgnored private var downloadTask: URLSessionDownloadTask?
  @ObservationIgnored private var session: URLSession?
  @ObservationIgnored private var targetFileURL: URL?

  /// 检查本地是否已缓存同版本的 IPA 文件。
  func cachedIPAURL(for release: AppUpdateRelease) -> URL? {
    let fileURL = destinationURL(for: release)
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
      let size = attrs[.size] as? Int64,
      size > 100_000
    {
      return fileURL
    }
    return nil
  }

  func startDownload(for release: AppUpdateRelease) {
    guard let remoteURL = release.ipaDownloadURL else {
      state = .failed(AppUpdateError.missingIPAAsset.localizedDescription)
      return
    }
    if let cached = cachedIPAURL(for: release) {
      state = .completed(cached)
      return
    }

    cancel()
    let destination = destinationURL(for: release)
    targetFileURL = destination
    state = .downloading(progress: 0, writtenBytes: 0, expectedBytes: release.ipaByteSize ?? 0)

    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 300
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    self.session = session

    var request = URLRequest(url: remoteURL)
    request.setValue("SubStoreNative", forHTTPHeaderField: "User-Agent")
    let task = session.downloadTask(with: request)
    downloadTask = task
    task.resume()
  }

  func cancel() {
    downloadTask?.cancel()
    downloadTask = nil
    session?.invalidateAndCancel()
    session = nil
    if case .downloading = state {
      state = .idle
    }
  }

  private func destinationURL(for release: AppUpdateRelease) -> URL {
    let updatesDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SubStoreUpdates", isDirectory: true)
    try? FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
    let rawName = release.ipaFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let safeName = (rawName?.isEmpty == false ? rawName! : "SubStoreNative-v\(release.version).ipa")
      .replacingOccurrences(of: "/", with: "-")
    return updatesDir.appendingPathComponent(safeName)
  }

  private func finishSession() {
    downloadTask = nil
    session?.finishTasksAndInvalidate()
    session = nil
  }
}

extension AppUpdateDownloader: URLSessionDownloadDelegate {
  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    let ratio: Double =
      totalBytesExpectedToWrite > 0
      ? min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
      : 0
    Task { @MainActor [weak self] in
      guard let self, self.downloadTask === downloadTask else { return }
      self.state = .downloading(
        progress: ratio,
        writtenBytes: totalBytesWritten,
        expectedBytes: totalBytesExpectedToWrite
      )
    }
  }

  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    let tempCopy = FileManager.default.temporaryDirectory
      .appendingPathComponent("substore-dl-\(UUID().uuidString).ipa")
    do {
      if FileManager.default.fileExists(atPath: tempCopy.path) {
        try FileManager.default.removeItem(at: tempCopy)
      }
      try FileManager.default.moveItem(at: location, to: tempCopy)

      Task { @MainActor [weak self] in
        guard let self, let destination = self.targetFileURL else {
          try? FileManager.default.removeItem(at: tempCopy)
          return
        }
        do {
          if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
          }
          try FileManager.default.moveItem(at: tempCopy, to: destination)
          self.state = .completed(destination)
        } catch {
          try? FileManager.default.removeItem(at: tempCopy)
          self.state = .failed(L10n.tr("保存安装包失败：%@", error.localizedDescription))
        }
        self.finishSession()
      }
    } catch {
      Task { @MainActor [weak self] in
        self?.state = .failed(L10n.tr("暂存安装包失败：%@", error.localizedDescription))
        self?.finishSession()
      }
    }
  }

  nonisolated func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    guard let error else { return }
    let nsError = error as NSError
    Task { @MainActor [weak self] in
      guard let self, self.downloadTask === task else { return }
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        self.state = .idle
      } else {
        self.state = .failed(L10n.tr("下载失败：%@", error.localizedDescription))
      }
      self.finishSession()
    }
  }
}
