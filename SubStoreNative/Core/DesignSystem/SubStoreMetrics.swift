import SwiftUI

/// Sub-Store 连续圆角、边距、行高与动效常量。
nonisolated enum SubStoreMetrics {
  /// 全套连续圆角（统一使用 `RoundedRectangle(cornerRadius: ..., style: .continuous)`）。
  enum Radius {
    static let tag: CGFloat = 5
    static let tinyTile: CGFloat = 6
    static let pill: CGFloat = 7
    static let smallTile: CGFloat = 8
    static let smallButton: CGFloat = 9
    static let segmentedThumb: CGFloat = 9
    static let switchTrack: CGFloat = 9
    static let switchKnob: CGFloat = 7
    static let regularButton: CGFloat = 11
    static let segmentedTrack: CGFloat = 11
    static let regularTile: CGFloat = 11
    static let searchField: CGFloat = 12
    static let menuRow: CGFloat = 12
    static let cardButton: CGFloat = 13
    static let banner: CGFloat = 14
    static let option: CGFloat = 14
    static let largeButton: CGFloat = 15
    static let card: CGFloat = 18
    static let formGroup: CGFloat = 18
    static let menuCard: CGFloat = 20
    static let sheetIOS18: CGFloat = 24
    static let sheetIOS26: CGFloat = 40
    static let trayInnerCard: CGFloat = 25
    static let tray: CGFloat = 30

    /// 按系统版本自适应 Sheet 圆角：iOS 26+ 为 40pt，iOS 18–25 为 24pt。
    static var adaptiveSheet: CGFloat {
      if #available(iOS 26.0, *) { sheetIOS26 } else { sheetIOS18 }
    }
  }

  /// 间距与边距规范。
  enum Spacing {
    static let flatListHorizontal: CGFloat = 20
    static let flatRowVertical: CGFloat = 9
    static let sectionTop: CGFloat = 22
    static let sectionTopFirst: CGFloat = 8
    static let sectionTopSubsequent: CGFloat = 18
    static let sectionBottom: CGFloat = 6
    static let formHorizontalMargin: CGFloat = 16
    static let formCardInnerHorizontal: CGFloat = 14
    static let formSectionIndent: CGFloat = 32
    static let formSectionBottom: CGFloat = 8
    static let formFootnoteTop: CGFloat = 8
    static let formBareGap: CGFloat = 12
    static let rowIconGap: CGFloat = 12
    /// 列表行 1.38x 行高微距补偿。
    static let lineHeightTitlePad: CGFloat = 1.5
    static let lineHeightFactsPad: CGFloat = 1.2
    static let lineHeightSectionPad: CGFloat = 1.25
    /// 二级列表页与弹窗列表底部滚动缓冲。
    static let listBottomClearance: CGFloat = 44
    /// 带底部悬浮 TabBar 的一级主 Tab 页面底部滚动缓冲（确保末行可舒适点击与左右滑动 `swipeActions`）。
    static let tabBottomClearance: CGFloat = 76
  }

  /// 尺寸与热区规范。
  enum Size {
    static let minHitTarget: CGFloat = 44
    static let formRegularRowHeight: CGFloat = 50
    static let formCompactRowHeight: CGFloat = 46
    static let buttonSmallHeight: CGFloat = 30
    static let buttonRegularHeight: CGFloat = 36
    static let buttonLargeHeight: CGFloat = 48
    static let glassCircleButton: CGFloat = 42
    static let searchFieldHeight: CGFloat = 38
    static let pillMinHeight: CGFloat = 22
    static let tagMinHeight: CGFloat = 18
    static let listBubble: CGFloat = 30
    static let resourceIconRegular: CGFloat = 36
    static let sheetCloseVisual: CGFloat = 32
    static let hairline: CGFloat = 0.5
  }

  /// 统一动效时长与弹簧曲线。
  enum Motion {
    static let pressDuration: TimeInterval = 0.12
    static let barFadeDuration: TimeInterval = 0.15
    static let segmentedDuration: TimeInterval = 0.22
    static let crossFadeDuration: TimeInterval = 0.30
    static let progressDuration: TimeInterval = 0.30
    static let pageFadeDuration: TimeInterval = 0.22
    static let contentRevealDuration: TimeInterval = 0.26

    static var pressEaseOut: Animation { .easeOut(duration: pressDuration) }
    static var segmentedSnappy: Animation { .snappy(duration: segmentedDuration) }
    static var pageFade: Animation { .easeInOut(duration: pageFadeDuration) }
    static var contentReveal: Animation { .easeOut(duration: contentRevealDuration) }
    static var launchReveal: Animation { .spring(response: 0.44, dampingFraction: 0.90) }
    static var switchPress: Animation { .spring(response: 0.22, dampingFraction: 0.80) }
    static var switchSettle: Animation { .spring(response: 0.30, dampingFraction: 0.68) }
  }
}
