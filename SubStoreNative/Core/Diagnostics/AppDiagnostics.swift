import Foundation

enum AppDiagnostics {
  @MainActor
  static func report(appState: AppState) -> String {
    let bundle = Bundle.main
    let version =
      bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? L10n.tr("未知")
    let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? L10n.tr("未知")
    let environment = appState.environment
    let profileSecurity =
      appState.currentProfile == nil
      ? L10n.tr("未配置") : appState.currentProfile?.usesInsecureHTTP == true ? "HTTP" : "HTTPS"

    let header = L10n.tr("Sub-Store 诊断摘要")
    let footer = L10n.tr("此摘要不包含后端地址、Token、私钥、资源内容或设备标识。")
    return """
      \(header)
      App: \(version) (\(build))
      System: \(ProcessInfo.processInfo.operatingSystemVersionString)
      Locale: \(AppLocalization.currentLocale.identifier)
      Backend: \(environment?.backend ?? L10n.tr("未连接"))
      Backend Version: \(environment?.version ?? L10n.tr("未知"))
      Connection Security: \(profileSecurity)

      \(footer)
      """
  }
}
