import Foundation
import Testing
@testable import InputPilot

@MainActor
struct MappingStoreTests {
    @Test
    func codableRoundtripPersistsMappings() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreRoundtrip"
        let firstKey = KeyboardDeviceKey(vendorId: 1452, productId: 832, transport: "USB", locationId: 123)
        let secondKey = KeyboardDeviceKey(vendorId: 5426, productId: 12, transport: nil, locationId: nil)

        let writer = MappingStore(defaults: defaults, storageKey: storageKey)
        writer.setMapping(deviceKey: firstKey, inputSourceId: "com.apple.keylayout.US")
        writer.setMapping(deviceKey: secondKey, inputSourceId: "com.apple.keylayout.German")

        let reader = MappingStore(defaults: defaults, storageKey: storageKey)

        #expect(reader.getMapping(for: firstKey) == "com.apple.keylayout.US")
        #expect(reader.getMapping(for: secondKey) == "com.apple.keylayout.German")
        #expect(reader.allKnownDeviceKeys().count == 2)
    }

    @Test
    func removeMappingDeletesEntry() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreRemove"
        let key = KeyboardDeviceKey(vendorId: 1452, productId: 832, transport: "USB", locationId: 123)

        let store = MappingStore(defaults: defaults, storageKey: storageKey)
        store.setMapping(deviceKey: key, inputSourceId: "com.apple.keylayout.US")
        #expect(store.getMapping(for: key) == "com.apple.keylayout.US")

        store.removeMapping(deviceKey: key)
        #expect(store.getMapping(for: key) == nil)
        #expect(store.allKnownDeviceKeys().isEmpty)
    }

    @Test
    func validateMappingsReportsMissingOrDisabledSources() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreValidate"
        let validDevice = KeyboardDeviceKey(vendorId: 1452, productId: 832, transport: "USB", locationId: 123)
        let invalidDevice = KeyboardDeviceKey(vendorId: 9999, productId: 111, transport: "BT", locationId: nil)

        let store = MappingStore(defaults: defaults, storageKey: storageKey)
        store.setMapping(deviceKey: validDevice, inputSourceId: "com.apple.keylayout.US")
        store.setMapping(deviceKey: invalidDevice, inputSourceId: "com.apple.keylayout.Missing")

        let conflicts = store.validateMappings(availableEnabledIds: ["com.apple.keylayout.US"])

        #expect(conflicts.count == 1)
        #expect(conflicts.first?.deviceKey == invalidDevice)
        #expect(conflicts.first?.mappedSourceId == "com.apple.keylayout.Missing")
        #expect(conflicts.first?.reason == .missingOrDisabled)
    }

    @Test
    func perDeviceFallbackRoundtripPersistsWithoutMapping() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreFallbackRoundtrip"
        let deviceKey = KeyboardDeviceKey(vendorId: 1452, productId: 832, transport: "USB", locationId: 123)

        let writer = MappingStore(defaults: defaults, storageKey: storageKey)
        writer.setPerDeviceFallback(deviceKey: deviceKey, inputSourceId: "com.apple.keylayout.US")

        let reader = MappingStore(defaults: defaults, storageKey: storageKey)

        #expect(reader.getMapping(for: deviceKey) == nil)
        #expect(reader.getPerDeviceFallback(for: deviceKey) == "com.apple.keylayout.US")
        #expect(reader.allKnownDeviceKeys().contains(deviceKey))
    }

    /// What 1.0.0 to 1.1.0 wrote, byte for byte. If this fails, an update
    /// would lose every user's mappings.
    @Test
    func mappingsStoredByEarlierReleasesAreStillFound() {
        let defaults = MemoryDefaults()
        defaults.set(Data("""
        [{"deviceKey":{"fingerprint":{"isBuiltIn":false,"locationId":123,"productId":832,\
        "productName":"Apple Keyboard","transport":"USB","vendorId":1452},"locationIdHint":123},\
        "inputSourceId":"com.apple.keylayout.US"},\
        {"deviceKey":{"fingerprint":{"isBuiltIn":true,"transport":"SPI"}},\
        "perDeviceFallbackInputSourceId":"com.apple.keylayout.German"}]
        """.utf8), forKey: "keyboardDeviceInputSourceMappings")
        let keyboard = ActiveKeyboardDevice(
            vendorId: 1452,
            productId: 832,
            productName: "Apple Keyboard",
            transport: "USB",
            locationId: 123
        )
        let builtIn = ActiveKeyboardDevice(
            vendorId: nil,
            productId: nil,
            productName: nil,
            transport: "SPI",
            locationId: nil,
            isBuiltIn: true
        )

        let store = MappingStore(defaults: defaults)

        #expect(store.getMapping(for: KeyboardDeviceKey(device: keyboard)) == "com.apple.keylayout.US")
        #expect(store.getPerDeviceFallback(for: KeyboardDeviceKey(device: builtIn)) == "com.apple.keylayout.German")
        #expect(store.allKnownDeviceKeys().count == 2)
    }

    @Test
    func corruptPayloadYieldsEmptyMappingsAndPreservesBackup() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreCorrupt"
        let corruptData = Data([0xFF, 0x00, 0x7B, 0x22])
        defaults.set(corruptData, forKey: storageKey)

        let store = MappingStore(defaults: defaults, storageKey: storageKey)

        #expect(store.allKnownDeviceKeys().isEmpty)
        #expect(defaults.data(forKey: store.corruptedBackupKey) == corruptData)
        #expect(defaults.data(forKey: storageKey) == corruptData)
    }

    @Test
    func corruptPayloadBackupSurvivesSubsequentSetMapping() throws {
        let defaults = MemoryDefaults()

        let storageKey = "mappingStoreCorruptOverwrite"
        let corruptData = Data([0xFF, 0x00, 0x7B, 0x22])
        defaults.set(corruptData, forKey: storageKey)

        let store = MappingStore(defaults: defaults, storageKey: storageKey)
        let key = KeyboardDeviceKey(vendorId: 1452, productId: 832, transport: "USB", locationId: 123)
        store.setMapping(deviceKey: key, inputSourceId: "com.apple.keylayout.US")

        #expect(store.getMapping(for: key) == "com.apple.keylayout.US")
        #expect(store.allKnownDeviceKeys() == [key])
        #expect(defaults.data(forKey: store.corruptedBackupKey) == corruptData)
    }
}
