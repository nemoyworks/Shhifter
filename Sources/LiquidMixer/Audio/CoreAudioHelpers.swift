import AudioToolbox
import CoreAudio
import Foundation

enum CoreAudioError: Error, LocalizedError {
    case osStatus(OSStatus, String)

    var errorDescription: String? {
        switch self {
        case let .osStatus(status, context):
            return "\(context) (OSStatus: \(status))"
        }
    }
}

enum CoreAudioHelpers {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    static func makeAddress(
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func hasProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> Bool {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        return AudioObjectHasProperty(objectID, &address)
    }

    static func isPropertySettable(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> Bool {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(objectID, &address, &settable)
        return status == noErr && settable.boolValue
    }

    static func getPropertyData<T: BitwiseCopyable>(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        defaultValue: T
    ) -> T? {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        var value = defaultValue
        let status = withUnsafeMutableBytes(of: &value) { rawBuffer in
            AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, rawBuffer.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    static func setPropertyData<T: BitwiseCopyable>(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        value: T
    ) -> OSStatus {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        var mutableValue = value
        let size = UInt32(MemoryLayout<T>.size)
        return withUnsafeBytes(of: &mutableValue) { rawBuffer in
            AudioObjectSetPropertyData(objectID, &address, 0, nil, size, rawBuffer.baseAddress!)
        }
    }

    static func getPropertyArray<T>(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> [T] {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        guard AudioObjectHasProperty(objectID, &address) else { return [] }
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { pointer.deallocate() }
        var actualSize = dataSize
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &actualSize, pointer) == noErr else {
            return []
        }
        let actualCount = Int(actualSize) / MemoryLayout<T>.stride
        return Array(UnsafeBufferPointer(start: pointer, count: actualCount))
    }

    static func getStringProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> String? {
        var address = makeAddress(selector: selector, scope: scope, element: element)
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var unmanagedString: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &unmanagedString)
        guard status == noErr, let cfStr = unmanagedString?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    static func outputStreamCount(for deviceID: AudioObjectID) -> Int {
        let streams: [AudioStreamID] = getPropertyArray(
            objectID: deviceID,
            selector: kAudioDevicePropertyStreams,
            scope: kAudioDevicePropertyScopeOutput
        )
        return streams.count
    }

    static func getVirtualMainVolume(for deviceID: AudioObjectID) -> Float {
        if let vol = getPropertyData(
            objectID: deviceID,
            selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            scope: kAudioDevicePropertyScopeOutput,
            defaultValue: Float32(1.0)
        ) {
            return max(0, min(1, vol))
        }
        // Fallback to channel 1 / 0 scalar volume if virtual main is unavailable.
        for element: UInt32 in [0, 1] {
            if let vol = getPropertyData(
                objectID: deviceID,
                selector: kAudioDevicePropertyVolumeScalar,
                scope: kAudioDevicePropertyScopeOutput,
                element: element,
                defaultValue: Float32(1.0)
            ) {
                return max(0, min(1, vol))
            }
        }
        return 1.0
    }

    static func setVirtualMainVolume(_ volume: Float, for deviceID: AudioObjectID) {
        let clamped = Float32(max(0, min(1, volume)))
        if hasProperty(
            objectID: deviceID,
            selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            scope: kAudioDevicePropertyScopeOutput
        ) {
            _ = setPropertyData(
                objectID: deviceID,
                selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                scope: kAudioDevicePropertyScopeOutput,
                value: clamped
            )
            return
        }
        for element: UInt32 in [0, 1, 2] {
            if isPropertySettable(
                objectID: deviceID,
                selector: kAudioDevicePropertyVolumeScalar,
                scope: kAudioDevicePropertyScopeOutput,
                element: element
            ) {
                _ = setPropertyData(
                    objectID: deviceID,
                    selector: kAudioDevicePropertyVolumeScalar,
                    scope: kAudioDevicePropertyScopeOutput,
                    element: element,
                    value: clamped
                )
            }
        }
    }

    static func getMute(for deviceID: AudioObjectID) -> Bool {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            if let val: UInt32 = getPropertyData(
                objectID: deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioDevicePropertyScopeOutput,
                element: element,
                defaultValue: 0
            ) {
                return val != 0
            }
        }
        return false
    }

    static func setMute(_ muted: Bool, for deviceID: AudioObjectID) {
        let val: UInt32 = muted ? 1 : 0
        if isPropertySettable(
            objectID: deviceID,
            selector: kAudioDevicePropertyMute,
            scope: kAudioDevicePropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        ) {
            _ = setPropertyData(
                objectID: deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioDevicePropertyScopeOutput,
                element: kAudioObjectPropertyElementMain,
                value: val
            )
            return
        }
        for element: UInt32 in [1, 2] {
            if isPropertySettable(
                objectID: deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioDevicePropertyScopeOutput,
                element: element
            ) {
                _ = setPropertyData(
                    objectID: deviceID,
                    selector: kAudioDevicePropertyMute,
                    scope: kAudioDevicePropertyScopeOutput,
                    element: element,
                    value: val
                )
            }
        }
    }
}
