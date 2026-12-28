import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import Observation

@Observable
@MainActor
final class AudioMixerEngine {
    static let shared = AudioMixerEngine()

    private(set) var usesHeadphones = false
    private(set) var menuBarSymbol = "speaker.slash.fill"
    var onMenuBarSymbolChange: ((String) -> Void)?
    var outputDevices: [AudioOutputDevice] = []
    var defaultOutputDevice: AudioOutputDevice? {
        didSet {
            let symbol = defaultOutputDevice?.menuBarSymbol(usesHeadphones: usesHeadphones) ?? "speaker.slash.fill"
            if symbol != menuBarSymbol {
                menuBarSymbol = symbol
                onMenuBarSymbolChange?(symbol)
            }
        }
    }
    var appStreams: [AppAudioStream] = []
    var audioCapturePermissionDenied = false
    var lastErrorMessage: String?

    /// Fired when external hardware volume keys or another app changes the default output volume/mute.
    var onExternalVolumeChange: ((AudioOutputDevice) -> Void)?

    private var tapSessions: [String: ProcessTapSession] = [:]
    private var savedVolumes: [String: Float] = [:]
    private var savedMutes: [String: Bool] = [:]
    private var listenerBlocks: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var observedDeviceID: AudioObjectID = kAudioObjectUnknown
    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pollTimer: Timer?
    private var suppressExternalVolumeHUDUntil: Date = .distantPast

    private let volumeDefaultsKey = "LiquidMixer.SavedAppVolumes"
    private let muteDefaultsKey = "LiquidMixer.SavedAppMutes"

    private init() {
        loadPersistedAppStates()
        refreshAll()
        installSystemListeners()
        startProcessPolling()
    }

    func refreshAll() {
        refreshOutputDevices()
        refreshAppStreams()
    }

    // MARK: - Output Device Control

    func setMasterVolume(_ volume: Float) {
        guard let device = defaultOutputDevice else { return }
        let clamped = max(0, min(1, volume))
        suppressExternalVolumeHUDUntil = Date().addingTimeInterval(0.35)
        CoreAudioHelpers.setVirtualMainVolume(clamped, for: device.id)

        if clamped > 0.001 && device.isMuted {
            CoreAudioHelpers.setMute(false, for: device.id)
        }
        updateLocalDefaultDevice(volume: clamped, isMuted: clamped <= 0.001 ? device.isMuted : false)
    }

    func toggleMasterMute() {
        guard let device = defaultOutputDevice else { return }
        let nextMuted = !device.isMuted
        suppressExternalVolumeHUDUntil = Date().addingTimeInterval(0.35)
        CoreAudioHelpers.setMute(nextMuted, for: device.id)
        updateLocalDefaultDevice(volume: device.volume, isMuted: nextMuted)
    }

    func stepMasterVolume(delta: Float) {
        guard let device = defaultOutputDevice else { return }
        let next = max(0, min(1, device.volume + delta))
        setMasterVolume(next)
    }

    func setDefaultOutputDevice(_ device: AudioOutputDevice) {
        let deviceID = device.id
        let status = CoreAudioHelpers.setPropertyData(
            objectID: CoreAudioHelpers.systemObject,
            selector: kAudioHardwarePropertyDefaultOutputDevice,
            value: deviceID
        )
        if status == noErr {
            // Rebuild active taps onto the new output device.
            let activeApps = appStreams.filter { $0.hasActiveTap }
            for app in activeApps {
                stopTap(for: app.id)
            }
            refreshOutputDevices()
            for app in activeApps {
                syncTapState(for: app)
            }
        } else {
            lastErrorMessage = "Failed to switch output device (OSStatus \(status))"
        }
    }

    // MARK: - Per-App Volume & Mute

    func setAppVolume(_ volume: Float, for appID: String) {
        let clamped = max(0, min(1, volume))
        guard let idx = appStreams.firstIndex(where: { $0.id == appID }) else { return }

        appStreams[idx].volume = clamped
        if clamped > 0.001 && appStreams[idx].isMuted {
            appStreams[idx].isMuted = false
        }

        if let bundleID = appStreams[idx].bundleID {
            savedVolumes[bundleID] = clamped
            savedMutes[bundleID] = appStreams[idx].isMuted
            persistAppStates()
        }

        syncTapState(for: appStreams[idx])
    }

    func toggleAppMute(for appID: String) {
        guard let idx = appStreams.firstIndex(where: { $0.id == appID }) else { return }
        appStreams[idx].isMuted.toggle()

        if let bundleID = appStreams[idx].bundleID {
            savedMutes[bundleID] = appStreams[idx].isMuted
            persistAppStates()
        }

        syncTapState(for: appStreams[idx])
    }

