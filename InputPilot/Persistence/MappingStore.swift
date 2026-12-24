import Foundation
import os

final class MappingStore: MappingStoring {
    private struct StoredMapping: Codable {
        let deviceKey: KeyboardDeviceKey
        let inputSourceId: String?
        let perDeviceFallbackInputSourceId: String?
    }

    private struct DeviceConfiguration {
        var mappingInputSourceId: String?
        var perDeviceFallbackInputSourceId: String?
    }

    private let defaults: UserDefaults
    private let storageKey: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let logger = Logger(subsystem: "com.lucagerlich.InputPilot", category: "MappingStore")

    var corruptedBackupKey: String {
        storageKey + ".corrupted"
    }

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "keyboardDeviceInputSourceMappings"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    func getMapping(for deviceKey: KeyboardDeviceKey) -> String? {
        loadConfigurations()[deviceKey]?.mappingInputSourceId
    }

    func setMapping(deviceKey: KeyboardDeviceKey, inputSourceId: String) {
        var configurations = loadConfigurations()
        var configuration = configurations[deviceKey] ?? DeviceConfiguration()
        configuration.mappingInputSourceId = InputSourceInfo.normalizedId(inputSourceId)
        configurations[deviceKey] = configuration
        saveConfigurations(configurations)
    }

    func getPerDeviceFallback(for deviceKey: KeyboardDeviceKey) -> String? {
        loadConfigurations()[deviceKey]?.perDeviceFallbackInputSourceId
    }

    func setPerDeviceFallback(deviceKey: KeyboardDeviceKey, inputSourceId: String?) {
        var configurations = loadConfigurations()
        var configuration = configurations[deviceKey] ?? DeviceConfiguration()
        configuration.perDeviceFallbackInputSourceId = InputSourceInfo.normalizedId(inputSourceId)
        configurations[deviceKey] = configuration
        saveConfigurations(configurations)
    }

    func removeMapping(deviceKey: KeyboardDeviceKey) {
        var configurations = loadConfigurations()
        guard var configuration = configurations[deviceKey] else {
            return
        }

        configuration.mappingInputSourceId = nil
        configurations[deviceKey] = configuration
        saveConfigurations(configurations)
    }

    func allKnownDeviceKeys() -> [KeyboardDeviceKey] {
        Array(loadConfigurations().keys)
    }

    func validateMappings(availableEnabledIds: Set<String>) -> [MappingConflict] {
        loadConfigurations()
            .compactMap { deviceKey, configuration -> MappingConflict? in
                guard let sourceId = configuration.mappingInputSourceId else {
                    return nil
                }

                guard !availableEnabledIds.contains(sourceId) else {
                    return nil
                }

                return MappingConflict(
                    deviceKey: deviceKey,
                    mappedSourceId: sourceId,
                    reason: .missingOrDisabled
                )
            }
            .sorted { lhs, rhs in
                if lhs.deviceKey.id == rhs.deviceKey.id {
                    return lhs.mappedSourceId < rhs.mappedSourceId
                }

                return lhs.deviceKey.id < rhs.deviceKey.id
            }
    }

    private func loadConfigurations() -> [KeyboardDeviceKey: DeviceConfiguration] {
        guard let data = defaults.data(forKey: storageKey) else {
            return [:]
        }

        guard let entries = decodeStoredMappings(from: data) else {
            return [:]
        }

        return configurations(from: entries)
    }

    private func configurations(from entries: [StoredMapping]) -> [KeyboardDeviceKey: DeviceConfiguration] {
        var configurations: [KeyboardDeviceKey: DeviceConfiguration] = [:]
        for entry in entries {
            let configuration = DeviceConfiguration(
                mappingInputSourceId: InputSourceInfo.normalizedId(entry.inputSourceId),
                perDeviceFallbackInputSourceId: InputSourceInfo.normalizedId(entry.perDeviceFallbackInputSourceId)
            )

            if configuration.mappingInputSourceId != nil || configuration.perDeviceFallbackInputSourceId != nil {
                configurations[entry.deviceKey] = configuration
            }
        }

        return configurations
    }

    private func decodeStoredMappings(from data: Data) -> [StoredMapping]? {
        if let entries = try? decoder.decode([StoredMapping].self, from: data) {
            return entries
        }

        preserveCorruptedPayload(data)
        return nil
    }

    // Undecodable data must never be overwritten by the next save: preserve it once
    // so a format regression cannot silently destroy every stored mapping.
    private func preserveCorruptedPayload(_ data: Data) {
        guard defaults.data(forKey: corruptedBackupKey) == nil else {
            return
        }

        defaults.set(data, forKey: corruptedBackupKey)
        logger.error("Could not decode stored keyboard mappings (\(data.count) bytes). Raw payload preserved under \(self.corruptedBackupKey, privacy: .public).")
    }

    private func saveConfigurations(_ configurations: [KeyboardDeviceKey: DeviceConfiguration]) {
        let entries = configurations
            .compactMap { deviceKey, configuration -> StoredMapping? in
                let mappingInputSourceId = InputSourceInfo.normalizedId(configuration.mappingInputSourceId)
                let perDeviceFallbackInputSourceId = InputSourceInfo.normalizedId(configuration.perDeviceFallbackInputSourceId)

                guard mappingInputSourceId != nil || perDeviceFallbackInputSourceId != nil else {
                    return nil
                }

                return StoredMapping(
                    deviceKey: deviceKey,
                    inputSourceId: mappingInputSourceId,
                    perDeviceFallbackInputSourceId: perDeviceFallbackInputSourceId
                )
            }
            .sorted { $0.deviceKey.id < $1.deviceKey.id }

        guard let data = try? encoder.encode(entries) else {
            return
        }

        defaults.set(data, forKey: storageKey)
    }
}
