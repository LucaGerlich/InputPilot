import Testing
@testable import InputPilot

/// A switch that has to wait for the cooldown can wait up to 1.5 seconds, and
/// a lot can happen in that time.
struct AppStateWaitingSwitchTests {
    private let us = AppStateRig.us
    private let german = AppStateRig.german
    private let french = "com.apple.keylayout.French"
    private let first = AppStateRig.keyboard("First", at: 1)
    private let second = AppStateRig.keyboard("Second", at: 2)
    private let clock = ControlledClock()
    private let rig = AppStateRig()

    @Test
    func aLoneModifierDoesNotTriggerASwitchLeftOverFromEarlier() async {
        let appState = await switchedToFirstThenTouchedSecond()

        // Back on the first keyboard: nothing should be waiting any more.
        clock.advance(by: .milliseconds(1300))
        rig.monitor.emit(first)
        await waitFor { appState.activeKeyboardDevice == first }
        rig.monitor.emit(second, kind: .keyDown(isModifier: true))
        await waitFor { appState.activeKeyboardDevice == second }
        clock.advance(by: .milliseconds(100))
        await settle()

        #expect(rig.sources.selectCalls == [us])
    }

    @Test
    func aSwitchLeftOverFromEarlierDoesNotSkipTheDebounce() async {
        let appState = await switchedToFirstThenTouchedSecond()

        clock.advance(by: .milliseconds(1300))
        rig.monitor.emit(first)
        await waitFor { appState.activeKeyboardDevice == first }
        clock.advance(by: .milliseconds(90))
        rig.monitor.emit(second)
        await waitFor { appState.activeKeyboardDevice == second }
        clock.advance(by: .milliseconds(10))
        await settle()

        #expect(rig.sources.selectCalls == [us])
    }

    @Test
    func aNewMappingWhileWaitingIsTheOneApplied() async {
        let appState = await switchedToFirstThenTouchedSecond()

        appState.setMapping(for: KeyboardDeviceKey(device: second), inputSourceId: french)
        clock.advance(by: .milliseconds(1399))
        await settle()
        #expect(rig.sources.selectCalls == [us])

        clock.advance(by: .milliseconds(1))
        await waitFor { rig.sources.selectCalls == [us, french] }
    }

    @Test
    func aManualChangeWhileWaitingIsKept() async {
        let appState = await switchedToFirstThenTouchedSecond()

        clock.advance(by: .milliseconds(1000))
        rig.sources.currentInputSourceIdValue = french
        rig.monitor.emit(second)
        clock.advance(by: .milliseconds(400))
        await waitFor { appState.manualHoldDescription != nil }

        #expect(rig.sources.selectCalls == [us])
    }

    /// 100 ms into the cooldown, one key on the second keyboard queues a switch.
    private func switchedToFirstThenTouchedSecond() async -> AppState {
        rig.sources.enabledSources.append(InputSourceInfo(id: french, name: "French", isSelectable: true))
        rig.mappings.setMapping(deviceKey: KeyboardDeviceKey(device: first), inputSourceId: us)
        rig.mappings.setMapping(deviceKey: KeyboardDeviceKey(device: second), inputSourceId: german)
        let appState = rig.launch(clock: clock)
        rig.monitor.emit(first)
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { rig.sources.selectCalls == [us] }

        clock.advance(by: .milliseconds(100))
        rig.monitor.emit(second)
        await waitFor { clock.pendingSleeperCount == 1 }
        return appState
    }
}
