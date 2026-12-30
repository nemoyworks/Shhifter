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
    var maxValue: Float = 1.0
    var isMuted: Bool = false
    var expanded = false
    var accessibilityTitle: String = L10n.tr("Volume")
    var onEditingChanged: ((Bool) -> Void)? = nil

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var grabOffset: CGFloat = 0

    private var active: Bool { isHovering || isDragging }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let safeMax = max(0.01, CGFloat(maxValue))
            let level = min(1, max(0, CGFloat(value) / safeMax))
            let thumbWidth = min(expanded ? 20 : 18, width)
            let track: CGFloat = expanded ? 6 : 4
            let end = width * level
            let thumbX = min(width - thumbWidth, max(0, end - thumbWidth / 2))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(expanded ? 0.28 : 0.16))
                    .frame(width: width, height: track)

                if maxValue > 1.05 {
                    let unityX = width * (1.0 / safeMax)
                    Capsule()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 2, height: track + 4)
                        .offset(x: unityX - 1)
                }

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
                        var next = Float(min(safeMax, max(0, (adjusted / width) * safeMax)))
                        if maxValue > 1.05 && abs(next - 1.0) < 0.03 {
                            next = 1.0
                        }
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(isMuted ? L10n.tr("Muted") : "\(Int(round(value * 100)))%")
        .accessibilityAdjustableAction { direction in
            let step: Float = 0.05
            switch direction {
            case .increment:
                value = min(maxValue, value + step)
            case .decrement:
                value = max(0, value - step)
            @unknown default:
                break
            }
        }
    }
}

/// Vertical Liquid Glass fader for per-band EQ (-12...+12 dB) with center 0 dB detent.
struct VerticalLiquidEQSlider: View {
    @Binding var value: Float
    var minValue: Float = -12
    var maxValue: Float = 12
    var bandLabel: String = ""

    @State private var isHovering = false
    @State private var isDragging = false

    private var active: Bool { isHovering || isDragging }

    var body: some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height)
            let range = max(0.01, CGFloat(maxValue - minValue))
            let normalized = min(1, max(0, CGFloat(value - minValue) / range))
            let zeroNorm = min(1, max(0, CGFloat(0 - minValue) / range))
            let yPos = height * (1 - normalized)
            let zeroY = height * (1 - zeroNorm)
            let trackWidth: CGFloat = 4
            let thumbHeight: CGFloat = 11
            let thumbWidth: CGFloat = 18
            let thumbY = min(height - thumbHeight, max(0, yPos - thumbHeight / 2))
            let fillTop = min(yPos, zeroY)
            let fillHeight = abs(yPos - zeroY)
            let isBoosted = value > 0.05

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: trackWidth, height: height)

                // Subtle 0 dB center hairline
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(width: 12, height: 1)
                    .offset(y: zeroY - 0.5)

                if fillHeight > 0.5 {
                    Capsule()
                        .fill(
                            isBoosted
                                ? LinearGradient(colors: [Color.cyan, Color.white.opacity(0.95)], startPoint: .top, endPoint: .bottom)
                                : LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                        )
                        .frame(width: trackWidth, height: fillHeight)
                        .offset(y: fillTop)
                        .animation(isDragging ? nil : .interactiveSpring(response: 0.18, dampingFraction: 0.88), value: normalized)
                }

                // Hardware-style frosted Liquid Glass fader cap
                ZStack {
                    Capsule()
                        .fill(Color.white.opacity(active ? 1.0 : 0.92))
                        .frame(width: thumbWidth, height: thumbHeight)
                        .shadow(color: .black.opacity(0.28), radius: 2.5, y: 1)
                    Capsule()
                        .fill(Color.black.opacity(0.22))
                        .frame(width: 8, height: 1.5)
                }
                .scaleEffect(active ? 1.08 : 1.0)
                .animation(.easeInOut(duration: 0.14), value: active)
                .offset(y: thumbY)
                .animation(isDragging ? nil : .interactiveSpring(response: 0.18, dampingFraction: 0.88), value: normalized)
            }
            .frame(width: proxy.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let y = min(height, max(0, gesture.location.y))
                        let ratio = Float(1 - (y / height))
                        var next = minValue + ratio * (maxValue - minValue)
                        if abs(next) < 0.45 {
                            next = 0
                        }
                        if next != value {
                            value = next
                        }
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onTapGesture(count: 2) {
                value = 0
            }
            .onHover { isHovering = $0 }
        }
        .frame(width: 28, height: 84)
        .onScrollVolume(isHovered: isHovering, allowVertical: true) { delta in
            let next = min(maxValue, max(minValue, value + delta * 12))
            value = abs(next) < 0.25 ? 0 : next
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("%@ Hz", bandLabel))
        .accessibilityValue(L10n.tr("%d dB", Int(round(value))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(maxValue, value + 1)
            case .decrement:
                value = max(minValue, value - 1)
            @unknown default:
                break
            }
        }
    }
}

/// Horizontal Liquid Glass L/R balance slider (-1...1) with center detent.
struct LiquidBalanceSlider: View {
    @Binding var value: Float
    @State private var isHovering = false
    @State private var isDragging = false

