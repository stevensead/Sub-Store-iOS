import SwiftUI

/// 设置页推入式实时日志视图（复用统一 `SubStoreLogsContentView`）。
struct LogsView: View {
  var body: some View {
    SubStoreLogsContentView(presentedInSheet: false)
  }
}
