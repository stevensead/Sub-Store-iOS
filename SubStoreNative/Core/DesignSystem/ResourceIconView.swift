import SwiftUI
import UIKit

// MARK: - URL 规范化与回退纯函数

/// 资源自定义图标 URL 规范化与首字回退规则（纯函数，无状态、跨线程安全）。
nonisolated enum ResourceIconURLNormalizer {
  /// 规范化远程图标地址：
  /// - 去除首尾空白；空串返回 `nil`；
  /// - 支持 `https://` 与 `http://`；
  /// - 自动为协议相对地址 `//host/path` 补全 `https:`；
  /// - 拒绝无 host 或非 HTTP(S) 协议（如 `javascript:`、`file:`）。
  static func normalize(_ raw: String?) -> URL? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    let candidate: String
    if trimmed.hasPrefix("//") {
      candidate = "https:\(trimmed)"
    } else {
      candidate = trimmed
    }

    guard
      let components = URLComponents(string: candidate),
      let scheme = components.scheme?.lowercased(),
      scheme == "https" || scheme == "http",
      let host = components.host,
      !host.isEmpty
    else {
      return nil
    }
    return components.url
  }

  /// 提取用于无图回退的首字符（去除空白后取首字符并转为大写）。
  static func fallbackInitial(for name: String) -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return nil }
    return String(first).uppercased()
  }

  /// 基于 FNV-1a 哈希生成稳定的配色桶索引，保证同一资源名在每次启动后回退色调一致。
  static func fallbackTintIndex(for name: String, bucketCount: Int) -> Int {
    guard bucketCount > 0 else { return 0 }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in trimmed.utf8 {
      hash ^= UInt64(byte)
      hash &*= 1_099_511_628_211
    }
    return Int(hash % UInt64(bucketCount))
  }
}

// MARK: - 内存 + 磁盘缓存异步加载器

@MainActor
private final class ResourceIconMemoryCache {
  static let shared = ResourceIconMemoryCache()
  private let cache = NSCache<NSURL, UIImage>()

  private init() {
    cache.countLimit = 128
  }

  func image(for url: URL) -> UIImage? {
    cache.object(forKey: url as NSURL)
  }

  func store(_ image: UIImage, for url: URL) {
    cache.setObject(image, forKey: url as NSURL)
  }
}

/// 基于专属内存 + 磁盘 `URLCache` 的图标异步拉取器（支持并发请求去重）。
actor ResourceIconLoader {
  static let shared = ResourceIconLoader()

  private let session: URLSession
  private var inFlight: [URL: Task<Data?, Never>] = [:]

  init(
    memoryCapacity: Int = 16 * 1024 * 1024,
    diskCapacity: Int = 64 * 1024 * 1024,
    diskPath: String = "SubStoreResourceIconCache"
  ) {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = URLCache(
      memoryCapacity: memoryCapacity,
      diskCapacity: diskCapacity,
      diskPath: diskPath
    )
    configuration.requestCachePolicy = .returnCacheDataElseLoad
    configuration.timeoutIntervalForRequest = 12
    configuration.waitsForConnectivity = false
    self.session = URLSession(configuration: configuration)
  }

  func loadData(for url: URL) async -> Data? {
    if let existing = inFlight[url] {
      return await existing.value
    }

    let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 12)
    let session = self.session
    let task = Task<Data?, Never> {
      do {
        let (data, response) = try await session.data(for: request)
        guard
          let httpResponse = response as? HTTPURLResponse,
          (200..<300).contains(httpResponse.statusCode),
          !data.isEmpty
        else {
          return nil
        }
        return data
      } catch {
        return nil
      }
    }

    inFlight[url] = task
    let result = await task.value
    inFlight[url] = nil
    return result
  }
}

// MARK: - ResourceIconView

/// Sub-Store 资源图标组件：
/// 支持远程 `icon` URL 异步加载与内存/磁盘缓存、`isIconColor` 原色/模板着色、`iconFit` 填充模式，
/// 以及无图/加载失败时优雅回退至指定 SF Symbol 或首字柔和色块 Tile。
struct ResourceIconView: View {
  let urlString: String?
  let name: String
  var isIconColor = true
  var iconFit: ImageFitMode = .contain
  var fallbackSystemImage: String?
  var size: CGFloat = SubStoreMetrics.Size.resourceIconRegular
  var cornerRadius: CGFloat?

