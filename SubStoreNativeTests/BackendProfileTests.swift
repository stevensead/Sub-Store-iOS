import Foundation
import SwiftUI
import Testing

@testable import SubStoreNative

struct BackendProfileTests {
  @Test
  func 后端地址会补全协议并移除末尾斜杠() throws {
    let url = try BackendProfile.normalizedURL(from: "example.com:3000/path///")

    #expect(url.absoluteString == "https://example.com:3000/path")
  }

  @Test
  func 后端地址保留路径前缀并移除查询参数() throws {
    let url = try BackendProfile.normalizedURL(
      from: "https://example.com/sub-store/?token=secret#fragment"
    )

    #expect(url.absoluteString == "https://example.com/sub-store")
  }

  @Test
  func 单独路径前缀使用官方默认域名() throws {
    let url = try BackendProfile.normalizedURL(from: "/sub-store/backend/")

    #expect(url.absoluteString == "https://sub.store/sub-store/backend")
  }

  @Test
  func 不支持的协议会被拒绝() {
    #expect(throws: BackendProfileError.invalidURL) {
      try BackendProfile.normalizedURL(from: "ftp://example.com")
    }
  }

  @Test
  @MainActor
  func 后端完整地址只保存在钥匙串抽象中() throws {
    let suiteName = "BackendProfileTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    let secureStore = InMemorySecureStore()
    let store = BackendProfileStore(defaults: defaults, secureStore: secureStore)
    let baseURL = try #require(URL(string: "https://user:password@example.com/private"))
    let profile = BackendProfile(
      id: UUID(),
      name: "测试后端",
      baseURL: baseURL,
      createdAt: .now
    )

    try store.save(profile)

    let metadata = try #require(defaults.data(forKey: "backendProfiles"))
    #expect(!String(decoding: metadata, as: UTF8.self).contains("password"))
    #expect(store.currentProfile() == profile)
    #expect(secureStore.count == 1)
  }

  @Test
  @MainActor
  func 独立分享地址与接口地址一同隔离存储() throws {
    let suiteName = "BackendProfileShareTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    let secureStore = InMemorySecureStore()
    let store = BackendProfileStore(defaults: defaults, secureStore: secureStore)
    let baseURL = try #require(URL(string: "https://api.example.com/private"))
    let shareBaseURL = try #require(URL(string: "https://share.example.com"))
    let profile = BackendProfile(
      id: UUID(),
      name: "测试后端",
      baseURL: baseURL,
      shareBaseURL: shareBaseURL,
      createdAt: .now
    )

    try store.save(profile)

    let restored = try #require(store.currentProfile())
    #expect(restored.shareBaseURL == shareBaseURL)
    #expect(secureStore.count == 2)
  }

  @Test
  func magicPath可以从官方路径和自建后端生成() throws {
    #expect(try BackendProfile.magicPath(from: "https://sub.store/custom/path") == "/custom/path")
    #expect(
      try BackendProfile.magicPath(from: "http://192.168.1.2:3001/prefix")
        == "192.168.1.2:3001/prefix"
    )
  }

  @Test @MainActor
  func 进入不同连接上下文会使业务Store重新加载() async throws {
    let suiteName = "BackendProfileContextTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }
    let profileStore = BackendProfileStore(
      defaults: defaults,
      secureStore: InMemorySecureStore()
    )
    let state = AppState(
      profileStore: profileStore,
      apiClient: StubEnvAPIClient()
    )
    let original = state.connectionContextID

    _ = try await state.addAndConnectBackend(
      address: "https://example.com/backend",
      name: "生产后端"
    )

    #expect(state.phase == .connected)
    #expect(state.connectionContextID != original)
  }
}

private struct StubEnvAPIClient: APIClient {
  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    let json =
      #"{"status":"success","data":{"backend":"Node","version":"2.34.6","feature":{"share":true,"archive":true}}}"#
    let response = HTTPURLResponse(
      url: baseURL,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
    return try endpoint.decode(Data(json.utf8), response)
  }
}

private final class InMemorySecureStore: SecureStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Data] = [:]

  var count: Int {
    lock.withLock {
      values.count
    }
  }

  func set(_ data: Data, for key: String) {
    lock.withLock {
      values[key] = data
    }
  }

  func data(for key: String) -> Data? {
    lock.withLock {
      values[key]
    }
  }

  func removeValue(for key: String) {
    _ = lock.withLock {
      values.removeValue(forKey: key)
    }
  }
}

