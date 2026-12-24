import Foundation
import Testing
@testable import InputPilot

@MainActor
struct SwitchControllerTests {
    @Test
    func multipleRapidDeviceEventsTriggerSingleSwitch() async {
        let clock = ControlledClock()
        let controller = SwitchController(clock: clock, debounceMilliseconds: 400, cooldownMilliseconds: 1500)

        let deviceA = KeyboardDeviceKey(vendorId: 1, productId: 1, transport: "USB", locationId: 10)
        let deviceB = KeyboardDeviceKey(vendorId: 2, productId: 2, transport: "USB", locationId: 20)

        var decisions: [(KeyboardDeviceKey, String, KeyboardEventKind)] = []
        let onSwitch: SwitchController.SwitchDecisionHandler = { device, targetInputSourceId, trigger in
            decisions.append((device, targetInputSourceId, trigger))
            return true
        }

        controller.evaluateSwitch(
            device: deviceA,
            currentSource: "com.apple.keylayout.German",
            mapping: "com.apple.keylayout.US",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: true),
            onSwitch: onSwitch
        )
        controller.evaluateSwitch(
            device: deviceB,
            currentSource: "com.apple.keylayout.German",
            mapping: "com.apple.keylayout.French",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: false),
            onSwitch: onSwitch
        )
        controller.evaluateSwitch(
            device: deviceA,
            currentSource: "com.apple.keylayout.German",
            mapping: "com.apple.keylayout.US",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: false),
            onSwitch: onSwitch
        )

        #expect(decisions.isEmpty)

        // Each keyboard change restarts the debounce; the two cancelled ones
        // still hold a sleeper on this clock.
        await waitFor { clock.pendingSleeperCount == 3 }
        clock.advance(by: .milliseconds(400))
        await waitFor { decisions.count == 1 }

        #expect(decisions.count == 1)
        if decisions.count == 1 {
            #expect(decisions[0].0 == deviceA)
            #expect(decisions[0].1 == "com.apple.keylayout.US")
        }
    }

    @Test
    func aSwitchInsideTheCooldownWaitsForItsEnd() async {
        let clock = ControlledClock()
        let controller = SwitchController(clock: clock)
        var switches: [KeyboardDeviceKey] = []

        press(deviceA, on: controller) { switches.append($0) }
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { switches == [deviceA] }

        // One key on the other keyboard, 500 ms into the 1.5 s cooldown.
        clock.advance(by: .milliseconds(500))
        press(deviceB, on: controller) { switches.append($0) }
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(999))
        await settle()
        #expect(switches == [deviceA])

        clock.advance(by: .milliseconds(1))
        await waitFor { switches == [deviceA, deviceB] }
        #expect(clock.requestedDurations == [.milliseconds(400), .milliseconds(1000)])
    }

    @Test
    func settingTheClockBackDelaysASwitchByOneCooldownAtMost() async {
        let clock = ControlledClock()
        let controller = SwitchController(clock: clock)
        var switches: [KeyboardDeviceKey] = []

        press(deviceA, on: controller) { switches.append($0) }
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { switches == [deviceA] }

        clock.advance(by: .seconds(60))
        clock.now -= 3600
        press(deviceB, on: controller) { switches.append($0) }
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(1500))
        await waitFor { switches == [deviceA, deviceB] }
    }

    private let deviceA = KeyboardDeviceKey(vendorId: 1, productId: 1, transport: "USB", locationId: 10)
    private let deviceB = KeyboardDeviceKey(vendorId: 2, productId: 2, transport: "USB", locationId: 20)

    private func press(
        _ device: KeyboardDeviceKey,
        on controller: SwitchController,
        onSwitch: @escaping (KeyboardDeviceKey) -> Void
    ) {
        controller.evaluateSwitch(
            device: device,
            currentSource: "com.apple.keylayout.French",
            mapping: "com.apple.keylayout.US",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: false)
        ) { device, _, _ in
            onSwitch(device)
            return true
        }
    }
}