    func resetAppVolume(for appID: String) {
        guard let idx = appStreams.firstIndex(where: { $0.id == appID }) else { return }
        appStreams[idx].volume = 1.0
        appStreams[idx].isMuted = false
        if let bundleID = appStreams[idx].bundleID {
            savedVolumes.removeValue(forKey: bundleID)
            savedMutes.removeValue(forKey: bundleID)
            persistAppStates()
        }
        syncTapState(for: appStreams[idx])
    }

    func openSystemAudioCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Internal Discovery

    private func refreshOutputDevices() {
        let defaultID: AudioObjectID = CoreAudioHelpers.getPropertyData(
            objectID: CoreAudioHelpers.systemObject,
            selector: kAudioHardwarePropertyDefaultOutputDevice,
            defaultValue: kAudioObjectUnknown
        ) ?? kAudioObjectUnknown

        let deviceIDs: [AudioObjectID] = CoreAudioHelpers.getPropertyArray(
            objectID: CoreAudioHelpers.systemObject,
            selector: kAudioHardwarePropertyDevices
        )

        var devices: [AudioOutputDevice] = []
        for devID in deviceIDs {
            guard CoreAudioHelpers.outputStreamCount(for: devID) > 0 else { continue }
            let uid = CoreAudioHelpers.getStringProperty(
                objectID: devID,
                selector: kAudioDevicePropertyDeviceUID
            ) ?? "\(devID)"
            let name = CoreAudioHelpers.getStringProperty(
                objectID: devID,
                selector: kAudioDevicePropertyDeviceNameCFString
            ) ?? "Output Device"
            // Skip our own private aggregate tap devices if any are visible.
            if name.hasPrefix("LiquidMixer Tap") || name.hasPrefix("Shhifter Tap") { continue }

            let transport: UInt32 = CoreAudioHelpers.getPropertyData(
                objectID: devID,
                selector: kAudioDevicePropertyTransportType,
                defaultValue: 0
            ) ?? 0
            let volume = CoreAudioHelpers.getVirtualMainVolume(for: devID)
            let isMuted = CoreAudioHelpers.getMute(for: devID)
            let isDefault = (devID == defaultID)

            devices.append(
                AudioOutputDevice(
                    id: devID,
                    uid: uid,
                    name: name,
                    transportType: transport,
                    volume: volume,
                    isMuted: isMuted,
                    isDefault: isDefault
                )
            )
        }

        outputDevices = devices.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let output = outputDevices.first(where: { $0.isDefault }) ?? outputDevices.first
        usesHeadphones = output.map(Self.isHeadphoneOutput) ?? false
        defaultOutputDevice = output

        if let currentDefault = defaultOutputDevice, currentDefault.id != observedDeviceID {
            installDefaultDeviceListeners(for: currentDefault.id)
        }
    }

    private nonisolated static func isHeadphoneOutput(_ device: AudioOutputDevice) -> Bool {
        let streams: [AudioStreamID] = CoreAudioHelpers.getPropertyArray(
            objectID: device.id, selector: kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput
        )
        for stream in streams {
            let terminal = CoreAudioHelpers.getPropertyData(
                objectID: stream, selector: kAudioStreamPropertyTerminalType, defaultValue: UInt32(0)
            )
            if terminal == kAudioStreamTerminalTypeHeadphones { return true }
        }
        // Some USB and Bluetooth drivers omit the output terminal type.
        let names = ["headphone", "headset", "earphone", "airpods", "earbuds", "earpods",
                     "beats", "наушник", "гарнитур", "sluchátk"]
        return names.contains { device.name.localizedCaseInsensitiveContains($0) }
    }

