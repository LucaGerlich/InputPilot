import Foundation
import IOKit.hid
import Testing
@testable import InputPilot

/// Polls until `condition` holds, and fails the test at the call site if it
/// never does. For "nothing happens" checks use `settle()` instead.
@MainActor
func waitFor(
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async {
    for _ in 0..<300 {
        if condition() {
            return
        }

        await Task.yield()
        try? await Task.sleep(for: .milliseconds(5))
    }

    Issue.record("Timed out waiting for a condition.", sourceLocation: sourceLocation)
}

/// Gives pending work time to run before checking that nothing happened. With
/// an `ImmediateClock` the debounce has long fired after 100 ms.
@MainActor
func settle() async {
    try? await Task.sleep(for: .milliseconds(100))
}

/// Keeps test settings out of ~/Library/Preferences, where even a removed
/// suite leaves an empty file behind. Covers what the stores use, no more.
final class MemoryDefaults: UserDefaults {
    private var store: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? {
        store[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        store[defaultName] = value
    }

    override func removeObject(forKey defaultName: String) {
        store[defaultName] = nil
    }
}

@MainActor
final class MockPermissionService: PermissionServicing {
    var accessType: IOHIDAccessType
    private(set) var requestCount = 0

    init(accessType: IOHIDAccessType) {
        self.accessType = accessType
    }

    func checkInputMonitoring() -> IOHIDAccessType {
        accessType
    }

    func requestInputMonitoring() {
        requestCount += 1
        accessType = kIOHIDAccessTypeGranted
    }

    var isGranted: Bool {
        accessType == kIOHIDAccessTypeGranted
    }
}

@MainActor
final class MockHIDKeyboardMonitor: HIDKeyboardMonitoring {
    private var onEvent: ((ActiveKeyboardDevice, KeyboardEventKind) -> Void)?

    var onDeviceRemoved: ((ActiveKeyboardDevice) -> Void)?
    var connected: [ActiveKeyboardDevice] = []
    var allowsPartialOpen = false
    var ignoresFunctionKeys = false
    /// Models IOHIDManagerOpen returning kIOReturnExclusiveAccess because
    /// another app (Karabiner-Elements) holds one of the keyboards.
    var exclusiveAccessMessage: String?
    var startResult = true
    var isRunning = false
    var lastStartErrorMessage: String?
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0

    @discardableResult
    func start(onEvent: @escaping (ActiveKeyboardDevice, KeyboardEventKind) -> Void) -> Bool {
        self.onEvent = onEvent
        startCallCount += 1

        if let exclusiveAccessMessage {
            lastStartErrorMessage = exclusiveAccessMessage
            isRunning = allowsPartialOpen
            return allowsPartialOpen
        }

        if startResult {
            isRunning = true
            lastStartErrorMessage = nil
        }

        return startResult
    }

    func stop() {
        stopCallCount += 1
        isRunning = false
    }

    func connectedDevices() -> [ActiveKeyboardDevice] {
        connected
    }

    func emit(_ device: ActiveKeyboardDevice, kind: KeyboardEventKind = .keyDown(isModifier: false)) {
        onEvent?(device, kind)
    }

    func emitRemoval(_ device: ActiveKeyboardDevice) {
        onDeviceRemoved?(device)
    }
}

@MainActor
final class MockInputSourceService: InputSourceServicing {
    var enabledSources: [InputSourceInfo] = []
    /// Installed but not enabled, like a layout removed in System Settings.
    var disabledSourceNames: [String: String] = [:]
    var currentInputSourceIdValue: String?
    var selectInputSourceResult = true
    /// False models TIS reporting success without the source actually
    /// changing, a known macOS behaviour with some CJK input methods.
    var selectTakesEffect = true
    private(set) var selectCalls: [String] = []

    func listEnabledInputSources() -> [InputSourceInfo] {
        enabledSources
    }

    func installedInputSourceName(id: String) -> String? {
        enabledSources.first(where: { $0.id == id })?.name ?? disabledSourceNames[id]
    }

    func existsEnabledInputSource(id: String) -> Bool {
        enabledSources.contains(where: { $0.id == id })
    }

    func currentInputSourceId() -> String? {
        currentInputSourceIdValue
    }

    func selectInputSource(id: String) -> Bool {
        selectCalls.append(id)

        if selectInputSourceResult, selectTakesEffect {
            currentInputSourceIdValue = id
        }

        return selectInputSourceResult
    }
}

@MainActor
final class MockMappingStore: MappingStoring {
    var mappings: [KeyboardDeviceKey: String] = [:]
    var perDeviceFallbacks: [KeyboardDeviceKey: String] = [:]

    func getMapping(for deviceKey: KeyboardDeviceKey) -> String? {
        mappings[deviceKey]
    }

    func setMapping(deviceKey: KeyboardDeviceKey, inputSourceId: String) {
        mappings[deviceKey] = inputSourceId
    }

    func getPerDeviceFallback(for deviceKey: KeyboardDeviceKey) -> String? {
        perDeviceFallbacks[deviceKey]
    }

    func setPerDeviceFallback(deviceKey: KeyboardDeviceKey, inputSourceId: String?) {
        if let inputSourceId, !inputSourceId.isEmpty {
            perDeviceFallbacks[deviceKey] = inputSourceId
        } else {
            perDeviceFallbacks.removeValue(forKey: deviceKey)
        }
    }

    func removeMapping(deviceKey: KeyboardDeviceKey) {
        mappings.removeValue(forKey: deviceKey)
    }

    func allMappings() -> [KeyboardDeviceKey: String] {
        mappings
    }

    func allKnownDeviceKeys() -> [KeyboardDeviceKey] {
        let keys = Set(mappings.keys).union(perDeviceFallbacks.keys)
        return Array(keys)
    }

    func validateMappings(availableEnabledIds: Set<String>) -> [MappingConflict] {
        mappings.compactMap { deviceKey, mappedId -> MappingConflict? in
            guard !availableEnabledIds.contains(mappedId) else {
                return nil
            }

            return MappingConflict(
                deviceKey: deviceKey,
                mappedSourceId: mappedId,
                reason: .missingOrDisabled
            )
        }
        // Match the real MappingStore's deterministic ordering.
        .sorted { lhs, rhs in
            if lhs.deviceKey.id == rhs.deviceKey.id {
                return lhs.mappedSourceId < rhs.mappedSourceId
            }

            return lhs.deviceKey.id < rhs.deviceKey.id
        }
    }
}

@MainActor
final class ImmediateClock: ClockProviding {
    var now = Date()
    private(set) var sleptDurations: [Duration] = []

    func sleep(for duration: Duration) async throws {
        sleptDurations.append(duration)
        now = now.addingTimeInterval(duration / .seconds(1))
    }

    func advance(by duration: Duration) {
        now = now.addingTimeInterval(duration / .seconds(1))
    }
}

/// Time moves only when the test says so, and a sleeper wakes only once its
/// own duration has passed. `now` can be set separately, like the wall clock.
@MainActor
final class ControlledClock: ClockProviding {
    var now = Date(timeIntervalSince1970: 1_000_000)
    private(set) var requestedDurations: [Duration] = []
    private var elapsed = Duration.zero
    private var sleepers: [(due: Duration, continuation: CheckedContinuation<Void, Never>)] = []

    var pendingSleeperCount: Int {
        sleepers.count
    }

    func sleep(for duration: Duration) async throws {
        requestedDurations.append(duration)
        await withCheckedContinuation { continuation in
            sleepers.append((due: elapsed + duration, continuation: continuation))
        }
    }

    func advance(by duration: Duration) {
        elapsed += duration
        now = now.addingTimeInterval(duration / .seconds(1))
        let due = sleepers.filter { $0.due <= elapsed }
        sleepers.removeAll { $0.due <= elapsed }
        due.forEach { $0.continuation.resume() }
    }
}

/// AppState with every dependency mocked: two layouts, German selected.
/// `launch()` again on the same rig is a relaunch with the same settings.
@MainActor
struct AppStateRig {
    static let us = "com.apple.keylayout.US"
    static let german = "com.apple.keylayout.German"

    let monitor = MockHIDKeyboardMonitor()
    let sources = MockInputSourceService()
    let mappings = MockMappingStore()
    let permission = MockPermissionService(accessType: kIOHIDAccessTypeGranted)
    let settings = AppSettingsStore(defaults: MemoryDefaults())

    init() {
        sources.enabledSources = [
            InputSourceInfo(id: Self.us, name: "U.S.", isSelectable: true),
            InputSourceInfo(id: Self.german, name: "German", isSelectable: true)
        ]
        sources.currentInputSourceIdValue = Self.german
    }

    func launch(clock: ClockProviding? = nil) -> AppState {
        AppState(
            permissionService: permission,
            hidKeyboardMonitor: monitor,
            inputSourceService: sources,
            mappingStore: mappings,
            appSettingsStore: settings,
            clock: clock ?? ImmediateClock(),
            permissionPollInterval: .milliseconds(10)
        )
    }

    static func keyboard(_ name: String = "Magic Keyboard", at locationId: Int?) -> ActiveKeyboardDevice {
        ActiveKeyboardDevice(
            vendorId: 1452,
            productId: 641,
            productName: name,
            transport: "USB",
            locationId: locationId
        )
    }
}
