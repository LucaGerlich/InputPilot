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
    func cooldownPreventsFlipFlopUntilExpired() async {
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
            eventKind: .keyDown(isModifier: false),
            onSwitch: onSwitch
        )
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { decisions.count == 1 }

        controller.evaluateSwitch(
            device: deviceB,
            currentSource: "com.apple.keylayout.US",
            mapping: "com.apple.keylayout.German",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: false),
            onSwitch: onSwitch
        )
        // In cooldown the controller early-returns without scheduling a debounce
        // sleeper, so there is nothing to wait for beyond a scheduler hop.
        await Task.yield()
        clock.advance(by: .milliseconds(400))
        await Task.yield()

        #expect(decisions.count == 1)

        clock.advance(by: .milliseconds(1500))

        controller.evaluateSwitch(
            device: deviceB,
            currentSource: "com.apple.keylayout.US",
            mapping: "com.apple.keylayout.German",
            isAutoSwitchActive: true,
            eventKind: .keyDown(isModifier: false),
            onSwitch: onSwitch
        )
        await waitFor { clock.pendingSleeperCount == 1 }
        clock.advance(by: .milliseconds(400))
        await waitFor { decisions.count == 2 }

        #expect(decisions.count == 2)
        if decisions.count == 2 {
            #expect(decisions[1].0 == deviceB)
        }
    }
}
