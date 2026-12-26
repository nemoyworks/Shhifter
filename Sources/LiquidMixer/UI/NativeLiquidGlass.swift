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
            // Shade the interior while leaving the system's refractive rim exposed.
            content()
                .background(shape.inset(by: 0.75).fill(.black.opacity(0.26)))
                .glassEffect(.regular, in: shape)
        }
    }
}
