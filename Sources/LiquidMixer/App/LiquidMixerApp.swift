import AppKit
import Carbon
import ServiceManagement
import SwiftUI

@main
struct LiquidMixerApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Key status enables the active glass material in borderless panels.
final class KeyableGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var mixerPanel: KeyableGlassPanel?
    private let mixerPresentation = MixerPresentation()
    private var hudController: VolumeHUDController?
    private var revealTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var eventMonitor: Any?
    private var statusScrollMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var mixerKeyRef: EventHotKeyRef?
    private var mediaKeyInterceptor: MediaKeyInterceptor?
    private var accessibilityPollTimer: Timer?

    private let engine = AudioMixerEngine.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupMixerPanel()

        let hud = VolumeHUDController(engine: engine) { [weak self] in
            self?.openMixerPanel()
        }
        self.hudController = hud

        engine.onExternalVolumeChange = { [weak self] _ in
            guard let self else { return }
            let showHUD = UserDefaults.standard.object(forKey: "LiquidMixer.ShowHUD") as? Bool ?? true
            if showHUD && self.mixerPanel?.isVisible != true {
                self.hudController?.show()
            }
        }

        registerGlobalHotKey()
        setupMediaKeyInterceptor()
        setupDistributedCommands()

        DispatchQueue.main.async { [weak self] in
            self?.openMixerPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMixerPanel()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.scheme == "shhifter" || $0.scheme == "liquidmixer" }) {
            openMixerPanel()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stopAllTaps()
        accessibilityPollTimer?.invalidate()
        mediaKeyInterceptor?.stop()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        if let statusScrollMonitor {
            NSEvent.removeMonitor(statusScrollMonitor)
        }
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let mixerKeyRef {
            UnregisterEventHotKey(mixerKeyRef)
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.wantsLayer = true
            button.imagePosition = .imageOnly
            button.toolTip = "Shhifter"
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.action = #selector(statusItemPressed(_:))
            button.target = self
        }
        self.statusItem = item
        updateStatusIcon(engine.menuBarSymbol)
        engine.onMenuBarSymbolChange = { [weak self] symbol in
            self?.updateStatusIcon(symbol)
        }
        statusScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self,
                  let statusWindow = self.statusItem?.button?.window,
                  event.window == statusWindow,
                  let delta = ScrollVolumeHelper.volumeDelta(from: event, allowVertical: true) else {
                return event
            }
            self.engine.stepMasterVolume(delta: delta)
            let showHUD = UserDefaults.standard.object(forKey: "LiquidMixer.ShowHUD") as? Bool ?? true
            if showHUD && self.mixerPanel?.isVisible != true {
                self.hudController?.show()
            }
            return nil
        }
    }

    private func updateStatusIcon(_ symbol: String) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let button = statusItem?.button,
              let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Shhifter")?
                .withSymbolConfiguration(config) else { return }
        image.isTemplate = true

        if button.image != nil, let layer = button.layer {
            // A single key replaces any unfinished fade when volume changes rapidly.
            let fade = CATransition()
            fade.type = .fade
            fade.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.08 : 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "transition")
        }
        button.image = image
    }

    private func setupMixerPanel() {
        let panel = KeyableGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: MixerPopoverView.panelWidth, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.animationBehavior = .none
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let rootView = MixerPopoverView(
            engine: engine,
            presentation: mixerPresentation,
            onContentSizeChanged: { [weak self] newSize in
                // Let SwiftUI finish the current layout before resizing its window.
                DispatchQueue.main.async { [weak self] in
                    self?.resizeMixerPanel(to: newSize)
                }
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.sizingOptions = []
        hosting.frame = NSRect(x: 0, y: 0, width: MixerPopoverView.panelWidth, height: 240)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.mixerPanel = panel
    }

    @objc private func toggleHUD() {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: "LiquidMixer.ShowHUD") as? Bool ?? true
        defaults.set(!enabled, forKey: "LiquidMixer.ShowHUD")
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("Shhifter launch-at-login toggle failed: %@", error.localizedDescription)
        }
    }

    @objc private func toggleAutoDucking() {
        engine.toggleAutoDucking()
    }

    @objc private func resetAllApps() {
        engine.resetAllAppVolumes()
    }

    @objc private func unhideAllApps() {
        engine.unhideAllApps()
    }

    @objc private func statusItemPressed(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            closeMixerPanel()
            let menu = NSMenu()
            let hud = menu.addItem(withTitle: L10n.tr("Show Volume HUD"), action: #selector(toggleHUD), keyEquivalent: "")
            hud.target = self
            hud.state = (UserDefaults.standard.object(forKey: "LiquidMixer.ShowHUD") as? Bool ?? true) ? .on : .off
            let duck = menu.addItem(withTitle: L10n.tr("Auto-Duck on Calls"), action: #selector(toggleAutoDucking), keyEquivalent: "")
            duck.target = self
            duck.state = engine.autoDuckingEnabled ? .on : .off
            let login = menu.addItem(withTitle: L10n.tr("Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(.separator())
            menu.addItem(withTitle: L10n.tr("Reset All App Volumes"), action: #selector(resetAllApps), keyEquivalent: "").target = self
            if engine.hasHiddenApps {
                menu.addItem(withTitle: L10n.tr("Show Hidden Apps"), action: #selector(unhideAllApps), keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: L10n.tr("Quit Shhifter"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
            NSMenu.popUpContextMenu(menu, with: event, for: sender)
            return
        }
        let point = NSEvent.mouseLocation
        let anchor = sender.window?.convertToScreen(sender.convert(sender.bounds, to: nil))
        let x = anchor.flatMap { $0.contains(point) ? $0.midX : nil } ?? point.x
        // Finish the menu bar event before changing the key window.
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.mixerPanel else { return }
            if panel.isVisible, self.mixerPresentation.isPresented, panel.frame.minX <= x, x <= panel.frame.maxX {
                self.closeMixerPanel()
            } else {
                self.openMixerPanel(click: NSPoint(x: x, y: point.y))
            }
        }
    }

    private func openMixerPanel(click: NSPoint? = nil) {
        guard let panel = mixerPanel else { return }

        engine.refreshAll()
        hudController?.hideNow()

        let panelSize = panel.frame.size
        let pointer = click ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        var x = visible.maxX - panelSize.width - 16
        if let click {
            x = click.x - panelSize.width / 2
        } else if let button = statusItem?.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            if screen.frame.intersects(rect), rect.midX > screen.frame.midX {
                x = rect.midX - panelSize.width / 2
            }
        }
        panel.setFrameOrigin(NSPoint(
            x: max(visible.minX + 8, min(x, visible.maxX - panelSize.width - 8)),
            y: visible.maxY - panelSize.height - 6
        ))
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        let opening = !panel.isVisible || !mixerPresentation.isPresented
        dismissTask?.cancel()
        dismissTask = nil
        panel.alphaValue = 1
        if opening {
            mixerPresentation.setPresented(false, reduceMotion: true)
        }
        panel.makeKeyAndOrderFront(nil)

        if opening {
            // Animate cards directly in SwiftUI (never panel.alphaValue) to avoid a rectangular backing halo.
            revealTask?.cancel()
            revealTask = Task { @MainActor [weak self, weak panel] in
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled, let self, let panel, panel.isVisible else { return }
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.mixerPresentation.setPresented(true, reduceMotion: reduceMotion)
            }
        }

        let openedAt = ProcessInfo.processInfo.systemUptime
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard event.timestamp > openedAt else { return }
            // AppKit delivers global monitor callbacks on the main thread.
            MainActor.assumeIsolated { self?.closeMixerPanel() }
        }
    }

    private func resizeMixerPanel(to newSize: CGSize) {
        guard let panel = mixerPanel, newSize.height > 10 else { return }
        let targetSize = NSSize(width: max(MixerPopoverView.panelWidth, newSize.width), height: newSize.height)
        guard abs(panel.frame.height - targetSize.height) > 1 || abs(panel.frame.width - targetSize.width) > 1 else {
            return
        }
        // Keep the top edge anchored while expanding/collapsing downward, clamped to visible screen.
        let topY = panel.frame.maxY
        let minY = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.minY ?? 0
        let targetY = max(minY + 8, topY - targetSize.height)
        let newOrigin = NSPoint(x: panel.frame.origin.x, y: targetY)
        panel.setFrame(NSRect(origin: newOrigin, size: targetSize), display: true, animate: false)
    }

    private func closeMixerPanel() {
        revealTask?.cancel()
        revealTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        guard let panel = mixerPanel, panel.isVisible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        mixerPresentation.setPresented(false, reduceMotion: reduceMotion)
        let delayMs = reduceMotion ? 90 : 150
        dismissTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, let panel else { return }
            panel.orderOut(nil)
            self.mixerPresentation.reset()
        }
    }

    // MARK: - Global shortcuts

    private func registerGlobalHotKey() {
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C4D5852), id: 1) // 'LMXR'
        let modifiers = UInt32(optionKey | cmdKey)
        let keyCode = UInt32(kVK_ANSI_V)

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                var key = EventHotKeyID()
                guard let userData, let event,
                      GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                      key.signature == 0x4C4D5852 else { return OSStatus(eventNotHandledErr) }
                let id = key.id
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    if id == 2 {
                        delegate.openMixerPanel()
                    } else {
                        delegate.hudController?.show()
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            nil
        )

        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        let result = RegisterEventHotKey(
            UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey | cmdKey),
            EventHotKeyID(signature: hotKeyID.signature, id: 2),
            GetApplicationEventTarget(), 0, &mixerKeyRef
        )
        if result == noErr {
            statusItem?.button?.toolTip = "Shhifter (⌃⌥⌘M)"
        } else {
            NSLog("Shhifter shortcut unavailable (%d)", result)
        }
    }

    // MARK: - Media Key Interception & Control Center Commands

    private func setupMediaKeyInterceptor() {
        let interceptor = MediaKeyInterceptor { [weak self] key in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let step: Float = 1.0 / 16.0
                switch key {
                case .up:
                    self.engine.stepMasterVolume(delta: step)
                case .down:
                    self.engine.stepMasterVolume(delta: -step)
                case .mute:
                    self.engine.toggleMasterMute()
                }
                if self.mixerPanel?.isVisible != true {
                    self.hudController?.show()
                }
            }
        }
        self.mediaKeyInterceptor = interceptor

        if !interceptor.start() {
            // Poll briefly until user grants Accessibility permission.
            let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let interceptor = self.mediaKeyInterceptor else {
                        return
                    }
                    if interceptor.start() {
                        self.accessibilityPollTimer?.invalidate()
                        self.accessibilityPollTimer = nil
                    }
                }
            }
            timer.tolerance = 0.5
            accessibilityPollTimer = timer
        }
    }

    private func setupDistributedCommands() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            forName: Notification.Name("com.liquidmixer.openMixer"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openMixerPanel()
            }
        }

        center.addObserver(
            forName: Notification.Name("com.liquidmixer.toggleMute"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.engine.toggleMasterMute()
                self?.hudController?.show()
            }
        }
    }
}
