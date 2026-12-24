import Foundation
import IOKit.hid
#if DEBUG
import OSLog
#endif

final class HIDKeyboardMonitor: HIDKeyboardMonitoring {
    typealias EventCallback = (ActiveKeyboardDevice, KeyboardEventKind) -> Void

    private var manager: IOHIDManager?
    private var onEvent: EventCallback?
    var onDeviceRemoved: ((ActiveKeyboardDevice) -> Void)?

    private(set) var isRunning = false
    /// Keep running when another app (Karabiner-Elements) holds a keyboard
    /// exclusively. Only safe once Input Monitoring is known to apply to this
    /// process: IOHIDManagerOpen reports the first per-device error of an
    /// unordered set, so right after a fresh grant this error could mask the
    /// permission failure that a relaunch fixes.
    var allowsPartialOpen = false
    /// F1-F12 never produce text, and on Apple keyboards they include the
    /// brightness and volume keys. Ignored, they never reach `onEvent`.
    var ignoresFunctionKeys = false
    private(set) var lastStartError: IOReturn?

#if DEBUG
    private let logger = Logger(subsystem: "com.lucagerlich.InputPilot", category: "HIDKeyboardMonitor")
#endif

    @discardableResult
    func start(onEvent: @escaping EventCallback) -> Bool {
        self.onEvent = onEvent

        guard !isRunning else {
            debugLog("Start requested while already running.")
            return true
        }

        // Without a relaunch macOS keeps refusing, and every refused attempt
        // leaks Mach ports inside IOKit. The caller asks once per second, so
        // the answer stands until `stop()` clears it.
        guard lastStartError != kIOReturnNotPermitted else {
            return false
        }

        // A new manager per attempt: a closed one no longer hears about
        // keyboards being plugged in or removed.
        let manager = makeManager()
        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        let isPartialOpen = openResult == kIOReturnExclusiveAccess && allowsPartialOpen
        guard openResult == kIOReturnSuccess || isPartialOpen else {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            lastStartError = openResult
            debugLog("Failed to start HID monitor. IOReturn=\(openResult)")
            return false
        }

        // Only now, because a manager that is scheduled but never runs leaks.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), Self.runLoopMode)
        self.manager = manager
        lastStartError = isPartialOpen ? openResult : nil
        self.isRunning = true
        debugLog(isPartialOpen ? "HID monitor started without one or more held keyboards." : "HID monitor started.")
        return true
    }

