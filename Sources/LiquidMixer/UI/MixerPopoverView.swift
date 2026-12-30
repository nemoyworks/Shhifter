import AppKit
import SwiftUI

@MainActor
@Observable
final class MixerPresentation {
    private(set) var isPresented = false
    private(set) var showsOutputs = false
    private(set) var reservesOutputSpace = false

    @ObservationIgnored private var pendingExpansion: Task<Void, Never>?

    func setPresented(_ presented: Bool, reduceMotion: Bool) {
        let motion: Animation? = reduceMotion
            ? .easeOut(duration: 0.08)
            : (presented ? .easeOut(duration: 0.18) : .easeIn(duration: 0.12))
        withAnimation(motion) {
            isPresented = presented
        }
    }

    func setExpanded(_ expanded: Bool, reduceMotion: Bool) {
        pendingExpansion?.cancel()
        if expanded && !reservesOutputSpace {
            // AppKit must commit the new hosting bounds outside the SwiftUI animation.
            reservesOutputSpace = true
            pendingExpansion = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                self?.animate(true, reduceMotion: reduceMotion)
            }
        } else {
            animate(expanded, reduceMotion: reduceMotion)
        }
    }

    private func animate(_ expanded: Bool, reduceMotion: Bool) {
        let motion: Animation? = reduceMotion ? nil : .smooth(duration: 0.32)
        withAnimation(motion, completionCriteria: .removed) {
            showsOutputs = expanded
        } completion: { [weak self] in
            guard let self, !self.showsOutputs else { return }
            self.reservesOutputSpace = false
        }
    }

    func reset() {
        pendingExpansion?.cancel()
        isPresented = false
        showsOutputs = false
        reservesOutputSpace = false
    }
}

struct MixerPopoverView: View {
    nonisolated static let panelWidth: CGFloat = 312

    @Bindable var engine: AudioMixerEngine
    let presentation: MixerPresentation
    @State private var hasAccessibility = MediaKeyInterceptor.hasAccessibilityPermission
    @State private var expandedEQAppIDs: Set<String> = []

    let onContentSizeChanged: (CGSize) -> Void

