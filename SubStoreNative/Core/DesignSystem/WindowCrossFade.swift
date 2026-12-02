import UIKit

/// 切换明暗外观时在当前 Key Window 顶部覆盖全屏快照并做 0.3s 交叉淡化，彻底消除瞬间跳变闪烁。
/// 淡入淡出不属于空间位移，因此在开启“减弱动态效果”时同样保持平滑柔和过渡。
@MainActor
enum WindowCrossFade {
  static func perform(
    duration: TimeInterval = SubStoreMetrics.Motion.crossFadeDuration,
    _ change: () -> Void
  ) {
    run(duration: duration, change)
  }

  static func run(
    duration: TimeInterval = SubStoreMetrics.Motion.crossFadeDuration,
    _ change: () -> Void
  ) {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)

    guard let window, let snapshot = window.snapshotView(afterScreenUpdates: false) else {
      change()
      return
    }

    snapshot.isUserInteractionEnabled = false
    window.addSubview(snapshot)
    change()

    UIView.animate(
      withDuration: duration,
      delay: 0,
      options: [.curveEaseInOut, .allowUserInteraction]
    ) {
      snapshot.alpha = 0
    } completion: { _ in
      snapshot.removeFromSuperview()
    }
  }
}
