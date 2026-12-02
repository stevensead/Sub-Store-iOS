import SwiftUI

struct ImageFitPicker: View {
  @Binding var selection: ImageFitMode?
  @State private var showsHelp = false

  var body: some View {
    LabeledContent {
      Picker("", selection: $selection) {
        Text("跟随全局设置").tag(ImageFitMode?.none)
        ForEach(ImageFitMode.allCases, id: \.self) { mode in
          Text(mode.title).tag(ImageFitMode?.some(mode))
        }
      }
      .labelsHidden()
      .accessibilityIdentifier("图标填充模式选择")
    } label: {
      HStack(spacing: DesignToken.Spacing.extraSmall) {
        Text("图标填充模式")
        Button("图标填充模式说明", systemImage: "info.circle") {
          showsHelp = true
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
      }
    }
    .alert("图标填充模式", isPresented: $showsHelp) {
      Button("关闭") {}
    } message: {
      Text(
        """
        完整显示：保持比例并完整显示长边。
        裁剪填充：保持比例填满区域并裁剪长边。
        拉伸填充：拉伸至整个区域。
        原始尺寸：保持图片原有尺寸。
        自动缩小：在原始尺寸与完整显示中选择较小结果。
        """
      )
    }
  }
}