  @Environment(AppPreferences.self) private var preferences: AppPreferences?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @State private var loadedImage: UIImage?
  @State private var loadedURL: URL?

  private var usesTranslucentTile: Bool {
    guard !reduceTransparency else { return false }
    let material = preferences?.cardMaterial ?? SubStoreThemeRuntime.snapshot.material
    let isThemed = (preferences?.backdropMode ?? SubStoreThemeRuntime.snapshot.backdrop).isThemed
    return isThemed || material != .solid
  }

  private var tileFill: Color {
    guard usesTranslucentTile else { return SubStorePalette.subtle }
    return colorScheme == .dark ? Color.white.opacity(0.13) : Color.white.opacity(0.50)
  }

  private var tileBorder: Color {
    guard usesTranslucentTile else { return SubStorePalette.lineSubtle }
    return colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.78)
  }

  private var normalizedURL: URL? {
    ResourceIconURLNormalizer.normalize(urlString)
  }

  private var resolvedRadius: CGFloat {
    cornerRadius ?? defaultCornerRadius
  }

  private var defaultCornerRadius: CGFloat {
    if size <= 24 { return SubStoreMetrics.Radius.tinyTile }
    if size <= 30 { return SubStoreMetrics.Radius.smallTile }
    return SubStoreMetrics.Radius.regularTile
  }

  private var effectiveImage: UIImage? {
    guard let url = normalizedURL else { return nil }
    if loadedURL == url, let loadedImage {
      return loadedImage
    }
    return ResourceIconMemoryCache.shared.image(for: url)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)

    ZStack {
      if let uiImage = effectiveImage {
        shape.fill(tileFill)
        renderedImage(uiImage)
          .frame(width: size, height: size)
          .clipped()
      } else {
        fallbackContent(shape: shape)
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .overlay {
      shape.strokeBorder(tileBorder, lineWidth: SubStoreMetrics.Size.hairline)
    }
    .accessibilityHidden(true)
    .task(id: normalizedURL) {
      await fetchIfNeeded()
    }
  }

  @ViewBuilder
  private func renderedImage(_ uiImage: UIImage) -> some View {
    let base = Image(uiImage: uiImage)
      .renderingMode(isIconColor ? .original : .template)
    let styled = Group {
      switch iconFit {
      case .contain, .inherit:
        base.resizable().scaledToFit()
      case .cover:
        base.resizable().scaledToFill()
      case .fill:
        base.resizable()
      case .none:
        base
      case .scaleDown:
        if uiImage.size.width > size || uiImage.size.height > size {
          base.resizable().scaledToFit()
        } else {
          base
        }
      }
    }
    if isIconColor {
      styled
    } else {
      styled.foregroundStyle(SubStorePalette.ink2)
    }
  }

  @ViewBuilder
  private func fallbackContent(shape: RoundedRectangle) -> some View {
    let tints = SubStorePalette.fallbackTileTints
    let index = ResourceIconURLNormalizer.fallbackTintIndex(for: name, bucketCount: tints.count)
    let palette = tints[index]

    if let fallbackSystemImage {
      shape.fill(tileFill)
      Image(systemName: fallbackSystemImage)
        .font(SubStoreTypography.icon(size * 0.44, .medium))
        .foregroundStyle(SubStorePalette.ink2)
    } else if let initial = ResourceIconURLNormalizer.fallbackInitial(for: name) {
      shape.fill(palette.bg)
      Text(verbatim: initial)
        .font(SubStoreTypography.icon(size * 0.44, .semibold))
        .foregroundStyle(palette.fg)
    } else {
      shape.fill(tileFill)
      Image(systemName: "square.stack.3d.up")
        .font(SubStoreTypography.icon(size * 0.44, .medium))
        .foregroundStyle(SubStorePalette.ink2)
    }
  }

  private func fetchIfNeeded() async {
    guard let url = normalizedURL else {
      loadedImage = nil
      loadedURL = nil
      return
    }
    if let cached = ResourceIconMemoryCache.shared.image(for: url) {
      loadedImage = cached
      loadedURL = url
      return
    }
    guard let data = await ResourceIconLoader.shared.loadData(for: url) else {
      loadedImage = nil
      loadedURL = url
      return
    }
    guard !Task.isCancelled, let decoded = UIImage(data: data) else { return }
    ResourceIconMemoryCache.shared.store(decoded, for: url)
    loadedImage = decoded
    loadedURL = url
  }
}