    private var active: Bool { isHovering || isDragging }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let norm = min(1, max(0, CGFloat((value + 1) * 0.5)))
            let centerX = width * 0.5
            let xPos = width * norm
            let thumbW: CGFloat = 12
            let thumbX = min(width - thumbW, max(0, xPos - thumbW / 2))
            let fillStart = min(centerX, xPos)
            let fillW = abs(xPos - centerX)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: width, height: 4)

                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: 1.5, height: 10)
                    .offset(x: centerX - 0.75)

                if fillW > 0.5 {
                    Capsule()
                        .fill(Color.cyan.opacity(0.9))
                        .frame(width: fillW, height: 4)
                        .offset(x: fillStart)
                        .animation(isDragging ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.9), value: norm)
                }

                Capsule()
                    .fill(Color.white)
                    .frame(width: thumbW, height: 12)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .opacity(active || abs(value) > 0.01 ? 1 : 0.72)
                    .offset(x: thumbX)
                    .animation(isDragging ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.9), value: norm)
            }
            .frame(width: width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let x = min(width, max(0, gesture.location.x))
                        var next = Float((x / width) * 2 - 1)
                        if abs(next) < 0.08 { next = 0 }
                        if next != value { value = next }
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onTapGesture(count: 2) {
                value = 0
            }
            .onHover { isHovering = $0 }
        }
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Stereo Balance"))
        .accessibilityValue(balanceAccessibilityValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(1, value + 0.1)
            case .decrement:
                value = max(-1, value - 0.1)
            @unknown default:
                break
            }
        }
    }

    private var balanceAccessibilityValue: String {
        let pct = Int(round(abs(value) * 100))
        if pct < 2 { return L10n.tr("Center") }
        return value < 0 ? L10n.tr("Left %d%%", pct) : L10n.tr("Right %d%%", pct)
    }
}

/// Shared sound card for the mixer and volume HUD.
struct LiquidGlassCard<LeadingIcon: View, TrailingButton: View, FooterContent: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var volume: Float
    var maxValue: Float = 1.0
    var isMuted: Bool
    var levelMeter: Float = 0
    var onEditingChanged: ((Bool) -> Void)? = nil
    var showsSpeakerRange = false
    var allowVerticalScroll = true
    let leadingIcon: () -> LeadingIcon
    let trailingButton: () -> TrailingButton
    let footerContent: () -> FooterContent

    @State private var isHoveringCard = false
    @State private var isEditingSlider = false

    init(
        title: String,
        subtitle: String? = nil,
        volume: Binding<Float>,
        maxValue: Float = 1.0,
        isMuted: Bool,
        levelMeter: Float = 0,
        onEditingChanged: ((Bool) -> Void)? = nil,
        showsSpeakerRange: Bool = false,
        allowVerticalScroll: Bool = true,
        @ViewBuilder leadingIcon: @escaping () -> LeadingIcon,
        @ViewBuilder trailingButton: @escaping () -> TrailingButton,
        @ViewBuilder footerContent: @escaping () -> FooterContent = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self._volume = volume
        self.maxValue = maxValue
        self.isMuted = isMuted
        self.levelMeter = levelMeter
        self.onEditingChanged = onEditingChanged
        self.showsSpeakerRange = showsSpeakerRange
        self.allowVerticalScroll = allowVerticalScroll
        self.leadingIcon = leadingIcon
        self.trailingButton = trailingButton
        self.footerContent = footerContent
    }

    private var showSubtitle: Bool {
        subtitle != nil && (isHoveringCard || isEditingSlider || isMuted || volume > 1.001)
    }

    var body: some View {
        NativeLiquidGlass(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineLimit(1)

                        if levelMeter > 0.01 && !isMuted {
                            HStack(alignment: .bottom, spacing: 1.5) {
                                ForEach(0..<3, id: \.self) { bar in
                                    let scale = bar == 0 ? 0.65 : (bar == 1 ? 1.0 : 0.8)
                                    let h = max(3, min(11, CGFloat(levelMeter) * 11 * scale))
                                    Capsule()
                                        .fill(Color.cyan.opacity(0.9))
                                        .frame(width: 2, height: h)
                                }
                            }
                            .frame(height: 11, alignment: .bottom)
                            .animation(.linear(duration: 0.08), value: levelMeter)
                        }

                        Spacer(minLength: 8)

                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(isMuted ? .opacity : .numericText(value: Double((volume * 100).rounded())))
                                .animation(.easeOut(duration: 0.13), value: subtitle)
                                .foregroundStyle(volume > 1.001 && !isMuted ? Color.cyan.opacity(0.9) : Color.white.opacity(0.65))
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
                            maxValue: maxValue,
                            isMuted: isMuted,
                            accessibilityTitle: "\(title) \(L10n.tr("Volume"))",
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

                footerContent()
            }
        }
        .onHover { isHoveringCard = $0 }
        .onScrollVolume(isHovered: isHoveringCard, allowVertical: allowVerticalScroll) { delta in
            volume = min(maxValue, max(0, volume + delta))
        }
    }
}
