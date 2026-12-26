import AppKit
import ApplicationServices
import Foundation
import os

private let mediaLog = Logger(subsystem: "com.liquidmixer.app", category: "MediaKeys")

enum VolumeKeyEvent: Sendable {
    case up
    case down
    case mute
}

/// Intercepts hardware/media volume keys (F11, F12, Mute) via CGEventTap
/// and suppresses the native macOS volume HUD when Accessibility permission is granted.
final class MediaKeyInterceptor: @unchecked Sendable {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let onKey: @Sendable (VolumeKeyEvent) -> Void

    private(set) var isActive = false

    init(onKey: @escaping @Sendable (VolumeKeyEvent) -> Void) {
        self.onKey = onKey
    }

    deinit {
        stop()
    }

    static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    static func promptAccessibilityPermission() {
        NSApp.activate()
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func start() -> Bool {
        if isActive { return true }
        let axTrusted = Self.hasAccessibilityPermission
        let listenAccess = CGPreflightListenEventAccess()
        mediaLog.info("MediaKeyInterceptor.start() axTrusted=\(axTrusted) listenAccess=\(listenAccess)")
        guard axTrusted else {
            isActive = false
            return false
        }

        // NX_SYSDEFINED = 14
        let mask = CGEventMask(1 << 14)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let callback: CGEventTapCallBack = { _, type, event, userInfo -> Unmanaged<CGEvent>? in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
            return interceptor.handleEvent(type: type, event: event)
        }

        // Prefer .cghidEventTap so volume keys are intercepted before system BezelUI/OSD handles them.
        let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        )

        guard let tap else {
            mediaLog.error("CGEvent.tapCreate returned nil!")
            isActive = false
            return false
        }

        mediaLog.info("CGEvent.tapCreate succeeded!")

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isActive = true
        return true
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isActive = false
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == 14,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF0000) >> 16
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0xA)
        let isRepeat = (keyFlags & 0x1) != 0

        // NX_KEYTYPE_SOUND_UP = 0, NX_KEYTYPE_SOUND_DOWN = 1, NX_KEYTYPE_MUTE = 7
        switch keyCode {
        case 0:
            if isKeyDown { onKey(.up) }
            return nil
        case 1:
            if isKeyDown { onKey(.down) }
            return nil
        case 7:
            if isKeyDown && !isRepeat { onKey(.mute) }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
