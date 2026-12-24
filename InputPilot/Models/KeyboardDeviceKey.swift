import Foundation

/// Stored as JSON inside every mapping and looked up by equality: renaming or
/// removing a stored property here or in KeyboardFingerprint loses mappings.
struct KeyboardDeviceKey: Hashable, Codable, Identifiable {
    let fingerprint: KeyboardFingerprint
    let locationIdHint: Int?

    var vendorId: Int? {
        fingerprint.vendorId
    }

    var productId: Int? {
        fingerprint.productId
    }

    var transport: String? {
        fingerprint.transport
    }

    var isBuiltIn: Bool {
        fingerprint.isBuiltIn
    }

    var productName: String? {
        fingerprint.productName
    }

    var locationId: Int? {
        locationIdHint ?? fingerprint.locationId
    }

    var primaryIdentifier: String {
        fingerprint.primaryIdentifier
    }

    var id: String {
        let locationPart = locationId.map(String.init) ?? "any-location"
        return "\(primaryIdentifier)-\(locationPart)"
    }

    init(
        vendorId: Int?,
        productId: Int?,
        transport: String?,
        locationId: Int?,
        isBuiltIn: Bool = false,
        productName: String? = nil
    ) {
        self.fingerprint = KeyboardFingerprint(
            vendorId: vendorId,
            productId: productId,
            transport: transport,
            isBuiltIn: isBuiltIn,
            productName: productName,
            locationId: locationId
        )
        self.locationIdHint = locationId
    }

    init(fingerprint: KeyboardFingerprint, locationIdHint: Int?) {
        self.fingerprint = fingerprint
        self.locationIdHint = locationIdHint
    }

    init(device: ActiveKeyboardDevice) {
        self.init(
            fingerprint: device.fingerprint,
            locationIdHint: device.locationId
        )
    }

    func matchesPrimary(of fingerprint: KeyboardFingerprint) -> Bool {
        self.fingerprint.matchesPrimary(of: fingerprint)
    }
}
