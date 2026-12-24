import Foundation
import Testing
@testable import InputPilot

/// Two keyboards of the same model differ only in where they are plugged in.
struct AppStateSameModelTests {
    private let us = AppStateRig.us
    private let german = AppStateRig.german
    private let first = AppStateRig.keyboard(at: 100)
    private let second = AppStateRig.keyboard(at: 200)
    private let moved = AppStateRig.keyboard(at: 300)
    private let rig = AppStateRig()

    private var firstKey: KeyboardDeviceKey { KeyboardDeviceKey(device: first) }
    private var secondKey: KeyboardDeviceKey { KeyboardDeviceKey(device: second) }

    @Test
    func aKeyboardMovedToAnotherPortStillSwitches() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: us)
        rig.mappings.setMapping(deviceKey: secondKey, inputSourceId: german)
        rig.sources.currentInputSourceIdValue = us
        rig.monitor.connected = [first, moved]
        let appState = rig.launch()

        rig.monitor.emit(moved)
        await waitFor { rig.sources.selectCalls == [german] }

        #expect(appState.activeKeyboardTargetName == "German")
    }

    @Test
    func remappingAMovedKeyboardAppliesAtOnce() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: german)
        rig.mappings.setMapping(deviceKey: secondKey, inputSourceId: german)
        rig.monitor.connected = [first, moved]
        let appState = rig.launch()
        rig.monitor.emit(moved)
        await waitFor { appState.activeDeviceKey == secondKey }

        appState.setMapping(for: secondKey, inputSourceId: us)
        await waitFor { rig.sources.selectCalls == [us] }
    }

    @Test
    func aSecondKeyboardGetsItsOwnRowEvenIfTheFirstWasMoved() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: us)
        rig.monitor.connected = [moved, second]
        let clock = ImmediateClock()
        let appState = rig.launch(clock: clock)

        rig.monitor.emit(moved)
        await waitFor { rig.sources.selectCalls == [us] }
        rig.monitor.emit(second)
        await waitFor { appState.knownDeviceKeys.count == 2 }

        appState.setMapping(for: secondKey, inputSourceId: german)
        await waitFor { rig.sources.selectCalls == [us, german] }
        rig.monitor.emit(moved)
        await waitFor { rig.sources.selectCalls == [us, german, us] }
        #expect(appState.knownDeviceKeys.count == 2)
    }

    @Test
    func aKeyboardBackAtItsOldPortDoesNotLendItsRowToTheOther() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: us)
        rig.monitor.connected = [moved]
        let appState = rig.launch()
        rig.monitor.emit(moved)
        await waitFor { appState.activeDeviceKey == firstKey }

        // Back at its old port, but the other keyboard is typed on first.
        rig.monitor.connected = [first, second]
        rig.monitor.emit(second)
        await waitFor { appState.activeDeviceKey == secondKey }
    }

    @Test
    func aKeyboardInAPortTheOtherOneLeftKeepsItsOwnRow() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: us)
        rig.mappings.setMapping(deviceKey: secondKey, inputSourceId: german)
        rig.monitor.connected = [moved, second]
        let appState = rig.launch()
        rig.monitor.emit(moved)
        await waitFor { appState.activeDeviceKey == firstKey }

        // The first keyboard goes back home, the second takes its place.
        rig.monitor.emitRemoval(moved)
        await waitFor { appState.activeKeyboardDevice == nil }
        rig.monitor.connected = [first, moved]
        rig.monitor.emit(moved)
        await waitFor { appState.activeKeyboardDevice == moved }

        #expect(appState.activeDeviceKey == secondKey)
    }

    @Test
    func aKeyboardUsesItsOwnFallbackNotTheOthersMapping() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: german)
        rig.mappings.setMapping(deviceKey: secondKey, inputSourceId: "com.apple.keylayout.Removed")
        rig.mappings.setPerDeviceFallback(deviceKey: secondKey, inputSourceId: us)
        rig.monitor.connected = [first, second]
        let appState = rig.launch()

        rig.monitor.emit(second)
        await waitFor { rig.sources.selectCalls == [us] }
        #expect(appState.activeKeyboardTargetName == "U.S.")
    }

    @Test
    func anUnmappedKeyboardDoesNotBorrowTheOthersMapping() async {
        rig.mappings.setMapping(deviceKey: firstKey, inputSourceId: us)
        rig.monitor.connected = [first, second]
        let appState = rig.launch()

        rig.monitor.emit(second)
        await waitFor { appState.activeDeviceKey == secondKey }
        await settle()

        #expect(rig.sources.selectCalls.isEmpty)
        #expect(appState.activeKeyboardTargetName == nil)
    }

    @Test
    func identicalKeyboardsKeepTheirOrderInSettings() {
        let store = MappingStore(defaults: MemoryDefaults())
        for location in 1...6 {
            store.setMapping(
                deviceKey: KeyboardDeviceKey(device: AppStateRig.keyboard(at: location * 100)),
                inputSourceId: us
            )
        }

        let appState = AppState(
            permissionService: rig.permission,
            hidKeyboardMonitor: rig.monitor,
            inputSourceService: rig.sources,
            mappingStore: store,
            appSettingsStore: rig.settings,
            clock: ImmediateClock()
        )

        #expect(appState.knownDeviceKeys.map(\.locationId) == [100, 200, 300, 400, 500, 600])
    }
}