    var body: some View {
        let hasSound = engine.defaultOutputDevice != nil
        let extra = SoundOutputCard.drawerHeight(for: engine.outputDevices.count)
        // The window grows once before unfolding, then shrinks only after folding.
        let reserved = presentation.reservesOutputSpace ? extra : 0

        VStack(spacing: 12) {
            if let device = engine.defaultOutputDevice {
                SoundOutputCard(engine: engine, device: device, presentation: presentation)
            }

            VStack(spacing: 12) {
                if engine.audioCapturePermissionDenied { permissionBanner }
                if !hasAccessibility { accessibilityBanner }
                appsSection
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                let header = hasSound ? SoundOutputCard.compactHeight + 12 + reserved : 0
                return CGSize(width: Self.panelWidth, height: proxy.size.height + header + 20)
            } action: { newSize in
                onContentSizeChanged(newSize)
            }
        }
        .padding(10)
        .frame(width: Self.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(presentation.isPresented ? 1 : 0)
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onAppear {
            hasAccessibility = MediaKeyInterceptor.hasAccessibilityPermission
        }
        .task(id: presentation.isPresented) {
            guard presentation.isPresented else { return }
            while !Task.isCancelled {
                engine.sampleAudioLevels()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        .task(id: hasAccessibility) {
            while !hasAccessibility && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                let current = MediaKeyInterceptor.hasAccessibilityPermission
                if current != hasAccessibility {
                    hasAccessibility = current
                }
            }
        }
    }

    // MARK: - Per-App Streams

    @ViewBuilder
    private var appsSection: some View {
        if engine.appStreams.isEmpty {
            NativeLiquidGlass {
                HStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Text(L10n.tr("No active audio apps"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        } else {
            let maxAppsHeight: CGFloat = 560
            ViewThatFits(in: .vertical) {
                appCardsStack
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    appCardsStack
                }
                .scrollIndicators(.never)
                .frame(maxHeight: maxAppsHeight)
            }
        }
    }

    private var appCardsStack: some View {
        VStack(spacing: 12) {
            ForEach(engine.appStreams) { app in
                appCard(for: app)
            }
        }
    }

    @ViewBuilder
    private func appCard(for app: AppAudioStream) -> some View {
        let isEQExpanded = expandedEQAppIDs.contains(app.id)
        let volumeBinding = Binding<Float>(
            get: {
                engine.appStreams.first(where: { $0.id == app.id })?.volume ?? app.volume
            },
            set: {
                engine.setAppVolume($0, for: app.id)
            }
        )

        let isSolo = engine.soloAppID == app.id
        let isDucked = engine.isAppDucked(app)
        let pctText = "\(Int(round(app.volume * 100)))%"
        let subtitleText = app.isMuted ? L10n.tr("Muted") : (isSolo ? "\(L10n.tr("Solo")) • \(pctText)" : (isDucked ? "\(L10n.tr("Ducked")) • \(pctText)" : pctText))
        LiquidGlassCard(
            title: app.name,
            subtitle: subtitleText,
            volume: volumeBinding,
            maxValue: AudioDSP.maxVolume,
            isMuted: app.isMuted,
            levelMeter: engine.audioLevels[app.id] ?? 0,
            allowVerticalScroll: engine.appStreams.count <= 4 && expandedEQAppIDs.isEmpty,
            leadingIcon: {
                Button {
                    engine.toggleAppMute(for: app.id)
                } label: {
                    if let nsIcon = app.icon {
                        Image(nsImage: nsIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .opacity(app.isMuted ? 0.45 : 1.0)
                    } else {
                        Image(systemName: "app.fill")
                            .font(.system(size: 15))
                    }
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Click to Mute / Unmute %@", app.name))
                .accessibilityLabel(app.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
            },
            trailingButton: {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.smooth(duration: 0.22)) {
                            if isEQExpanded {
                                expandedEQAppIDs.remove(app.id)
                            } else {
                                expandedEQAppIDs.insert(app.id)
                            }
                        }
                    } label: {
                        let eqActive = !app.eq.isFlat || isEQExpanded || abs(app.pan) > 0.01 || app.isMono || app.isNormalized
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(eqActive ? Color.white : Color.white.opacity(0.85))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(eqActive ? 0.28 : 0.14)))
                            .overlay(Circle().stroke(Color.white.opacity(eqActive ? 0.38 : 0), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("5-Band Equalizer"))
                    .accessibilityLabel("\(app.name) \(L10n.tr("5-Band Equalizer"))")
                    .accessibilityAddTraits(isEQExpanded ? .isSelected : [])

                    Button {
                        engine.toggleAppMute(for: app.id)
                    } label: {
                        Image(systemName: app.speakerIconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(app.isMuted ? Color.white.opacity(0.45) : Color.white.opacity(0.9))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(app.isMuted ? 0.08 : 0.16)))
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.18), value: app.speakerIconName)
                    }
                    .buttonStyle(.plain)
                    .help(app.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
                    .accessibilityLabel("\(app.name) \(app.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))")
                }
            },
            footerContent: {
                if isEQExpanded {
                    appEQDrawer(for: app)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        )
        .contextMenu {
            Button(isSolo ? L10n.tr("Disable Solo") : L10n.tr("Solo %@", app.name)) {
                engine.toggleSolo(for: app.id)
            }
            Button(app.isMono ? L10n.tr("Stereo (Disable Mono)") : L10n.tr("Mono Mixdown")) {
                engine.toggleAppMono(for: app.id)
            }
            Button(app.isNormalized ? L10n.tr("Disable Night Normalizer") : L10n.tr("Night Normalizer")) {
                engine.toggleAppNormalized(for: app.id)
            }
            Divider()
            Button(L10n.tr("Reset Volume, Pan & EQ")) {
                engine.resetAppVolume(for: app.id)
            }
            if !app.eq.isFlat {
                Button(L10n.tr("Reset EQ Only")) {
                    engine.setAppEQ(.flat, for: app.id)
                }
            }
            Button(app.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute")) {
                engine.toggleAppMute(for: app.id)
            }
            Divider()
            Button(L10n.tr("Hide %@", app.name)) {
                expandedEQAppIDs.remove(app.id)
                engine.hideApp(for: app.id)
            }
            if engine.hasHiddenApps {
                Button(L10n.tr("Show Hidden Apps")) {
                    engine.unhideAllApps()
                }
            }
            Button(L10n.tr("Reset All Apps to 100%")) {
                expandedEQAppIDs.removeAll()
                engine.resetAllAppVolumes()
            }
        }
    }

    private func appEQDrawer(for app: AppAudioStream) -> some View {
        let eq = engine.appStreams.first(where: { $0.id == app.id })?.eq ?? app.eq
        return VStack(spacing: 10) {
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 1)

            HStack(spacing: 4) {
                ForEach(AppEQSettings.presets, id: \.name) { preset in
                    let isSelected = eq == preset.settings
                    Button {
                        withAnimation(.smooth(duration: 0.22)) {
                            engine.setAppEQ(preset.settings, for: app.id)
                        }
                    } label: {
                        Text(L10n.tr(preset.name))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.72))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(isSelected ? Color.white.opacity(0.24) : Color.white.opacity(0.07))
                            )
                            .overlay(
                                Capsule().stroke(Color.white.opacity(isSelected ? 0.35 : 0.08), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { band in
                    let db = eq.bands[band]
                    VStack(spacing: 5) {
                        Text(db > 0.05 ? "+\(Int(round(db)))" : (db < -0.05 ? "\(Int(round(db)))" : "0"))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(db > 0.05 ? Color.cyan : (db < -0.05 ? Color.white.opacity(0.85) : Color.white.opacity(0.45)))

                        VerticalLiquidEQSlider(
                            value: Binding(
                                get: {
                                    engine.appStreams.first(where: { $0.id == app.id })?.eq.bands[band] ?? eq.bands[band]
                                },
                                set: { newVal in
                                    var updated = engine.appStreams.first(where: { $0.id == app.id })?.eq ?? eq
                                    updated.bands[band] = newVal
                                    engine.setAppEQ(updated, for: app.id)
                                }
                            ),
                            minValue: AppEQSettings.minDB,
                            maxValue: AppEQSettings.maxDB,
                            bandLabel: AppEQSettings.bandLabels[band]
                        )

                        Text(AppEQSettings.bandLabels[band])
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.16))
            )

            // L/R Balance + Norm + Mono + Solo strip
            let currentPan = engine.appStreams.first(where: { $0.id == app.id })?.pan ?? app.pan
            let currentMono = engine.appStreams.first(where: { $0.id == app.id })?.isMono ?? app.isMono
            let currentNorm = engine.appStreams.first(where: { $0.id == app.id })?.isNormalized ?? app.isNormalized
            let isSolo = engine.soloAppID == app.id
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text("L")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(currentPan < -0.05 ? Color.cyan : Color.white.opacity(0.55))
                    LiquidBalanceSlider(
                        value: Binding(
                            get: { engine.appStreams.first(where: { $0.id == app.id })?.pan ?? currentPan },
                            set: { engine.setAppPan($0, for: app.id) }
                        )
                    )
                    Text("R")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(currentPan > 0.05 ? Color.cyan : Color.white.opacity(0.55))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.07)))

                Button {
                    engine.toggleAppNormalized(for: app.id)
                } label: {
                    Text(L10n.tr("Norm"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(currentNorm ? Color.white : Color.white.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(currentNorm ? Color.purple.opacity(0.45) : Color.white.opacity(0.08)))
                        .overlay(Capsule().stroke(Color.white.opacity(currentNorm ? 0.45 : 0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Night Normalizer"))
                .accessibilityLabel(L10n.tr("Night Normalizer"))
                .accessibilityAddTraits(currentNorm ? .isSelected : [])

                Button {
                    engine.toggleAppMono(for: app.id)
                } label: {
                    Text(L10n.tr("Mono"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(currentMono ? Color.white : Color.white.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(currentMono ? Color.cyan.opacity(0.32) : Color.white.opacity(0.08)))
                        .overlay(Capsule().stroke(Color.white.opacity(currentMono ? 0.45 : 0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(currentMono ? .isSelected : [])

                Button {
                    engine.toggleSolo(for: app.id)
                } label: {
                    Text(L10n.tr("Solo"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSolo ? Color.black : Color.white.opacity(0.78))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(isSolo ? Color.yellow.opacity(0.92) : Color.white.opacity(0.08)))
                        .overlay(Capsule().stroke(Color.white.opacity(isSolo ? 0.6 : 0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSolo ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    // MARK: - Permission Banner

    private var permissionBanner: some View {
        NativeLiquidGlass(cornerRadius: 22) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.yellow)

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("System Audio Permission Needed"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(L10n.tr("Allow system audio only. Screen recording is not needed."))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.7))
                }

                Spacer()

                Button {
                    engine.openSystemAudioCaptureSettings()
                } label: {
                    Text(L10n.tr("Open"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
    }

    // MARK: - Accessibility Banner (Volume Keys OSD Replacement)

    private var accessibilityBanner: some View {
        NativeLiquidGlass(cornerRadius: 22) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard.badge.ellipsis")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Replace macOS Volume HUD"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(L10n.tr("Grant Accessibility to intercept F11/F12 keys."))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.7))
                }

                Spacer()

                Button {
                    MediaKeyInterceptor.promptAccessibilityPermission()
                } label: {
                    Text(L10n.tr("Allow"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
    }
}
