import SwiftUI

/// 全局模态拉起的实时日志 Sheet（复用统一 `SubStoreLogsContentView` + 全局 Toast 宿主）。
struct BackendLogsSheet: View {
  var body: some View {
    NavigationStack {
      SubStoreLogsContentView(presentedInSheet: true)
    }
    .tint(SubStorePalette.control)
    .subStoreSheet(desk: true)
    .overlay(alignment: .bottom) {
      SubStoreToastHost(bottomPadding: 18)
    }
  }
}