    func stop() {
        lastStartError = nil
        guard let manager else {
            return
        }

        IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), Self.runLoopMode)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))

        self.manager = nil
        self.isRunning = false
        self.onEvent = nil
        self.onDeviceRemoved = nil
        debugLog("HID monitor stopped.")
    }

    /// Common modes, so events still arrive while a menu or a save panel of
    /// this app is open.
    private static let runLoopMode = CFRunLoopMode.commonModes.rawValue

    private func makeManager() -> IOHIDManager {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: Int(kHIDPage_GenericDesktop),
            kIOHIDDeviceUsageKey as String: Int(kHIDUsage_GD_Keyboard)
        ]

        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(
            manager,
            Self.inputValueCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            Self.deviceRemovalCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        return manager
    }

    isolated deinit {
        stop()
    }

    func connectedDevices() -> [ActiveKeyboardDevice] {
        guard let manager, let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        return devices.map(makeActiveDevice(from:))
    }

    private func handleInputValue(_ value: IOHIDValue) {
        guard IOHIDValueGetIntegerValue(value) > 0 else {
            return
        }

        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        guard usagePage == UInt32(kHIDPage_KeyboardOrKeypad) else {
            return
        }
        let usage = IOHIDElementGetUsage(element)
        guard !Self.isIgnored(usage, ignoringFunctionKeys: ignoresFunctionKeys) else {
            return
        }

        let device = IOHIDElementGetDevice(element)
        onEvent?(makeActiveDevice(from: device), .keyDown(isModifier: Self.isModifierUsage(usage)))
    }

    private func handleDeviceRemoval(_ device: IOHIDDevice) {
        onDeviceRemoved?(makeActiveDevice(from: device))
    }

    private func makeActiveDevice(from device: IOHIDDevice) -> ActiveKeyboardDevice {
        let transport = stringProperty(for: device, key: kIOHIDTransportKey)
        let builtIn = boolProperty(for: device, key: kIOHIDBuiltInKey)
            || isLikelyBuiltIn(transport: transport)
        return ActiveKeyboardDevice(
            vendorId: intProperty(for: device, key: kIOHIDVendorIDKey),
            productId: intProperty(for: device, key: kIOHIDProductIDKey),
            productName: stringProperty(for: device, key: kIOHIDProductKey),
            transport: transport,
            locationId: intProperty(for: device, key: kIOHIDLocationIDKey),
            isBuiltIn: builtIn
        )
    }

    private func intProperty(for device: IOHIDDevice, key: String) -> Int? {
        guard let number = IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber else {
            return nil
        }

        return number.intValue
    }

    private func stringProperty(for device: IOHIDDevice, key: String) -> String? {
        IOHIDDeviceGetProperty(device, key as CFString) as? String
    }

    private func boolProperty(for device: IOHIDDevice, key: String) -> Bool {
        guard let number = IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber else {
            return false
        }

        return number.boolValue
    }

    private func isLikelyBuiltIn(transport: String?) -> Bool {
        guard let normalizedTransport = KeyboardFingerprint.normalizedTransport(transport) else {
            return false
        }

        return normalizedTransport.contains("internal")
            || normalizedTransport == "spi"
            || normalizedTransport == "i2c"
            || normalizedTransport == "ps2"
    }

    static func isModifierUsage(_ usage: UInt32) -> Bool {
        let leftControl = UInt32(kHIDUsage_KeyboardLeftControl)
        let rightGUI = UInt32(kHIDUsage_KeyboardRightGUI)
        // 0x3F on this page is F6, not Fn: Fn/Globe arrives on Apple's vendor
        // page and is already filtered out before this is called.
        return (leftControl...rightGUI).contains(usage)
    }

    static func isIgnored(_ usage: UInt32, ignoringFunctionKeys: Bool) -> Bool {
        ignoringFunctionKeys
            && (UInt32(kHIDUsage_KeyboardF1)...UInt32(kHIDUsage_KeyboardF12)).contains(usage)
    }

    private static let inputValueCallback: IOHIDValueCallback = { context, _, _, value in
        guard let context else {
            return
        }

        let monitor = Unmanaged<HIDKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handleInputValue(value)
    }

    private static let deviceRemovalCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else {
            return
        }

        let monitor = Unmanaged<HIDKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
        monitor.handleDeviceRemoval(device)
    }

    private func debugLog(_ message: String) {
#if DEBUG
        logger.debug("\(message, privacy: .public)")
#endif
    }

    var lastStartErrorMessage: String? {
        guard let lastStartError else {
            return nil
        }

        switch lastStartError {
        case kIOReturnNotPermitted:
            return "macOS applies Input Monitoring only to a fresh start. Relaunch InputPilot."
        case kIOReturnNotPrivileged:
            return "HID monitor start blocked: process is not privileged (kIOReturnNotPrivileged)."
        case kIOReturnNoDevice:
            return "No matching keyboard HID device available."
        case kIOReturnExclusiveAccess:
            // Known only from the start: macOS does not report a keyboard that
            // is taken or released while the monitor runs.
            return "When InputPilot started, another app, such as Karabiner-Elements, had exclusive access to a keyboard, so InputPilot cannot tell when you type on it. In Karabiner-Elements → Devices, turn off \u{201C}Modify events\u{201D} for each keyboard InputPilot should tell apart, then relaunch InputPilot."
        default:
            return "HID monitor start failed with IOReturn \(lastStartError)."
        }
    }
}
