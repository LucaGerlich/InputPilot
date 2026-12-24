import Foundation

/// Rules for matching an observed keyboard against the keys InputPilot already
/// knows. Every input arrives as a parameter, so the rules carry no state.
enum DeviceKeyResolver {
    /// The known key an observed device should be filed under, or the observed
    /// key itself when it is a keyboard InputPilot has not seen before.
    ///
    /// A key records where its keyboard was first seen; `lastSeen` holds where
    /// it is now, once it has been typed on since launch.
    static func canonicalKey(
        for observedDeviceKey: KeyboardDeviceKey,
        among existingKeys: [KeyboardDeviceKey],
        lastSeen: [KeyboardDeviceKey: ActiveKeyboardDevice],
        connectedDevices: () -> [ActiveKeyboardDevice]
    ) -> KeyboardDeviceKey {
        func isKeyboard(of key: KeyboardDeviceKey, connectedAt locationId: Int?) -> Bool {
            connectedDevices().contains { device in
                device.locationId == locationId && key.matchesPrimary(of: device.fingerprint)
            }
        }

        let primaryMatches = existingKeys.filter { $0.matchesPrimary(of: observedDeviceKey.fingerprint) }

        if let exactMatch = primaryMatches.first(where: { $0 == observedDeviceKey }) {
            return exactMatch
        }

        if let observedLocationId = observedDeviceKey.locationId {
            if let homeKey = primaryMatches.first(where: { $0.locationId == observedLocationId }) {
                return homeKey
            }

            // Unless that keyboard is back where it was first seen: then this
            // is another one that took its place.
            if let movedKey = primaryMatches.first(where: { lastSeen[$0]?.locationId == observedLocationId }),
               !isKeyboard(of: movedKey, connectedAt: movedKey.locationId) {
                return movedKey
            }
        }

        if let locationAgnosticKey = primaryMatches.first(where: { $0.locationId == nil }) {
            return locationAgnosticKey
        }

        guard !primaryMatches.isEmpty else {
            return observedDeviceKey
        }

        // A known model shows up at a new location. If exactly one known key's
        // location no longer holds a keyboard of that model, that is the
        // keyboard that moved. If every location is still occupied, this is
        // another keyboard of the same model and gets its own key.
        let vacatedKeys = primaryMatches.filter { key in
            !isKeyboard(of: key, connectedAt: key.locationId)
                && !(lastSeen[key].map { isKeyboard(of: key, connectedAt: $0.locationId) } ?? false)
        }

        return vacatedKeys.count == 1 ? vacatedKeys[0] : observedDeviceKey
    }
}
