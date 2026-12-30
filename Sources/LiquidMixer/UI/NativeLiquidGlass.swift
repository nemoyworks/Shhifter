import SwiftUI

struct NativeLiquidGlass<Content: View>: View {
    var cornerRadius: CGFloat = 24
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content().background(Color(white: 0.20), in: shape)
        } else {
            content()
                .glassEffect(.clear.tint(Color.black.opacity(0.26)), in: shape)
        }
    }
}