@Suite(.serialized)
struct BackendEnvironmentRefreshTests {
  @Test @MainActor
  func 刷新后端缓存成功后会重新拉取环境并更新版本与标签能力() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 1_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.45.0","feature":{"share":true,"archive":true,"tags":false}}}"#
    )
    await client.enqueueRefresh(#"{"status":"success"}"#)
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.1","feature":{"share":true,"archive":true,"tags":true}}}"#
    )

    let (state, cleanup) = try makeAppState(client: client, clock: clock)
    defer { cleanup() }

    _ = try await state.addAndConnectBackend(
      address: "https://example.com/backend",
      name: "主后端"
    )
    #expect(state.environment?.version == "2.45.0")
    #expect(state.environment?.supportsTags == false)
    #expect(state.lastEnvironmentRefreshedAt == Date(timeIntervalSince1970: 1_000))

    clock.advance(by: 1)
    try await state.refreshBackendCache()

    #expect(state.phase == .connected)
    #expect(state.environment?.version == "2.46.1")
    #expect(state.environment?.supportsTags == true)
    #expect(state.lastEnvironmentRefreshedAt == Date(timeIntervalSince1970: 1_001))
    #expect(
      await client.recordedPaths()
        == [
          ["api", "utils", "env"],
          ["api", "utils", "refresh"],
          ["api", "utils", "env"],
        ]
    )
  }

  @Test @MainActor
  func 刷新后端缓存后环境接口偶发失败仍视为成功且保留原环境() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 2_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.45.0","feature":{"share":true,"archive":true,"tags":false}}}"#
    )
    await client.enqueueRefresh(#"{"status":"success"}"#)
    await client.enqueueEnvFailure(NetworkError.httpStatus(code: 503, message: "temporary"))

    let (state, cleanup) = try makeAppState(client: client, clock: clock)
    defer { cleanup() }

    _ = try await state.addAndConnectBackend(
      address: "https://example.com/backend",
      name: "主后端"
    )
    let originalEnvironment = state.environment
    let originalRefreshedAt = state.lastEnvironmentRefreshedAt

    clock.advance(by: 10)
    try await state.refreshBackendCache()

    #expect(state.phase == .connected)
    #expect(state.environment == originalEnvironment)
    #expect(state.lastEnvironmentRefreshedAt == originalRefreshedAt)
    #expect(await client.envRequestCount() == 2)
  }

  @Test @MainActor
  func 切后端竞态下过期环境响应不会覆盖新后端() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 3_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.44.0","feature":{"tags":false}}}"#,
      host: "a.example.com"
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.44.9","feature":{"tags":false}}}"#,
      host: "a.example.com",
      suspended: true
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.1","feature":{"tags":true}}}"#,
      host: "b.example.com"
    )

    let (state, cleanup) = try makeAppState(client: client, clock: clock)
    defer { cleanup() }

    let profileA = try await state.addAndConnectBackend(
      address: "https://a.example.com/backend",
      name: "后端 A"
    )
    #expect(state.currentProfile?.id == profileA.id)
    #expect(state.environment?.version == "2.44.0")

    let staleRefreshTask = Task { @MainActor in
      await state.refreshEnvironmentSilently(force: true)
    }
    await client.waitUntilSuspendedEnvArrives(host: "a.example.com")

    clock.advance(by: 5)
    let profileB = try await state.addAndConnectBackend(
      address: "https://b.example.com/backend",
      name: "后端 B"
    )
    #expect(state.currentProfile?.id == profileB.id)
    #expect(state.environment?.version == "2.46.1")
    #expect(state.environment?.supportsTags == true)

    clock.advance(by: 5)
    await client.resumeSuspendedEnv(host: "a.example.com")
    let staleResult = await staleRefreshTask.value

    #expect(staleResult == nil)
    #expect(state.currentProfile?.id == profileB.id)
    #expect(state.environment?.version == "2.46.1")
    #expect(state.environment?.supportsTags == true)
    #expect(state.lastEnvironmentRefreshedAt == Date(timeIntervalSince1970: 3_005))
  }

  @Test @MainActor
  func 后台唤醒回到前台自动刷新环境且冷启动短防抖与瞬态失焦不误触发() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 4_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.45.0","feature":{"tags":false}}}"#
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.0","feature":{"tags":true}}}"#
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.1","feature":{"tags":true}}}"#
    )

    let suiteName = "BackendEnvLifecycleTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let profileStore = BackendProfileStore(
      defaults: defaults,
      secureStore: InMemorySecureStore()
    )
    let profile = BackendProfile(
      id: UUID(),
      name: "测试后端",
      baseURL: try #require(URL(string: "https://example.com/backend")),
      createdAt: clock.current
    )
    try profileStore.save(profile)

    let state = AppState(
      profileStore: profileStore,
      apiClient: client,
      now: { clock.current }
    )

    // 1. 冷启动 bootstrap 完成
    await state.bootstrap()
    #expect(state.phase == .connected)
    #expect(state.environment?.version == "2.45.0")
    #expect(await client.envRequestCount() == 1)

    // 2. 冷启动短防抖窗口内即使经过后台也不双发
    clock.advance(by: 1)
    await state.handleScenePhaseChange(from: .active, to: .inactive)
    await state.handleScenePhaseChange(from: .inactive, to: .background)
    await state.handleScenePhaseChange(from: .background, to: .inactive)
    await state.handleScenePhaseChange(from: .inactive, to: .active)
    #expect(await client.envRequestCount() == 1)

    // 3. 超过防抖窗口但未进入后台（如短时下拉通知栏 .inactive -> .active）不误触发
    clock.advance(by: 10)
    await state.handleScenePhaseChange(from: .active, to: .inactive)
    await state.handleScenePhaseChange(from: .inactive, to: .active)
    #expect(await client.envRequestCount() == 1)

    // 4. 真正进入后台并唤醒回到前台，自动静默拉取最新后端版本
    clock.advance(by: 5)
    await state.handleScenePhaseChange(from: .active, to: .inactive)
    await state.handleScenePhaseChange(from: .inactive, to: .background)
    await state.handleScenePhaseChange(from: .background, to: .inactive)
    await state.handleScenePhaseChange(from: .inactive, to: .active)
    #expect(await client.envRequestCount() == 2)
    #expect(state.environment?.version == "2.46.0")
    #expect(state.environment?.supportsTags == true)

    // 5. 未进后台但超过较长间隔（5 分钟）从 .inactive 切回 .active 时触发兜底刷新
    clock.advance(by: 300)
    await state.handleScenePhaseChange(from: .inactive, to: .active)
    #expect(await client.envRequestCount() == 3)
    #expect(state.environment?.version == "2.46.1")
  }

  @Test @MainActor
  func 并发静默刷新环境会去重复用同一次请求() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 5_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.45.0","feature":{"tags":false}}}"#
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.1","feature":{"tags":true}}}"#,
      suspended: true
    )

    let (state, cleanup) = try makeAppState(client: client, clock: clock)
    defer { cleanup() }

    _ = try await state.addAndConnectBackend(
      address: "https://example.com/backend",
      name: "主后端"
    )
    clock.advance(by: 10)

    let firstTask = Task { @MainActor in
      await state.refreshEnvironmentSilently()
    }
    await client.waitUntilSuspendedEnvArrives(host: "example.com")

    let secondTask = Task { @MainActor in
      await state.refreshEnvironmentSilently(force: true)
    }
    await Task.yield()

    await client.resumeSuspendedEnv(host: "example.com")
    let firstResult = await firstTask.value
    let secondResult = await secondTask.value

    #expect(firstResult?.version == "2.46.1")
    #expect(secondResult?.version == "2.46.1")
    #expect(state.environment?.version == "2.46.1")
    #expect(await client.envRequestCount() == 2)
  }

  @Test @MainActor
  func 测试当前后端连接成功会同步更新当前环境而测试其他后端不会污染() async throws {
    let clock = TestClock(initial: Date(timeIntervalSince1970: 6_000))
    let client = ScriptedEnvironmentAPIClient()
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.45.0","feature":{"tags":false}}}"#,
      host: "a.example.com"
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"2.46.1","feature":{"tags":true}}}"#,
      host: "a.example.com"
    )
    await client.enqueueEnv(
      #"{"status":"success","data":{"backend":"Node","version":"9.9.9","feature":{"tags":false}}}"#,
      host: "other.example.com"
    )

    let (state, cleanup) = try makeAppState(client: client, clock: clock)
    defer { cleanup() }

    let current = try await state.addAndConnectBackend(
      address: "https://a.example.com/backend",
      name: "主后端"
    )
    #expect(state.environment?.version == "2.45.0")

    clock.advance(by: 20)
    let currentProbe = await state.testBackend(current)
    guard case .succeeded(let updatedEnv) = currentProbe else {
      Issue.record("当前后端测连应该成功")
      return
    }
    #expect(updatedEnv.version == "2.46.1")
    #expect(state.environment?.version == "2.46.1")
    #expect(state.environment?.supportsTags == true)
    #expect(state.lastEnvironmentRefreshedAt == Date(timeIntervalSince1970: 6_020))

    clock.advance(by: 20)
    let otherProfile = BackendProfile(
      id: UUID(),
      name: "其他后端",
      baseURL: try #require(URL(string: "https://other.example.com/backend")),
      createdAt: clock.current
    )
    let otherProbe = await state.testBackend(otherProfile)
    guard case .succeeded(let otherEnv) = otherProbe else {
      Issue.record("其他后端测连应该成功")
      return
    }
    #expect(otherEnv.version == "9.9.9")
    #expect(state.environment?.version == "2.46.1")
    #expect(state.lastEnvironmentRefreshedAt == Date(timeIntervalSince1970: 6_020))
  }

  @MainActor
  private func makeAppState(
    client: ScriptedEnvironmentAPIClient,
    clock: TestClock
  ) throws -> (AppState, () -> Void) {
    let suiteName = "BackendEnvRefreshTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let profileStore = BackendProfileStore(
      defaults: defaults,
      secureStore: InMemorySecureStore()
    )
    let state = AppState(
      profileStore: profileStore,
      apiClient: client,
      now: { clock.current }
    )
    return (state, { defaults.removePersistentDomain(forName: suiteName) })
  }
}

