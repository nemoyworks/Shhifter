import AppKit
import SwiftUI

/// Floating non-activating Liquid Glass HUD panel triggered on volume changes or hotkey.
@MainActor
final class VolumeHUDController {
    private var panel: KeyableGlassPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var hideGeneration: UInt64 = 0
    private var isInteracting = false
    private let engine: AudioMixerEngine
    private let onOpenMixer: () -> Void

    init(engine: AudioMixerEngine, onOpenMixer: @escaping () -> Void = {}) {
        self.engine = engine
        self.onOpenMixer = onOpenMixer
    }

    func show() {
        ensurePanel()
        guard let panel else { return }

        hideGeneration &+= 1
        hideWorkItem?.cancel()
        positionPanel(panel)

        if !panel.isVisible {
            panel.alphaValue = 0
            // Keep the mixer key during an explicit HUD preview.
            if NSApp.keyWindow == nil {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
        }

        scheduleHide()
    }

    func hideNow() {
        hideWorkItem?.cancel()
        guard let panel, panel.isVisible else { return }
        hideGeneration &+= 1
        let expectedGeneration = hideGeneration
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.hideGeneration == expectedGeneration else { return }
                panel.orderOut(nil)
            }
        }
    }

    private func scheduleHide() {
        hideWorkItem?.cancel()
        guard !isInteracting else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.hideNow()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func ensurePanel() {
        if panel != nil { return }

        let newPanel = KeyableGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: MixerPopoverView.panelWidth - 8, height: 76),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.ignoresMouseEvents = false

        let hudView = VolumeHUDView(
            engine: engine,
            onInteractionChanged: { [weak self] interacting in
                self?.isInteracting = interacting
                if interacting {
                    self?.hideWorkItem?.cancel()
                } else {
                    self?.scheduleHide()
                }
            },
            onOpenMixer: { [weak self] in
                self?.hideNow()
                self?.onOpenMixer()
            }
        )

        let hosting = NSHostingView(rootView: hudView)
        hosting.frame = newPanel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting
        self.panel = newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.maxX - size.width - 16
        let y = visible.maxY - size.height - 12
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct VolumeHUDView: View {
    @Bindable var engine: AudioMixerEngine
    let onInteractionChanged: (Bool) -> Void
    let onOpenMixer: () -> Void

    var body: some View {
        Group {
            if let device = engine.defaultOutputDevice {
                let volumeBinding = Binding<Float>(
                    get: { engine.defaultOutputDevice?.volume ?? device.volume },
                    set: { engine.setMasterVolume($0) }
                )

                LiquidGlassCard(
                    title: L10n.tr("Sound"),
                    subtitle: device.isMuted ? L10n.tr("Muted") : "\(Int(round(device.volume * 100)))%",
                    volume: volumeBinding,
                    isMuted: device.isMuted,
                    onEditingChanged: onInteractionChanged,
                    showsSpeakerRange: !engine.usesHeadphones,
                    leadingIcon: {
                        Button {
                            engine.toggleMasterMute()
                        } label: {
                            Image(systemName: engine.usesHeadphones ? "headphones" : "speaker.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(device.isMuted ? Color.white.opacity(0.45) : Color.white.opacity(0.95))
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.18), value: engine.usesHeadphones)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(device.isMuted ? L10n.tr("Unmute") : L10n.tr("Mute"))
                    },
                    trailingButton: {
                        Button {
                            onOpenMixer()
                        } label: {
                            Image(systemName: "airplayaudio")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("Open Shhifter"))
                        .accessibilityLabel(L10n.tr("Open Shhifter"))
                    }
                )
            }
        }
        .padding(6)
        .onHover { hovering in
            onInteractionChanged(hovering)
        }
    }
}
