import Foundation

/// Stores per-app volume, mute, EQ, and hidden states, scoped by output device UID with global fallback.
struct AppProfileStore: Sendable {
    var volumes: [String: Float] = [:]
    var mutes: [String: Bool] = [:]
    var pans: [String: Float] = [:]
    var monos: [String: Bool] = [:]
    var normalizers: [String: Bool] = [:]
    var eqs: [String: AppEQSettings] = [:]
    var hiddenApps: Set<String> = []

    static func scopedKey(bundleID: String, deviceUID: String?) -> String {
        guard let deviceUID, !deviceUID.isEmpty else { return bundleID }
        return "\(deviceUID)::\(bundleID)"
    }

    func volume(for bundleID: String, deviceUID: String?) -> Float? {
        if let scoped = volumes[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return volumes[bundleID]
    }

    func isMuted(for bundleID: String, deviceUID: String?) -> Bool? {
        if let scoped = mutes[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return mutes[bundleID]
    }

    func eq(for bundleID: String, deviceUID: String?) -> AppEQSettings? {
        if let scoped = eqs[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return eqs[bundleID]
    }

    func pan(for bundleID: String, deviceUID: String?) -> Float? {
        if let scoped = pans[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return pans[bundleID]
    }

    func isMono(for bundleID: String, deviceUID: String?) -> Bool? {
        if let scoped = monos[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return monos[bundleID]
    }

    func isNormalized(for bundleID: String, deviceUID: String?) -> Bool? {
        if let scoped = normalizers[Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)] {
            return scoped
        }
        return normalizers[bundleID]
    }

    mutating func setVolume(_ volume: Float, isMuted: Bool, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        volumes[key] = volume
        mutes[key] = isMuted
    }

    mutating func setMute(_ isMuted: Bool, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        mutes[key] = isMuted
    }

    mutating func setEQ(_ eq: AppEQSettings, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        if eq.isFlat {
            eqs.removeValue(forKey: key)
        } else {
            eqs[key] = eq
        }
    }

    mutating func setPan(_ pan: Float, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        if abs(pan) < 0.01 {
            pans.removeValue(forKey: key)
        } else {
            pans[key] = max(-1, min(1, pan))
        }
    }

    mutating func setMono(_ isMono: Bool, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        if isMono {
            monos[key] = true
        } else {
            monos.removeValue(forKey: key)
        }
    }

    mutating func setNormalized(_ isNormalized: Bool, for bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        if isNormalized {
            normalizers[key] = true
        } else {
            normalizers.removeValue(forKey: key)
        }
    }

    mutating func reset(bundleID: String, deviceUID: String?) {
        let key = Self.scopedKey(bundleID: bundleID, deviceUID: deviceUID)
        volumes.removeValue(forKey: key)
        mutes.removeValue(forKey: key)
        pans.removeValue(forKey: key)
        monos.removeValue(forKey: key)
        normalizers.removeValue(forKey: key)
        eqs.removeValue(forKey: key)
        volumes.removeValue(forKey: bundleID)
        mutes.removeValue(forKey: bundleID)
        pans.removeValue(forKey: bundleID)
        monos.removeValue(forKey: bundleID)
        normalizers.removeValue(forKey: bundleID)
        eqs.removeValue(forKey: bundleID)
    }

    mutating func resetAll() {
        volumes.removeAll()
        mutes.removeAll()
        pans.removeAll()
        monos.removeAll()
        normalizers.removeAll()
        eqs.removeAll()
    }

    func hasCustomState(for bundleID: String, deviceUID: String?) -> Bool {
        let vol = volume(for: bundleID, deviceUID: deviceUID)
        let muted = isMuted(for: bundleID, deviceUID: deviceUID) ?? false
        let panVal = pan(for: bundleID, deviceUID: deviceUID) ?? 0
        let monoVal = isMono(for: bundleID, deviceUID: deviceUID) ?? false
        let normVal = isNormalized(for: bundleID, deviceUID: deviceUID) ?? false
        let eqSettings = eq(for: bundleID, deviceUID: deviceUID) ?? .flat
        return (vol != nil && abs((vol ?? 1.0) - 1.0) > 0.001) || muted || abs(panVal) > 0.01 || monoVal || normVal || !eqSettings.isFlat
    }
}