private final class TestClock: @unchecked Sendable {
  private let lock = NSLock()
  private var date: Date

  init(initial: Date) {
    date = initial
  }

  var current: Date {
    lock.withLock { date }
  }

  func advance(by seconds: TimeInterval) {
    lock.withLock {
      date = date.addingTimeInterval(seconds)
    }
  }
}

private actor ScriptedEnvironmentAPIClient: APIClient {
  enum ResponseAction {
    case json(String)
    case failure(Error)
  }

  struct EnvStep {
    let host: String?
    let action: ResponseAction
    let suspended: Bool
  }

  private var envSteps: [EnvStep] = []
  private var refreshSteps: [ResponseAction] = []
  private var paths: [[String]] = []
  private var envCount = 0
  private var arrivedHosts: Set<String> = []
  private var arrivalWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
  private var suspendedResponses: [String: CheckedContinuation<Void, Never>] = [:]

  func enqueueEnv(_ json: String, host: String? = nil, suspended: Bool = false) {
    envSteps.append(EnvStep(host: host, action: .json(json), suspended: suspended))
  }

  func enqueueEnvFailure(_ error: Error, host: String? = nil) {
    envSteps.append(EnvStep(host: host, action: .failure(error), suspended: false))
  }

  func enqueueRefresh(_ json: String) {
    refreshSteps.append(.json(json))
  }

  func recordedPaths() -> [[String]] {
    paths
  }

  func envRequestCount() -> Int {
    envCount
  }

  func waitUntilSuspendedEnvArrives(host: String) async {
    if arrivedHosts.contains(host) {
      return
    }
    await withCheckedContinuation { continuation in
      arrivalWaiters[host, default: []].append(continuation)
    }
  }

  func resumeSuspendedEnv(host: String) {
    arrivedHosts.remove(host)
    suspendedResponses.removeValue(forKey: host)?.resume()
  }

  func send<Response: Sendable>(
    _ endpoint: Endpoint<Response>,
    baseURL: URL
  ) async throws -> Response {
    paths.append(endpoint.pathSegments)

    if endpoint.pathSegments == ["api", "utils", "env"] {
      envCount += 1
      let host = baseURL.host ?? ""
      let stepIndex = envSteps.firstIndex { $0.host == nil || $0.host == host }
      guard let stepIndex else {
        throw NetworkError.invalidResponse
      }
      let step = envSteps.remove(at: stepIndex)
      if step.suspended {
        arrivedHosts.insert(host)
        let waiters = arrivalWaiters.removeValue(forKey: host) ?? []
        for waiter in waiters {
          waiter.resume()
        }
        await withCheckedContinuation { continuation in
          suspendedResponses[host] = continuation
        }
      }
      return try decode(step.action, endpoint: endpoint, baseURL: baseURL)
    }

    if endpoint.pathSegments == ["api", "utils", "refresh"] {
      guard !refreshSteps.isEmpty else {
        throw NetworkError.invalidResponse
      }
      let action = refreshSteps.removeFirst()
      return try decode(action, endpoint: endpoint, baseURL: baseURL)
    }

    throw NetworkError.invalidResponse
  }

  private func decode<Response: Sendable>(
    _ action: ResponseAction,
    endpoint: Endpoint<Response>,
    baseURL: URL
  ) throws -> Response {
    switch action {
    case .json(let json):
      let response = HTTPURLResponse(
        url: baseURL,
        statusCode: 200,
        httpVersion: "HTTP/1.1",
        headerFields: nil
      )!
      return try endpoint.decode(Data(json.utf8), response)
    case .failure(let error):
      throw error
    }
  }
}
