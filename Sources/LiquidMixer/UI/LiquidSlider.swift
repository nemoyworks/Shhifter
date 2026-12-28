import AppKit
import SwiftUI

/// Maps trackpad / mouse-wheel scroll events into smooth volume deltas.
enum ScrollVolumeHelper {
    static func volumeDelta(
        from event: NSEvent,
        allowVertical: Bool = true
    ) -> Float? {
        let rawY = allowVertical ? event.scrollingDeltaY : 0
        let rawX = event.scrollingDeltaX
        let useX = abs(rawX) > abs(rawY)

        if useX {
            guard abs(rawX) > 0.1 else { return nil }
            let directed = event.isDirectionInvertedFromDevice ? rawX : -rawX
            let scale: Double = event.hasPreciseScrollingDeltas ? 0.0028 : 0.035
            return Float(directed * scale)
        } else {
            guard allowVertical, abs(rawY) > 0.1 else { return nil }
            let directed = event.isDirectionInvertedFromDevice ? -rawY : rawY
            let scale: Double = event.hasPreciseScrollingDeltas ? 0.0028 : 0.035
            return Float(directed * scale)
        }
    }
}

private struct ScrollVolumeModifier: ViewModifier {
    let isHovered: Bool
    let allowVertical: Bool
    let onDelta: (Float) -> Void

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: isHovered) { _, hovering in
                if hovering {
                    installMonitor()
                } else {
                    removeMonitor()
                }
            }
            .onDisappear {
                removeMonitor()
            }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard let delta = ScrollVolumeHelper.volumeDelta(from: event, allowVertical: allowVertical) else {
                return event
            }
            onDelta(delta)
            return nil
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

extension View {
    func onScrollVolume(
        isHovered: Bool,
        allowVertical: Bool = true,
        perform action: @escaping (Float) -> Void
    ) -> some View {
        modifier(ScrollVolumeModifier(isHovered: isHovered, allowVertical: allowVertical, onDelta: action))
    }
}

/// A thin level bar at rest, with a capsule thumb while adjusting volume.
struct LiquidSlider: View {
    @Binding var value: Float
    var isMuted: Bool = false
    var expanded = false
    var onEditingChanged: ((Bool) -> Void)? = nil

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var grabOffset: CGFloat = 0

    private var active: Bool { isHovering || isDragging }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let level = min(1, max(0, CGFloat(value)))
            let thumbWidth = min(expanded ? 20 : 18, width)
            let track: CGFloat = expanded ? 6 : 4
            let end = width * level
            let thumbX = min(width - thumbWidth, max(0, end - thumbWidth / 2))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(expanded ? 0.25 : 0.10))
                    .frame(width: width, height: track)

                Capsule()
                    .fill(Color.white.opacity(isMuted ? 0.30 : 0.98))
                    .frame(width: level == 0 ? 0 : min(width, max(track, end)), height: track)
                    .animation(isDragging ? nil : .interactiveSpring(response: 0.14, dampingFraction: 0.92), value: level)

                // Keep the thumb mounted and fade it smoothly in place on hover/drag.
                Capsule()
                    .fill(Color.white)
                    .frame(width: thumbWidth, height: expanded ? 16 : 14)
                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                    .opacity(expanded || active ? 1 : 0)
                    .animation(.easeInOut(duration: 0.22), value: active)
                    .offset(x: thumbX)
                    .animation(isDragging ? nil : .interactiveSpring(response: 0.14, dampingFraction: 0.92), value: level)
            }
            .frame(width: width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            let start = gesture.startLocation.x
                            let hitThumb = start >= thumbX && start <= thumbX + thumbWidth
                            grabOffset = hitThumb ? start - end : 0
                            isDragging = true
                            onEditingChanged?(true)
                        }
                        let x = gesture.location.x
                        let adjusted = x <= 0 || x >= width ? x : x - grabOffset
                        let next = Float(min(1, max(0, adjusted / width)))
                        if next != value { value = next }
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged?(false)
                    }
            )
            .onHover { isHovering = $0 }
        }
        .frame(height: 26)
    }
}

/// Shared sound card for the mixer and volume HUD.
struct LiquidGlassCard<LeadingIcon: View, TrailingButton: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var volume: Float
    var isMuted: Bool
    var onEditingChanged: ((Bool) -> Void)? = nil
    var showsSpeakerRange = false
    var allowVerticalScroll = true
    let leadingIcon: () -> LeadingIcon
    let trailingButton: () -> TrailingButton

    @State private var isHoveringCard = false
    @State private var isEditingSlider = false

    private var showSubtitle: Bool {
        subtitle != nil && (isHoveringCard || isEditingSlider || isMuted)
    }

    var body: some View {
        NativeLiquidGlass(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(isMuted ? .opacity : .numericText(value: Double((volume * 100).rounded())))
                            .animation(.easeOut(duration: 0.13), value: subtitle)
                            .foregroundStyle(Color.white.opacity(0.65))
                            .opacity(showSubtitle ? 1 : 0)
                            .animation(.easeOut(duration: 0.14), value: showSubtitle)
                            .accessibilityHidden(!showSubtitle)
                    }
                }

                HStack(spacing: 0) {
                    leadingIcon()
                        .frame(width: showsSpeakerRange ? 10 : 16, height: 20)
                        .padding(.trailing, 8)

                    LiquidSlider(
                        value: $volume,
                        isMuted: isMuted,
                        onEditingChanged: { editing in
                            isEditingSlider = editing
                            onEditingChanged?(editing)
                        }
                    )

                    if showsSpeakerRange {
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .frame(width: 21)
                            .padding(.leading, 6)
                            .padding(.trailing, 11)
                            .accessibilityHidden(true)
                    }

                    trailingButton()
                        .padding(.leading, showsSpeakerRange ? 0 : 8)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .frame(minHeight: 64)
        }
        .onHover { isHoveringCard = $0 }
        .onScrollVolume(isHovered: isHoveringCard, allowVertical: allowVerticalScroll) { delta in
            volume = min(1, max(0, volume + delta))
        }
    }
}
