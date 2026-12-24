import Foundation
import IOKit.hid
import Testing
@testable import InputPilot

/// What happens when the input source changes outside InputPilot - ⌃Space,
/// the menu bar, Undo, an input method switching modes.
@MainActor
struct AppStateManualChangeTests {
    private let us = "com.apple.keylayout.US"
    private let german = "com.apple.keylayout.German"
    private let french = "com.apple.keylayout.French"

    private let macBook = ActiveKeyboardDevice(
        vendorId: 1452,
        productId: 832,
        productName: "Apple Keyboard",
        transport: "USB",
        locationId: 100
    )
    private let keychron = ActiveKeyboardDevice(
        vendorId: 13364,
        productId: 630,
        productName: "Keychron K2",
        transport: "Bluetooth",
        locationId: 200
    )

    @Test
    func defaultPolicyKeepsAManualChangeUntilTheKeyboardChanges() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)
        #expect(harness.appState.manualChangePolicy == .keepUntilKeyboardChange)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        // The user picks French on the same keyboard, e.g. with ⌃Space.
        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }
        #expect(harness.sources.selectCalls == [us])

        // Typing on the other keyboard ends the hold, and so does coming back.
        harness.monitor.emit(keychron)
        await waitFor { harness.sources.selectCalls.count == 2 }
        clock.advance(by: .seconds(2))
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls.count == 3 }

        #expect(harness.sources.selectCalls == [us, german, us])
        #expect(harness.appState.manualHoldDescription == nil)
    }

    @Test
    func keepUntilSwitchBackHoldsAcrossKeyboardsUntilTheMappedSourceReturns() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock, policy: .keepUntilSwitchBack)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }

        // Another keyboard does not end this hold.
        harness.monitor.emit(keychron)
        await waitFor { harness.appState.activeKeyboardDevice == keychron }
        await settle()
        #expect(harness.sources.selectCalls == [us])

        // Switching to that keyboard's own layout by hand re-arms switching.
        harness.sources.currentInputSourceIdValue = german
        harness.monitor.emit(keychron)
        await settle()
        #expect(harness.appState.manualHoldDescription == nil)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls.count == 2 }
        #expect(harness.sources.selectCalls == [us, us])
    }

    @Test
    func keepUntilSwitchBackSurvivesTheOtherKeyboardWithOnlyTwoLayouts() async throws {
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: MemoryDefaults(), clock: clock, policy: .keepUntilSwitchBack)
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        // The layout picked by hand on the MacBook is the Keychron's own.
        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = german
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }

        harness.monitor.emit(keychron)
        await waitFor { harness.appState.activeKeyboardDevice == keychron }
        harness.monitor.emit(macBook)
        await settle()
        #expect(harness.sources.selectCalls == [us])
        #expect(harness.appState.manualHoldDescription != nil)

        // Switching back by hand ends the hold.
        harness.sources.currentInputSourceIdValue = us
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription == nil }
    }

    /// The same, without another key press on the keyboard the change was made
    /// on: picked with the mouse, or undone from the menu.
    @Test(arguments: [true, false])
    func keepUntilSwitchBackSurvivesGoingStraightToTheOtherKeyboard(usingUndo: Bool) async throws {
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: MemoryDefaults(), clock: clock, policy: .keepUntilSwitchBack)
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        if usingUndo {
            harness.appState.undoLastSwitch()
        } else {
            harness.sources.currentInputSourceIdValue = german
            harness.appState.refreshInputSourcesNow()
        }
        let callsAfterChange = harness.sources.selectCalls

        harness.monitor.emit(keychron)
        await waitFor { harness.appState.activeKeyboardDevice == keychron }
        harness.monitor.emit(macBook)
        await settle()

        #expect(harness.sources.selectCalls == callsAfterChange)
        #expect(harness.appState.manualHoldDescription != nil)
    }

    @Test
    func ordinarySwitchingNeverStartsAHold() async throws {
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: MemoryDefaults(), clock: clock, policy: .keepUntilSwitchBack)

        for (keyboard, count) in [(macBook, 1), (keychron, 2), (macBook, 3), (keychron, 4)] {
            clock.advance(by: .seconds(2))
            harness.monitor.emit(keyboard)
            await waitFor { harness.sources.selectCalls.count == count }
            harness.appState.refreshInputSourcesNow()
        }

        #expect(harness.sources.selectCalls == [us, german, us, german])
        #expect(harness.appState.manualHoldDescription == nil)
    }

    @Test
    func goingBackToTheFirstKeyboardDropsAWaitingSwitch() async throws {
        let clock = ControlledClock()
        let harness = makeHarness(defaults: MemoryDefaults(), clock: clock)
        harness.monitor.emit(macBook)
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { harness.sources.selectCalls == [us] }

        harness.monitor.emit(keychron)
        await waitFor { clock.pendingSleeperCount == 1 }
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.activeKeyboardDevice == macBook }
        clock.advance(by: .seconds(2))
        await settle()

        #expect(harness.sources.selectCalls == [us])
    }

    @Test
    func thePolicyIsQuotedAsSettingsShowsIt() {
        let harness = makeHarness(defaults: MemoryDefaults(), clock: ImmediateClock(), policy: .keepUntilSwitchBack)

        #expect(harness.appState.lastAutoSwitchAction.contains(ManualChangePolicy.keepUntilSwitchBack.title))
    }

    @Test
    func revertPolicySwitchesBackOnTheNextKeyPress() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock, policy: .revertOnNextKeyPress)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls.count == 2 }

        #expect(harness.sources.selectCalls == [us, us])
        #expect(harness.appState.manualHoldDescription == nil)
    }

    @Test
    func turnOffPolicyDisablesAutoSwitchAndSaysWhy() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock, policy: .turnOffAutoSwitch)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { !harness.appState.autoSwitchEnabled }

        #expect(harness.sources.selectCalls == [us])
        #expect(harness.appState.autoSwitchOffReason != nil)

        harness.appState.setAutoSwitchEnabled(true)
        #expect(harness.appState.autoSwitchOffReason == nil)
    }

    @Test
    func undoSticksUnderTheDefaultPolicy() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        harness.appState.undoLastSwitch()
        #expect(harness.sources.selectCalls == [us, german])

        clock.advance(by: .seconds(2))
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }
        #expect(harness.sources.selectCalls == [us, german])
    }

    @Test
    func changingAMappingEndsTheHoldAndAppliesAtOnce() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }

        harness.appState.setMapping(for: KeyboardDeviceKey(device: macBook), inputSourceId: us)
        await waitFor { harness.sources.selectCalls.count == 2 }

        #expect(harness.sources.selectCalls == [us, us])
        #expect(harness.appState.manualHoldDescription == nil)
    }

    @Test
    func changingThePolicyDoesNotSwitchByItself() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }
        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }

        // Touching the picker must not undo the layout the user chose.
        harness.appState.setManualChangePolicy(.keepUntilSwitchBack)
        await settle()
        #expect(harness.sources.selectCalls == [us])

        // The new policy applies from the next key press on.
        harness.appState.setManualChangePolicy(.revertOnNextKeyPress)
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls.count == 2 }
        #expect(harness.sources.selectCalls == [us, us])
    }

    @Test
    func aLoneModifierOnTheOtherKeyboardDoesNotEndTheHold() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }
        clock.advance(by: .seconds(2))
        harness.sources.currentInputSourceIdValue = french
        harness.monitor.emit(macBook)
        await waitFor { harness.appState.manualHoldDescription != nil }

        // Reaching for ⌘ on the other keyboard is not typing on it.
        harness.monitor.emit(keychron, kind: .keyDown(isModifier: true))
        await waitFor { harness.appState.activeKeyboardDevice == keychron }
        harness.monitor.emit(macBook)
        await settle()

        #expect(harness.sources.selectCalls == [us])
        #expect(harness.appState.manualHoldDescription != nil)
    }

    @Test
    func policyPersistsAcrossLaunches() throws {
        let defaults = MemoryDefaults()

        makeHarness(defaults: defaults, clock: ImmediateClock())
            .appState.setManualChangePolicy(.revertOnNextKeyPress)
        let relaunched = makeHarness(defaults: defaults, clock: ImmediateClock())

        #expect(relaunched.appState.manualChangePolicy == .revertOnNextKeyPress)
    }

    @Test
    func manualChangeInsideTheDebounceWindowAfterSwitchingKeyboardsIsKept() async throws {
        let defaults = MemoryDefaults()
        let clock = ControlledClock()
        let harness = makeHarness(defaults: defaults, clock: clock)
        harness.sources.currentInputSourceIdValue = us

        harness.monitor.emit(keychron)
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { harness.sources.selectCalls == [german] }

        // Move to the MacBook; its switch to U.S. is now waiting out the debounce...
        clock.advance(by: .seconds(2))
        harness.monitor.emit(macBook)
        await waitFor { clock.pendingSleeperCount == 1 }

        // ...and the user presses ⌃Space for French before it fires.
        harness.sources.currentInputSourceIdValue = french
        clock.advance(by: .milliseconds(400))
        await waitFor { harness.appState.manualHoldDescription != nil }

        #expect(harness.sources.selectCalls == [german])
    }

    @Test
    func aSwitchThatDoesNotTakeIsRetriedRatherThanTreatedAsManual() async throws {
        let defaults = MemoryDefaults()
        let clock = ImmediateClock()
        let harness = makeHarness(defaults: defaults, clock: clock)
        harness.sources.selectTakesEffect = false

        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls == [us] }

        clock.advance(by: .seconds(2))
        harness.monitor.emit(macBook)
        await waitFor { harness.sources.selectCalls.count == 2 }

        #expect(harness.sources.selectCalls == [us, us])
        #expect(harness.appState.manualHoldDescription == nil)
    }

    // MARK: - Helpers

    private struct Harness {
        let appState: AppState
        let monitor: MockHIDKeyboardMonitor
        let sources: MockInputSourceService
    }

    private func makeHarness(
        defaults: UserDefaults,
        clock: ClockProviding,
        policy: ManualChangePolicy? = nil
    ) -> Harness {
        let monitor = MockHIDKeyboardMonitor()
        let sources = MockInputSourceService()
        sources.enabledSources = [
            InputSourceInfo(id: us, name: "U.S.", isSelectable: true),
            InputSourceInfo(id: german, name: "German", isSelectable: true),
            InputSourceInfo(id: french, name: "French", isSelectable: true)
        ]
        sources.currentInputSourceIdValue = german

        let mappingStore = MockMappingStore()
        mappingStore.setMapping(deviceKey: KeyboardDeviceKey(device: macBook), inputSourceId: us)
        mappingStore.setMapping(deviceKey: KeyboardDeviceKey(device: keychron), inputSourceId: german)

        let appState = AppState(
            permissionService: MockPermissionService(accessType: kIOHIDAccessTypeGranted),
            hidKeyboardMonitor: monitor,
            inputSourceService: sources,
            mappingStore: mappingStore,
            appSettingsStore: AppSettingsStore(defaults: defaults),
            clock: clock
        )
        if let policy {
            appState.setManualChangePolicy(policy)
        }

        return Harness(appState: appState, monitor: monitor, sources: sources)
    }
}
