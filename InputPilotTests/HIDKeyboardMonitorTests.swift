import IOKit.hid
import Testing
@testable import InputPilot

@MainActor
struct HIDKeyboardMonitorTests {
    @Test(arguments: Array(UInt32(kHIDUsage_KeyboardLeftControl)...UInt32(kHIDUsage_KeyboardRightGUI)))
    func modifierUsagesAreModifiers(usage: UInt32) {
        #expect(HIDKeyboardMonitor.isModifierUsage(usage))
    }

    // 0x3F is F6 on the keyboard usage page. Fn/Globe never arrives on that
    // page (it uses Apple's vendor page), so it needs no entry here.
    @Test(arguments: [
        UInt32(kHIDUsage_KeyboardF6),
        UInt32(kHIDUsage_KeyboardA),
        UInt32(kHIDUsage_KeyboardTab)
    ])
    func regularKeysAreNotModifiers(usage: UInt32) {
        #expect(!HIDKeyboardMonitor.isModifierUsage(usage))
    }

    // Apple keyboards report brightness and volume as F1-F12 at this level.
    @Test(arguments: UInt32(kHIDUsage_KeyboardF1)...UInt32(kHIDUsage_KeyboardF12))
    func functionKeysAreIgnoredOnlyWhenAskedTo(usage: UInt32) {
        #expect(HIDKeyboardMonitor.isIgnored(usage, ignoringFunctionKeys: true))
        #expect(!HIDKeyboardMonitor.isIgnored(usage, ignoringFunctionKeys: false))
    }

    @Test(arguments: [
        UInt32(kHIDUsage_KeyboardF1) - 1,
        UInt32(kHIDUsage_KeyboardF12) + 1,
        UInt32(kHIDUsage_KeyboardA),
        UInt32(kHIDUsage_KeyboardLeftShift)
    ])
    func otherKeysAreNeverIgnored(usage: UInt32) {
        #expect(!HIDKeyboardMonitor.isIgnored(usage, ignoringFunctionKeys: true))
    }
}