    private func refreshAppStreams() {
        let processIDs: [AudioObjectID] = CoreAudioHelpers.getPropertyArray(
            objectID: CoreAudioHelpers.systemObject,
            selector: kAudioHardwarePropertyProcessObjectList
        )

        let ownPID = ProcessInfo.processInfo.processIdentifier

        struct GroupedApp {
            var processObjectIDs: [AudioObjectID]
            var pid: pid_t
            var bundleID: String?
            var name: String
            var icon: NSImage?
            var isRunningOutput: Bool
        }

        var grouped: [String: GroupedApp] = [:]

        for procObjID in processIDs {
            let pid: pid_t = CoreAudioHelpers.getPropertyData(
                objectID: procObjID,
                selector: kAudioProcessPropertyPID,
                defaultValue: 0
            ) ?? 0
            guard pid > 0, pid != ownPID else { continue }

            let isRunningOutputVal: UInt32 = CoreAudioHelpers.getPropertyData(
                objectID: procObjID,
                selector: kAudioProcessPropertyIsRunningOutput,
                defaultValue: 0
            ) ?? 0
            let isRunningOutput = isRunningOutputVal != 0

            let rawBundleID = CoreAudioHelpers.getStringProperty(
                objectID: procObjID,
                selector: kAudioProcessPropertyBundleID
            )
            let runningApp = NSRunningApplication(processIdentifier: pid)
            let rawOrAppBundleID = rawBundleID ?? runningApp?.bundleIdentifier

            // Filter out background daemons unless they are actively playing audio & have a name.
            if runningApp == nil && !isRunningOutput { continue }
            if rawOrAppBundleID == "com.apple.audio.DriverHelper" { continue }

            let resolved = resolveDisplayApp(runningApp: runningApp, bundleID: rawOrAppBundleID, pid: pid)
            let canonicalBundleID = resolved.bundleID ?? rawOrAppBundleID
            let key = canonicalBundleID ?? "pid-\(pid)"

            if var entry = grouped[key] {
                if !entry.processObjectIDs.contains(procObjID) {
                    entry.processObjectIDs.append(procObjID)
                }
                entry.isRunningOutput = entry.isRunningOutput || isRunningOutput
                grouped[key] = entry
            } else {
                grouped[key] = GroupedApp(
                    processObjectIDs: [procObjID],
                    pid: pid,
                    bundleID: canonicalBundleID,
                    name: resolved.name,
                    icon: resolved.icon,
                    isRunningOutput: isRunningOutput
                )
            }
        }

        var discovered: [AppAudioStream] = []

        for (key, entry) in grouped {
            let hasCustomSaved = entry.bundleID.flatMap { savedVolumes[$0] != nil || savedMutes[$0] == true } ?? false
            guard entry.isRunningOutput || hasCustomSaved || tapSessions[key] != nil else { continue }

            let sortedProcessIDs = entry.processObjectIDs.sorted()
            let existing = appStreams.first(where: { $0.id == key })
            let volume = existing?.volume ?? entry.bundleID.flatMap { savedVolumes[$0] } ?? 1.0
            let isMuted = existing?.isMuted ?? entry.bundleID.flatMap { savedMutes[$0] } ?? false

            let stream = AppAudioStream(
                id: key,
                processObjectIDs: sortedProcessIDs,
                pid: entry.pid,
                bundleID: entry.bundleID,
                name: entry.name,
                icon: entry.icon,
                volume: volume,
                isMuted: isMuted,
                isRunningOutput: entry.isRunningOutput,
                hasActiveTap: tapSessions[key] != nil
            )
            discovered.append(stream)

            // Restore or update tap if user has a non-default volume/mute saved or helper PIDs changed.
            if entry.isRunningOutput && (volume < 0.999 || isMuted) {
                if let active = tapSessions[key] {
                    if active.processObjectIDs != sortedProcessIDs {
                        syncTapState(for: stream)
                    }
                } else {
                    syncTapState(for: stream)
                }
            }
        }

        // Stop taps for apps that are no longer running.
        let activeKeys = Set(discovered.map(\.id))
        for key in tapSessions.keys where !activeKeys.contains(key) {
            stopTap(for: key)
        }

        appStreams = discovered.sorted { lhs, rhs in
            if lhs.isRunningOutput != rhs.isRunningOutput { return lhs.isRunningOutput }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func resolveDisplayApp(
        runningApp: NSRunningApplication?,
        bundleID: String?,
        pid: pid_t
    ) -> (bundleID: String?, name: String, icon: NSImage?) {
        // Electron/Chromium helper processes (e.g. "Discord Helper (Renderer)") often have no app icon.
        if let app = runningApp, app.activationPolicy == .regular {
            return (app.bundleIdentifier ?? bundleID, app.localizedName ?? "App", app.icon)
        }

        // Safari routes audio through WebKit helper processes (e.g. com.apple.WebKit.GPU / WebContent).
        if let bID = bundleID, bID.hasPrefix("com.apple.WebKit"),
           let safari = NSWorkspace.shared.runningApplications.first(where: {
               $0.activationPolicy == .regular && $0.bundleIdentifier == "com.apple.Safari"
           }) {
            return (safari.bundleIdentifier, safari.localizedName ?? "Safari", safari.icon)
        }

        if let bID = bundleID {
            let parts = bID.split(separator: ".")
            if parts.count >= 3 {
                let prefix = parts.prefix(3).joined(separator: ".")
                if let parent = NSWorkspace.shared.runningApplications.first(where: {
                    $0.activationPolicy == .regular && ($0.bundleIdentifier?.hasPrefix(prefix) == true)
                }) {
                    return (parent.bundleIdentifier ?? prefix, parent.localizedName ?? appNameFallback(bundleID: bID, pid: pid), parent.icon)
                }
            }
        }

        if let rawName = runningApp?.localizedName,
           let baseName = rawName.components(separatedBy: " Helper").first,
           baseName != rawName,
           let parent = NSWorkspace.shared.runningApplications.first(where: {
               $0.activationPolicy == .regular && $0.localizedName == baseName
           }) {
            return (parent.bundleIdentifier ?? bundleID, parent.localizedName ?? baseName, parent.icon)
        }

        let name = runningApp?.localizedName ?? appNameFallback(bundleID: bundleID, pid: pid)
        let icon = runningApp?.icon ?? NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil)
        return (bundleID, name, icon)
    }

    private func appNameFallback(bundleID: String?, pid: pid_t) -> String {
        bundleID?.components(separatedBy: ".").last ?? "Process \(pid)"
    }

    private func syncTapState(for app: AppAudioStream) {
        let needsTap = app.isMuted || app.volume < 0.999

        if !needsTap {
            stopTap(for: app.id)
            if let idx = appStreams.firstIndex(where: { $0.id == app.id }) {
                appStreams[idx].hasActiveTap = false
            }
            return
        }

        if let session = tapSessions[app.id] {
            if session.processObjectIDs == app.processObjectIDs {
                session.updateGain(volume: app.volume, isMuted: app.isMuted)
                return
            }
            // Rebuild tap when the app spawns or closes additional audio helper processes.
            stopTap(for: app.id)
        }

        guard let outputUID = defaultOutputDevice?.uid else { return }
        let session = ProcessTapSession(
            processObjectIDs: app.processObjectIDs,
            outputDeviceUID: outputUID,
            initialVolume: app.volume,
            isMuted: app.isMuted
        )

        do {
            try session.start()
            tapSessions[app.id] = session
            audioCapturePermissionDenied = false
            lastErrorMessage = nil
            if let idx = appStreams.firstIndex(where: { $0.id == app.id }) {
                appStreams[idx].hasActiveTap = true
            }
        } catch let error as CoreAudioError {
            if case let .osStatus(status, _) = error, status == -50 || status == kAudioHardwareIllegalOperationError {
                audioCapturePermissionDenied = true
            }
            lastErrorMessage = error.localizedDescription
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func stopAllTaps() {
        for (_, session) in tapSessions {
            session.stop()
        }
        tapSessions.removeAll()
    }

    private func stopTap(for appID: String) {
        if let session = tapSessions.removeValue(forKey: appID) {
            session.stop()
        }
    }

    private func updateLocalDefaultDevice(volume: Float, isMuted: Bool) {
        if let idx = outputDevices.firstIndex(where: { $0.isDefault }) {
            outputDevices[idx].volume = volume
            outputDevices[idx].isMuted = isMuted
            defaultOutputDevice = outputDevices[idx]
        }
    }

    // MARK: - CoreAudio Listeners & Polling

    private func installSystemListeners() {
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyProcessObjectList
        ]

        for selector in selectors {
            var address = CoreAudioHelpers.makeAddress(selector: selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshAll()
                }
            }
            let status = AudioObjectAddPropertyListenerBlock(
                CoreAudioHelpers.systemObject,
                &address,
                DispatchQueue.main,
                block
            )
            if status == noErr {
                listenerBlocks.append((CoreAudioHelpers.systemObject, address, block))
            }
        }
    }

    private func installDefaultDeviceListeners(for deviceID: AudioObjectID) {
        for (objID, var addr, block) in deviceListeners {
            AudioObjectRemovePropertyListenerBlock(objID, &addr, DispatchQueue.main, block)
        }
        deviceListeners.removeAll()
        observedDeviceID = deviceID

        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput),
            (kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput),
            (kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput)
        ]

