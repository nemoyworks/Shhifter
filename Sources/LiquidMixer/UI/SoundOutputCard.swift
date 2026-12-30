import AppKit
import CoreAudio
import SwiftUI

struct SoundOutputCard: View {
    @Bindable var engine: AudioMixerEngine
    let device: AudioOutputDevice
    let presentation: MixerPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var editing = false

    nonisolated static let compactHeight: CGFloat = 64
    static func drawerHeight(for count: Int) -> CGFloat {
        // Two dividers, Output heading, row list, footer spacing and settings.
        1 + 27 + CGFloat(min(count, 6)) * 32 + 6 + 32
    }

    private var expanded: Bool { presentation.showsOutputs }

    private func toggle() {
        presentation.setExpanded(!expanded, reduceMotion: reduceMotion)
    }

    var body: some View {
        let height = Self.drawerHeight(for: engine.outputDevices.count)
        NativeLiquidGlass(cornerRadius: expanded ? 17 : 24) {
            VStack(alignment: .leading, spacing: 0) {
                header.frame(height: Self.compactHeight)
                outputList
                    .frame(height: height, alignment: .top)
                    .opacity(expanded ? 1 : 0)
                    .frame(height: expanded ? height : 0, alignment: .top)
                    .clipped()
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
            }
            .frame(maxWidth: .infinity)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.96))
            .buttonStyle(.plain)
        }
        .onHover { hovering = $0 }
        .onScrollVolume(isHovered: hovering, allowVertical: !expanded) { delta in
            engine.stepMasterVolume(delta: delta)
        }
        .onExitCommand { if expanded { toggle() } }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack {
                    Text(L10n.tr("Sound"))
                        .font(.system(size: expanded ? 13 : 12, weight: .semibold))
                    Spacer()
                    Text(device.isMuted ? L10n.tr("Muted") : "\(Int(round(device.volume * 100)))%")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double((device.volume * 100).rounded())))
                        .animation(.easeOut(duration: 0.13), value: device.volume)
                        .opacity(!expanded && (hovering || editing || device.isMuted) ? 0.65 : 0)
                        .animation(.easeOut(duration: 0.14), value: hovering)
                        .accessibilityHidden(true)
                }
                .frame(height: 20)
                .contentShape(Rectangle())
            }
            .help(expanded ? L10n.tr("Hide Output Devices") : L10n.tr("Output Devices"))
            .accessibilityLabel(expanded ? L10n.tr("Hide Output Devices") : L10n.tr("Output Devices"))
            .padding(.top, expanded ? 11 : 7)
            .padding(.leading, expanded ? 14 : 16)
            .padding(.trailing, 14)

            HStack(spacing: 0) {
                Button { engine.toggleMasterMute() } label: {
                    Image(systemName: device.isMuted ? "speaker.slash.fill" : "speaker.fill")
                        .frame(width: expanded ? 15 : 10, height: 26)
                        .contentShape(Rectangle())
                }
                .help(device.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
                .accessibilityLabel(device.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
                LiquidSlider(
                    value: Binding(get: { device.volume }, set: { engine.setMasterVolume($0) }),
                    isMuted: device.isMuted,
                    expanded: expanded,
                    accessibilityTitle: "\(L10n.tr("Sound")) \(L10n.tr("Volume"))",
                    onEditingChanged: { editing = $0 }
                )
                .padding(.leading, expanded ? 5 : 8)
                .padding(.trailing, expanded ? 5 : 6)
                Image(systemName: "speaker.wave.3.fill")
                    .frame(width: expanded ? 25 : 21)
                    .accessibilityHidden(true)
                Button(action: toggle) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .help(L10n.tr("Output Devices"))
                .accessibilityLabel(L10n.tr("Output Devices"))
                .opacity(expanded ? 0 : 1)
                .allowsHitTesting(!expanded)
                .accessibilityHidden(expanded)
                .frame(width: expanded ? 0 : 26)
                .padding(.leading, expanded ? 0 : 11)
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.leading, expanded ? 14 : 16)
            .padding(.trailing, 14)
            .frame(height: expanded ? 33 : 30)
            .offset(y: expanded ? -1 : 0)
            Spacer(minLength: 0)
        }
    }

    private var outputList: some View {
        VStack(alignment: .leading, spacing: 0) {
            separator.padding(.horizontal, 14)
            Text(L10n.tr("Output"))
                .font(.system(size: 12.5, weight: .bold))
                .frame(height: 25)
                .padding(.top, 2)
                .padding(.horizontal, 14)

            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(height: CGFloat(min(6, engine.outputDevices.count)) * 32)

            separator.padding(.horizontal, 5).padding(.top, 5)
            Button(action: openSoundSettings) {
                Text(L10n.tr("Sound Settings…"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, 14)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(engine.outputDevices) { output in
                Button {
                    if !output.isDefault { engine.setDefaultOutputDevice(output) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol(for: output))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white)
                            .frame(width: 26, height: 26)
                            .background(
                                output.isDefault
                                    ? Color(red: 0.04, green: 0.52, blue: 1.0)
                                    : Color.white.opacity(0.22),
                                in: Circle()
                            )
                        Text(output.name)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(output.isDefault ? .isSelected : [])
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.26)).frame(height: 1)
    }

    private func symbol(for output: AudioOutputDevice) -> String {
        if output.name.localizedCaseInsensitiveContains("MacBook") { return "laptopcomputer" }
        if output.name.localizedCaseInsensitiveContains("headphone") { return "headphones" }
        switch output.transportType {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        default: return "speaker.wave.2.fill"
        }
    }

    private func openSoundSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") else { return }
        presentation.setExpanded(false, reduceMotion: reduceMotion)
        NSWorkspace.shared.open(url)
    }
}
