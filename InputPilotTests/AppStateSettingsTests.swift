import Foundation
import Testing
@testable import InputPilot

/// Settings, fallbacks, pause and the list of known keyboards.
struct AppStateSettingsTests {
    private let rig = AppStateRig()
    private let keyboard = AppStateRig.keyboard(at: 100)

    @Test
    func globalFallbackAppliesToAnUnmappedKeyboard() async {
        let appState = rig.launch()
        appState.setGlobalFallbackInputSourceId(AppStateRig.us)

        rig.monitor.emit(keyboard)
        await waitFor { !rig.sources.selectCalls.isEmpty }

        #expect(rig.sources.selectCalls == [AppStateRig.us])
    }

    @Test
    func settingsSurviveARelaunch() {
        let appState = rig.launch()
        appState.setGlobalFallbackInputSourceId(AppStateRig.us)
        appState.pause(minutes: 15)
        appState.setSwitchOnModifierOnlyKeys(true)
        appState.setAutoSwitchEnabled(false)

        let relaunched = rig.launch()

        #expect(relaunched.globalFallbackInputSourceId == AppStateRig.us)
        #expect(relaunched.isAutoSwitchPaused)
        #expect(relaunched.switchOnModifierOnlyKeys)
        #expect(!relaunched.autoSwitchEnabled)
    }

    @Test
    func functionKeysAreIgnoredByDefaultAndTheChoiceSurvivesARelaunch() {
        let appState = rig.launch()
        #expect(appState.ignoreFunctionKeys)
        #expect(rig.monitor.ignoresFunctionKeys)

        appState.setIgnoreFunctionKeys(false)
        #expect(!rig.monitor.ignoresFunctionKeys)

        rig.monitor.ignoresFunctionKeys = true
        #expect(!rig.launch().ignoreFunctionKeys)
        #expect(!rig.monitor.ignoresFunctionKeys)
    }

    @Test
    func aPauseEndsByItself() async {
        let clock = ImmediateClock()
        let appState = rig.launch(clock: clock)

        appState.pause(minutes: 15)
        clock.advance(by: .seconds(14 * 60))
        await settle()
        #expect(appState.isAutoSwitchPaused)

        clock.advance(by: .seconds(2 * 60))
        await waitFor { appState.pauseUntil == nil }
        #expect(appState.isAutoSwitchActive)
    }

    @Test
    func forgettingAKeyboardRemovesItsMappingFallbackAndRow() {
        let appState = rig.launch()
        let key = KeyboardDeviceKey(device: keyboard)
        appState.setMapping(for: key, inputSourceId: AppStateRig.us)
        appState.setPerDeviceFallback(for: key, inputSourceId: AppStateRig.german)
        #expect(rig.mappings.perDeviceFallbacks[key] == AppStateRig.german)
        #expect(appState.knownDeviceKeys == [key])

        appState.forgetDevice(key)

        #expect(rig.mappings.allKnownDeviceKeys().isEmpty)
        #expect(appState.knownDeviceKeys.isEmpty)
    }

    @Test
    func unpluggingAnotherKeyboardKeepsTheActiveOne() async {
        let appState = rig.launch()
        rig.monitor.emit(keyboard)
        await waitFor { appState.activeKeyboardDevice == keyboard }

        rig.monitor.emitRemoval(AppStateRig.keyboard("Other", at: 200))
        await settle()

        #expect(appState.activeKeyboardDevice == keyboard)
    }

    @Test
    func forgettingTheKeyboardInUseClearsItFromTheMenu() async {
        let appState = rig.launch()
        rig.monitor.emit(keyboard)
        await waitFor { appState.canUseCurrentSourceForActiveDevice }

        appState.forgetDevice(KeyboardDeviceKey(device: keyboard))

        #expect(appState.activeKeyboardTitle == nil)
        #expect(!appState.canUseCurrentSourceForActiveDevice)
    }

    @Test
    func anEndedPauseDoesNotClaimSwitchingIsOnWhileItIsOff() async {
        let clock = ImmediateClock()
        let appState = rig.launch(clock: clock)
        appState.pause(minutes: 15)
        appState.setAutoSwitchEnabled(false)

        clock.advance(by: .seconds(16 * 60))
        await waitFor { appState.pauseUntil == nil }
        #expect(appState.lastAutoSwitchAction == "Pause ended.")
    }

    @Test
    func settingTheGlobalFallbackClearsAnEarlierError() {
        let appState = rig.launch()
        rig.sources.currentInputSourceIdValue = "com.apple.keylayout.Removed"
        appState.refreshInputSourcesNow()
        appState.useCurrentInputSourceAsGlobalFallback()
        #expect(appState.lastAutoSwitchError != nil)

        appState.setGlobalFallbackInputSourceId(AppStateRig.us)

        #expect(appState.lastAutoSwitchError == nil)
    }

    @Test
    func aFailedLogExportIsLoggedButIsNotASwitchingError() {
        let appState = rig.launch()

        appState.exportDebugLog(to: URL(fileURLWithPath: "/nonexistent/log.txt"))

        #expect(appState.debugLogEntries.last?.level == .error)
        #expect(appState.lastAutoSwitchError == nil)
    }
}