        for (selector, scope) in selectors {
            var address = CoreAudioHelpers.makeAddress(selector: selector, scope: scope)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshOutputDevices()
                    if selector != kAudioDevicePropertyDataSource, Date() > self.suppressExternalVolumeHUDUntil,
                       let dev = self.defaultOutputDevice {
                        self.onExternalVolumeChange?(dev)
                    }
                }
            }
            let status = AudioObjectAddPropertyListenerBlock(
                deviceID,
                &address,
                DispatchQueue.main,
                block
            )
            if status == noErr {
                deviceListeners.append((deviceID, address, block))
            }
        }
    }

    private func startProcessPolling() {
        // Lightweight poll for kAudioProcessPropertyIsRunningOutput transitions.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAppStreams()
            }
        }
    }

    // MARK: - Persistence

    private func loadPersistedAppStates() {
        if let vols = UserDefaults.standard.dictionary(forKey: volumeDefaultsKey) as? [String: Double] {
            savedVolumes = vols.mapValues { Float($0) }
        }
        if let mutes = UserDefaults.standard.dictionary(forKey: muteDefaultsKey) as? [String: Bool] {
            savedMutes = mutes
        }
    }

    private func persistAppStates() {
        UserDefaults.standard.set(savedVolumes.mapValues { Double($0) }, forKey: volumeDefaultsKey)
        UserDefaults.standard.set(savedMutes, forKey: muteDefaultsKey)
    }
}
