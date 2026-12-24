import Foundation
import Combine
import AppKit
import Carbon.HIToolbox
import IOKit.hid
#if DEBUG
import OSLog
#endif

@MainActor
final class AppState: ObservableObject {
    private static let autoSwitchEnabledDefaultsKey = "autoSwitchEnabled"
    private static let switchOnModifierOnlyKeysDefaultsKey = "switchOnModifierOnlyKeys"
    private static let ignoreFunctionKeysDefaultsKey = "ignoreFunctionKeys"
    private static let pauseUntilDefaultsKey = "autoSwitchPauseUntil"
    private static let globalFallbackInputSourceIdDefaultsKey = "globalFallbackInputSourceId"
    private static let manualChangePolicyDefaultsKey = "manualChangePolicy"
    private static let onboardingCompletedDefaultsKey = "onboardingCompleted"
    private static let inputSourcePollIntervalSeconds: TimeInterval = 6

    @Published private(set) var status = InputStatusSnapshot.placeholder
    @Published private(set) var activeKeyboardDevice: ActiveKeyboardDevice?
    @Published private(set) var currentInputSourceId: String?
    @Published private(set) var currentInputSourceName: String?
    @Published private(set) var enabledInputSources: [InputSourceInfo] = []
    @Published private(set) var knownDeviceKeys: [KeyboardDeviceKey] = []
    @Published private(set) var mappingConflicts: [MappingConflict] = []
    @Published private(set) var conflictFixTargetDeviceKey: KeyboardDeviceKey?
    @Published private(set) var globalFallbackInputSourceId: String?
    @Published private(set) var autoSwitchEnabled: Bool
    @Published private(set) var switchOnModifierOnlyKeys: Bool
    @Published private(set) var ignoreFunctionKeys: Bool
    @Published private(set) var pauseUntil: Date?
    @Published private(set) var manualChangePolicy: ManualChangePolicy
    /// Set while a manual input-source change is being respected, for the menu.
    @Published private(set) var manualHoldDescription: String?
    /// Why automatic switching is off, when InputPilot turned it off itself.
    @Published private(set) var autoSwitchOffReason: String?
    @Published private(set) var hasCompletedOnboarding: Bool
    @Published private(set) var lastAction: SwitchAction?
    @Published private(set) var debugLogEntries: [LogEntry] = []
    @Published private(set) var lastAutoSwitchAction = "No auto-switch action yet."
    @Published private(set) var lastAutoSwitchError: String?

    private let permissionService: PermissionServicing
    private let hidKeyboardMonitor: HIDKeyboardMonitoring
    private let inputSourceService: InputSourceServicing
    private let mappingStore: MappingStoring
    private let appSettingsStore: AppSettingsStore
    private let clock: ClockProviding
    private let debugLogService = DebugLogService()
    private let switchController: SwitchController

    private(set) var detectedDevicesByKey: [KeyboardDeviceKey: ActiveKeyboardDevice] = [:]
    private var permissionRefreshTask: Task<Void, Never>?
    private var inputSourceChangeObserver: (any NSObjectProtocol)?
    private let permissionPollInterval: Duration
    private var lastMonitorStartFailure: String?
    private var lastInputSourceRefreshAt = Date.distantPast
    /// The source InputPilot itself last applied. A different current source
    /// means someone else chose it. Nil: nothing to compare against, so the
    /// next switch goes ahead.
    private var lastAppliedSourceId: String?
    /// The source kept under `.keepUntilSwitchBack`, while it is kept.
    private var heldSourceId: String?
    private(set) var activeDeviceKey: KeyboardDeviceKey?
    private var lastSwitchingDeviceKey: KeyboardDeviceKey?

#if DEBUG
    private let logger = Logger(subsystem: "com.lucagerlich.InputPilot", category: "AppState")
#endif

    init(
        permissionService: PermissionServicing,
        hidKeyboardMonitor: HIDKeyboardMonitoring,
        inputSourceService: InputSourceServicing,
        mappingStore: MappingStoring,
        appSettingsStore: AppSettingsStore,
        clock: ClockProviding,
        permissionPollInterval: Duration = .seconds(1)
    ) {
        self.permissionPollInterval = permissionPollInterval
        self.permissionService = permissionService
        self.hidKeyboardMonitor = hidKeyboardMonitor
        self.inputSourceService = inputSourceService
        self.mappingStore = mappingStore
        self.appSettingsStore = appSettingsStore
        self.clock = clock
        self.switchController = SwitchController(clock: clock)
        self.autoSwitchEnabled = appSettingsStore.bool(
            forKey: Self.autoSwitchEnabledDefaultsKey,
            default: true
        )
        self.switchOnModifierOnlyKeys = appSettingsStore.bool(
            forKey: Self.switchOnModifierOnlyKeysDefaultsKey,
            default: false
        )
        self.ignoreFunctionKeys = appSettingsStore.bool(
            forKey: Self.ignoreFunctionKeysDefaultsKey,
            default: true
        )
        self.pauseUntil = appSettingsStore.date(forKey: Self.pauseUntilDefaultsKey)
        self.manualChangePolicy = appSettingsStore.string(forKey: Self.manualChangePolicyDefaultsKey)
            .flatMap(ManualChangePolicy.init(rawValue:)) ?? .default
        self.hasCompletedOnboarding = appSettingsStore.bool(forKey: Self.onboardingCompletedDefaultsKey)
        self.globalFallbackInputSourceId = InputSourceInfo.normalizedId(
            appSettingsStore.string(forKey: Self.globalFallbackInputSourceIdDefaultsKey)
        )

        // Decided once per process: a grant made while running only applies
        // after a relaunch, so only a launch-time grant makes a partial open safe.
        hidKeyboardMonitor.allowsPartialOpen = permissionService.isGranted
        hidKeyboardMonitor.ignoresFunctionKeys = ignoreFunctionKeys

        seedKnownDevicesFromMappings()
        refreshPauseStateIfNeeded()
        refreshPermissionStatus()
        refreshInputSourceState()
        startPermissionMonitoring()
        startInputSourceChangeObservation()

        if !isAutoSwitchActive {
            if !autoSwitchEnabled {
                recordAction("Auto-switch is currently disabled.")
            } else if let pauseUntil {
                recordAction("Auto-switch paused until \(pauseUntil.formatted(date: .omitted, time: .shortened)).")
            }
        }
    }

    convenience init() {
        self.init(
            permissionService: PermissionService(),
            hidKeyboardMonitor: HIDKeyboardMonitor(),
            inputSourceService: InputSourceService(),
            mappingStore: MappingStore(),
            appSettingsStore: AppSettingsStore(),
            clock: SystemClock()
        )
    }

    isolated deinit {
        permissionRefreshTask?.cancel()
        if let inputSourceChangeObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceChangeObserver)
        }
    }

    var isKeyboardMonitorRunning: Bool {
        hidKeyboardMonitor.isRunning
    }

    var isInputMonitoringGranted: Bool {
        status.permissionStatus == .granted
    }

    var isAutoSwitchActive: Bool {
        guard autoSwitchEnabled else {
            return false
        }

        guard let pauseUntil else {
            return true
        }

        return pauseUntil < clock.now
    }

    var isAutoSwitchPaused: Bool {
        guard let pauseUntil else {
            return false
        }

        return pauseUntil >= clock.now
    }

    var canUndoLastSwitch: Bool {
        lastAction?.fromInputSourceId != nil
    }

    /// Without Input Monitoring the app can do nothing at all, and as a menu
    /// bar app it has no window to say so - hence the first-run explainer.
    var needsPermissionOnboarding: Bool {
        !isInputMonitoringGranted
    }

    /// macOS usually only lets a process read HID events after a relaunch that
    /// follows the grant, so a granted-but-stopped monitor means "restart me".
    var needsRelaunchAfterGrant: Bool {
        isInputMonitoringGranted && !hidKeyboardMonitor.isRunning
    }

    /// The welcome window stays until permission works and the user has seen
    /// the last step, so a relaunch after the grant does not end in silence.
    var needsOnboarding: Bool {
        needsPermissionOnboarding || needsRelaunchAfterGrant || !hasCompletedOnboarding
    }

    /// Running, but without the keyboards another app holds exclusively.
    var monitorHasPartialAccess: Bool {
        hidKeyboardMonitor.isRunning && hidKeyboardMonitor.lastStartErrorMessage != nil
    }

    func completeOnboarding() {
        guard !hasCompletedOnboarding else {
            return
        }

        hasCompletedOnboarding = true
        appSettingsStore.set(true, forKey: Self.onboardingCompletedDefaultsKey)
    }

    /// Starts a fresh copy once this process has exited, then quits: macOS
    /// applies a new Input Monitoring grant only to a new process.
    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Paths and PIDs are passed as arguments, never spliced into the script.
        process.arguments = [
            "-c",
            // Waits at most 10 s for this process to exit, then lets Launch
            // Services settle before opening the app again.
            "i=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $i -lt 100 ]; do /bin/sleep 0.1; i=$((i+1)); done; /bin/sleep 0.3; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath,
            String(ProcessInfo.processInfo.processIdentifier)
        ]

        do {
            try process.run()
        } catch {
            recordFailure("Could not relaunch InputPilot (\(error.localizedDescription)). Quit it and open it again.")
            return
        }

        NSApp.terminate(nil)
    }

    var keyboardMonitorHint: String? {
        if !isInputMonitoringGranted {
            return "Keyboard monitor paused: Input Monitoring permission is required."
        }

        if let monitorError = hidKeyboardMonitor.lastStartErrorMessage {
            return monitorError
        }

        if !hidKeyboardMonitor.isRunning {
            return "Keyboard monitor is unavailable right now."
        }

        if activeKeyboardDevice == nil {
            return "Press any key to detect the active keyboard device."
        }

        return nil
    }

    var selectableInputSources: [InputSourceInfo] {
        enabledInputSources.filter { $0.isSelectable }
    }

    var hasMappingConflicts: Bool {
        !mappingConflicts.isEmpty
    }

    func requestInputMonitoringPermission() {
        permissionService.requestInputMonitoring()
        refreshPermissionStatus()
    }

    func openInputMonitoringSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    func copyDebugLogToClipboard() {
        let payload = debugLogService.export()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        logInfo(category: "debug", message: "Copied debug log to clipboard.")
    }

    func exportDebugLog(to url: URL) {
        let payload = debugLogService.export()
        do {
            try payload.write(to: url, atomically: true, encoding: .utf8)
            logInfo(category: "debug", message: "Exported debug log to \(url.lastPathComponent).")
        } catch {
            // Shown at the top of the log window being exported from. Not a
            // switching error, so it must not replace one in the menu.
            logError(category: "debug", message: "Debug log export failed: \(error.localizedDescription)")
        }
    }

    func setAutoSwitchEnabled(_ enabled: Bool) {
        guard autoSwitchEnabled != enabled else {
            return
        }

        autoSwitchEnabled = enabled
        appSettingsStore.set(enabled, forKey: Self.autoSwitchEnabledDefaultsKey)

        if !enabled {
            switchController.reset()
            recordAction("Auto-switch disabled.")
            return
        }

        autoSwitchOffReason = nil
        recordAction("Auto-switch enabled.")

        if isAutoSwitchActive {
            reevaluateActiveDevice()
        }
    }

    func setSwitchOnModifierOnlyKeys(_ enabled: Bool) {
        guard switchOnModifierOnlyKeys != enabled else {
            return
        }

        switchOnModifierOnlyKeys = enabled
        appSettingsStore.set(enabled, forKey: Self.switchOnModifierOnlyKeysDefaultsKey)
        recordAction(enabled
            ? "Modifier-only keys now trigger switching."
            : "Modifier-only keys no longer trigger switching.")

        if enabled, isAutoSwitchActive {
            reevaluateActiveDevice()
        }
    }

    func setIgnoreFunctionKeys(_ enabled: Bool) {
        guard ignoreFunctionKeys != enabled else {
            return
        }

        ignoreFunctionKeys = enabled
        appSettingsStore.set(enabled, forKey: Self.ignoreFunctionKeysDefaultsKey)
        hidKeyboardMonitor.ignoresFunctionKeys = enabled
        recordAction(enabled ? "F1\u{2013}F12 are now ignored." : "F1\u{2013}F12 now count as typing.")
    }

    func setManualChangePolicy(_ policy: ManualChangePolicy) {
        guard manualChangePolicy != policy else {
            return
        }

        manualChangePolicy = policy
        appSettingsStore.set(policy.rawValue, forKey: Self.manualChangePolicyDefaultsKey)
        recordAction("When you change the input source yourself: \u{201C}\(policy.title)\u{201D}.")
        // Applies from the next key press. Re-evaluating here would switch away
        // from the layout the user is holding the moment they touch the picker.
        heldSourceId = nil
        if manualHoldDescription != nil {
            manualHoldDescription = nil
        }
    }

    func pause(minutes: Int) {
        guard minutes > 0 else {
            return
        }

        let until = clock.now.addingTimeInterval(TimeInterval(minutes * 60))
        pauseUntil = until
        appSettingsStore.set(until, forKey: Self.pauseUntilDefaultsKey)
        switchController.reset()
        recordAction("Auto-switch paused until \(until.formatted(date: .omitted, time: .shortened)).")
    }

    func resume() {
        guard pauseUntil != nil else {
            return
        }

        pauseUntil = nil
        appSettingsStore.set(Optional<Date>.none, forKey: Self.pauseUntilDefaultsKey)
        recordAction("Pause ended.")

        if isAutoSwitchActive {
            reevaluateActiveDevice()
        }
    }

    func undoLastSwitch() {
        guard let lastAction, let previousSourceId = lastAction.fromInputSourceId else {
            return
        }

        let previousSourceName = inputSourceName(for: previousSourceId)
        guard attemptSelectInputSource(id: previousSourceId, reason: "undo") else {
            recordFailure("Undo failed for \(lastAction.deviceDisplayName) -> \(previousSourceName).")
            return
        }

        refreshInputSourceState()
        self.lastAction = nil
        clearLastError()
        recordAction("Undid last switch: \(lastAction.deviceDisplayName) -> \(previousSourceName).")
    }

    /// "Use U.S. for Keychron K2" in the menu: map the keyboard in use to the
    /// source selected right now, without opening Settings.
    func useCurrentInputSourceForActiveDevice() {
        guard let activeDeviceKey, let currentInputSourceId,
              selectableInputSources.contains(where: { $0.id == currentInputSourceId }) else {
            return
        }

        setMapping(for: activeDeviceKey, inputSourceId: currentInputSourceId)
    }

    func mappedInputSourceId(for deviceKey: KeyboardDeviceKey) -> String? {
        mappingStore.getMapping(for: deviceKey)
    }

    func perDeviceFallbackInputSourceId(for deviceKey: KeyboardDeviceKey) -> String? {
        mappingStore.getPerDeviceFallback(for: deviceKey)
    }

    func setGlobalFallbackInputSourceId(_ inputSourceId: String?) {
        let normalizedInputSourceId = InputSourceInfo.normalizedId(inputSourceId)
        guard globalFallbackInputSourceId != normalizedInputSourceId else {
            return
        }

        globalFallbackInputSourceId = normalizedInputSourceId
        appSettingsStore.set(normalizedInputSourceId, forKey: Self.globalFallbackInputSourceIdDefaultsKey)

        if let normalizedInputSourceId {
            recordAction("Global fallback set to \(inputSourceName(for: normalizedInputSourceId)).")
        } else {
            recordAction("Global fallback cleared.")
        }
        clearLastError()

        reevaluateActiveDevice()
    }

    func useCurrentInputSourceAsGlobalFallback() {
        guard let currentInputSourceId else {
            recordFailure("Cannot set global fallback: no current input source.")
            return
        }

        guard inputSourceService.existsEnabledInputSource(id: currentInputSourceId) else {
            recordFailure("Cannot set global fallback: current input source is not enabled.")
            return
        }

        setGlobalFallbackInputSourceId(currentInputSourceId)
    }

    func setMapping(for deviceKey: KeyboardDeviceKey, inputSourceId: String?) {
        if let inputSourceId, !inputSourceId.isEmpty {
            mappingStore.setMapping(deviceKey: deviceKey, inputSourceId: inputSourceId)
            let sourceName = inputSourceName(for: inputSourceId)
            recordAction("Saved mapping for \(deviceTitle(for: deviceKey)) -> \(sourceName).")
            clearLastError()
        } else {
            mappingStore.removeMapping(deviceKey: deviceKey)
            recordAction("Removed mapping for \(deviceTitle(for: deviceKey)).")
            clearLastError()
        }

        refreshMappingConflicts(usingEnabledSources: enabledInputSources)

        if deviceKey == activeDeviceKey {
            reevaluateActiveDevice()
        }
    }

    func setPerDeviceFallback(for deviceKey: KeyboardDeviceKey, inputSourceId: String?) {
        let normalizedInputSourceId = InputSourceInfo.normalizedId(inputSourceId)
        mappingStore.setPerDeviceFallback(deviceKey: deviceKey, inputSourceId: normalizedInputSourceId)

        addKnownDevice(deviceKey)

        if let normalizedInputSourceId {
            recordAction("Saved fallback for \(deviceTitle(for: deviceKey)) -> \(inputSourceName(for: normalizedInputSourceId)).")
        } else {
            recordAction("Removed fallback for \(deviceTitle(for: deviceKey)).")
        }
        clearLastError()

        if deviceKey == activeDeviceKey {
            reevaluateActiveDevice()
        }
    }

    func forgetDevice(_ deviceKey: KeyboardDeviceKey) {
        mappingStore.removeMapping(deviceKey: deviceKey)
        mappingStore.setPerDeviceFallback(deviceKey: deviceKey, inputSourceId: nil)
        detectedDevicesByKey.removeValue(forKey: deviceKey)
        knownDeviceKeys.removeAll { $0 == deviceKey }
        if deviceKey == activeDeviceKey {
            clearActiveKeyboardDevice()
        }
        if conflictFixTargetDeviceKey == deviceKey {
            conflictFixTargetDeviceKey = nil
        }
        refreshMappingConflicts(usingEnabledSources: enabledInputSources)
        recordAction("Forgot device: \(deviceTitle(for: deviceKey)).")
        clearLastError()
    }

    func openMappingFix(for deviceKey: KeyboardDeviceKey) {
        addKnownDevice(deviceKey)
        conflictFixTargetDeviceKey = deviceKey
    }

    func refreshInputSourcesNow() {
        refreshInputSourceState(force: true)
    }

    private func seedKnownDevicesFromMappings() {
        knownDeviceKeys = mappingStore.allKnownDeviceKeys()
        sortKnownDevices()
    }

    private func refreshPermissionStatus() {
        let previousStatus = status.permissionStatus
        let newStatus = permissionStatus(for: permissionService.checkInputMonitoring())

        if status.permissionStatus != newStatus {
            status.permissionStatus = newStatus
            let changeMessage = "Permission status changed: \(previousStatus.rawValue) -> \(newStatus.rawValue)."
            if newStatus == .granted {
                logInfo(category: "permission", message: changeMessage)
            } else {
                logWarn(category: "permission", message: changeMessage)
            }
        }

        // Handle the transition before reacting to the new state: the granted
        // branch clears the last error, which must not erase a monitor-start
        // failure that updateKeyboardMonitoringState records right after.
        if previousStatus == .granted && newStatus != .granted {
            switchController.reset()
            recordFailure("Input Monitoring permission was revoked. Keyboard monitor stopped.")
            logWarn(category: "permission", message: "Input Monitoring permission was revoked during runtime.")
        } else if previousStatus != .granted && newStatus == .granted {
            recordAction("Input Monitoring permission granted.")
            logInfo(category: "permission", message: "Input Monitoring permission granted.")
            clearLastError()
        }

        updateKeyboardMonitoringState()
    }

    private func refreshInputSourceState(force: Bool = true) {
        let now = clock.now
        if !force, now.timeIntervalSince(lastInputSourceRefreshAt) < Self.inputSourcePollIntervalSeconds {
            return
        }
        lastInputSourceRefreshAt = now

        let sources = inputSourceService.listEnabledInputSources()
        let currentId = inputSourceService.currentInputSourceId()
        let currentName = sources.first(where: { $0.id == currentId })?.name
        let didEnabledSourcesChange = enabledInputSources != sources

        if didEnabledSourcesChange {
            enabledInputSources = sources
        }

        if currentInputSourceId != currentId {
            currentInputSourceId = currentId
        }

        if currentInputSourceName != currentName {
            currentInputSourceName = currentName
        }

        // A manual change belongs to the keyboard in use when it is made, even
        // if the next key press comes from another one.
        if manualChangePolicy == .keepUntilSwitchBack,
           let currentId, let lastAppliedSourceId, currentId != lastAppliedSourceId,
           let activeDeviceKey,
           let targetId = resolvedTargetInputSourceId(for: activeDeviceKey), targetId != currentId {
            heldSourceId = currentId
        }

        let displaySource: String
        if let currentName {
            displaySource = currentName
        } else if let currentId {
            displaySource = currentId
        } else {
            displaySource = "none"
        }

        if status.activeInputSource != displaySource {
            status.activeInputSource = displaySource
        }

        if force || didEnabledSourcesChange {
            refreshMappingConflicts(usingEnabledSources: sources)
        }
    }

    private func startPermissionMonitoring() {
        let pollInterval = permissionPollInterval
        permissionRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await MainActor.run {
                    self?.refreshPauseStateIfNeeded()
                    self?.refreshPermissionStatus()
                    self?.refreshInputSourceState(force: false)
                }
                try? await Task.sleep(for: pollInterval)
            }
        }
    }

    private func startInputSourceChangeObservation() {
        inputSourceChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshInputSourceState()
            }
        }
    }

    private func updateKeyboardMonitoringState() {
        guard isInputMonitoringGranted else {
            let wasRunning = hidKeyboardMonitor.isRunning
            // Also when it never ran: only this clears an earlier refusal, so
            // that the next grant is tried again.
            hidKeyboardMonitor.stop()
            if wasRunning {
                debugLog("Stopped HID monitor because permission is not granted.")
                logWarn(category: "hid-monitor", message: "HID monitor stopped because permission is not granted.")
            }
            lastMonitorStartFailure = nil
            clearActiveKeyboardDevice()

            return
        }

        let wasRunning = hidKeyboardMonitor.isRunning
        let didStart = hidKeyboardMonitor.start { [weak self] detectedDevice, eventKind in
            Task { @MainActor [weak self] in
                self?.handleDetectedKeyboard(detectedDevice, eventKind: eventKind)
            }
        }
        hidKeyboardMonitor.onDeviceRemoved = { [weak self] removedDevice in
            Task { @MainActor [weak self] in
                self?.handleRemovedKeyboard(removedDevice)
            }
        }

        guard didStart else {
            let failureMessage = hidKeyboardMonitor.lastStartErrorMessage ?? "Keyboard detection could not start although permission is granted."
            // The permission poll retries every second; log each distinct
            // failure once so it cannot crowd everything else out of the log.
            if lastMonitorStartFailure != failureMessage {
                lastMonitorStartFailure = failureMessage
                recordFailure(failureMessage)
                debugLog(failureMessage)
                logError(category: "hid-monitor", message: failureMessage)
            }
            return
        }

        if !wasRunning && hidKeyboardMonitor.isRunning {
            logInfo(category: "hid-monitor", message: "HID monitor started.")
            if let partialAccessMessage = hidKeyboardMonitor.lastStartErrorMessage {
                logWarn(category: "hid-monitor", message: partialAccessMessage)
            }
        }

        if let lastMonitorStartFailure, lastAutoSwitchError == lastMonitorStartFailure {
            clearLastError()
        }
        self.lastMonitorStartFailure = nil
    }

    private func clearActiveKeyboardDevice() {
        switchController.reset()

        activeDeviceKey = nil
        if activeKeyboardDevice != nil {
            activeKeyboardDevice = nil
        }
        if manualHoldDescription != nil {
            manualHoldDescription = nil
        }

        if status.activeKeyboard != "none" {
            status.activeKeyboard = "none"
        }
    }

    private func handleRemovedKeyboard(_ removedDevice: ActiveKeyboardDevice) {
        guard let activeKeyboardDevice, activeKeyboardDevice == removedDevice else {
            return
        }

        clearActiveKeyboardDevice()
        logInfo(
            category: "active-device",
            message: "Active device \(removedDevice.displayName) disconnected."
        )
    }

    private func handleDetectedKeyboard(_ detectedDevice: ActiveKeyboardDevice, eventKind: KeyboardEventKind) {
        let deviceKey = registerDetectedDevice(detectedDevice)
        activeDeviceKey = deviceKey
        let hasChanged = activeKeyboardDevice != detectedDevice

        if hasChanged {
            activeKeyboardDevice = detectedDevice

            let keyboardLine = detectedDevice.displayName
            if status.activeKeyboard != keyboardLine {
                status.activeKeyboard = keyboardLine
            }

            logInfo(
                category: "active-device",
                message: "Active device changed to \(keyboardLine) (VID \(KeyboardFingerprint.hardwareIdLabel(detectedDevice.vendorId)), PID \(KeyboardFingerprint.hardwareIdLabel(detectedDevice.productId)))."
            )
        }

        // A lone modifier press (e.g. the Cmd before a shortcut) still updates the
        // active-device display above, but only triggers a switch when the user
        // opted in. Settings-driven re-evaluations use .deviceStabilized and
        // are never gated here.
        if case .keyDown(isModifier: true) = eventKind, !switchOnModifierOnlyKeys {
            return
        }

        // Counted only past the modifier gate, so a lone ⌘ on the other
        // keyboard does not count as switching keyboards.
        if deviceKey != lastSwitchingDeviceKey {
            if lastSwitchingDeviceKey != nil, manualChangePolicy == .keepUntilKeyboardChange {
                // Re-arm from what is selected now rather than from nothing, so
                // a ⌃Space pressed while this keyboard's switch is still pending
                // counts as a manual change instead of being reverted.
                endManualHold(appliedSourceId: inputSourceService.currentInputSourceId())
            }
            lastSwitchingDeviceKey = deviceKey
        }

        evaluateSwitch(for: deviceKey, eventKind: eventKind)
    }

    private func registerDetectedDevice(_ device: ActiveKeyboardDevice) -> KeyboardDeviceKey {
        let observedDeviceKey = KeyboardDeviceKey(device: device)
        let canonicalDeviceKey = DeviceKeyResolver.canonicalKey(
            for: observedDeviceKey,
            among: knownDeviceKeys,
            lastSeen: detectedDevicesByKey,
            connectedDevices: { [hidKeyboardMonitor] in hidKeyboardMonitor.connectedDevices() }
        )
        detectedDevicesByKey[canonicalDeviceKey] = device

        addKnownDevice(canonicalDeviceKey)

        return canonicalDeviceKey
    }

    private func evaluateSwitch(for deviceKey: KeyboardDeviceKey, eventKind: KeyboardEventKind) {
        let targetInputSourceId = resolvedTargetInputSourceId(for: deviceKey)
        // Read fresh: the cached value goes stale when the user changes the
        // source outside the app (menu bar, shortcuts) between polls.
        let currentSourceId = inputSourceService.currentInputSourceId()

        // Already on this keyboard's source, whoever selected it: nothing is
        // being held against the user any more. Except with two layouts, where
        // the source held on one keyboard is the other keyboard's own.
        if let targetInputSourceId, currentSourceId == targetInputSourceId, currentSourceId != heldSourceId {
            endManualHold(appliedSourceId: currentSourceId)
        }

        switchController.evaluateSwitch(
            device: deviceKey,
            currentSource: currentSourceId,
            mapping: targetInputSourceId,
            isAutoSwitchActive: isAutoSwitchActive,
            eventKind: eventKind
        ) { [weak self] device, targetInputSourceId, trigger in
            guard let self else {
                return false
            }

            return self.performAutoSwitch(
                for: device,
                targetInputSourceId: targetInputSourceId,
                trigger: trigger
            )
        }
    }

    private func performAutoSwitch(
        for deviceKey: KeyboardDeviceKey,
        targetInputSourceId: String,
        trigger: KeyboardEventKind
    ) -> Bool {
        guard isAutoSwitchActive else {
            return false
        }

        guard deviceKey == activeDeviceKey else {
            return false
        }

        // One fresh read serves both the no-op guard and the undo baseline, so an
        // externally changed source can neither suppress a needed switch nor
        // corrupt what Undo restores.
        let freshCurrentInputSourceId = inputSourceService.currentInputSourceId()

        guard targetInputSourceId != freshCurrentInputSourceId else {
            return false
        }

        if let lastAppliedSourceId, freshCurrentInputSourceId != lastAppliedSourceId,
           !shouldOverrideManualChange(to: freshCurrentInputSourceId) {
            return false
        }

        let targetSourceName = inputSourceName(for: targetInputSourceId)
        let deviceName = deviceTitle(for: deviceKey)
        let triggerLabel: String = trigger.isNonModifierKeyDown ? "keyDown" : "stabilized"

        guard attemptSelectInputSource(id: targetInputSourceId, reason: "auto-switch(\(triggerLabel)) for \(deviceName)") else {
            recordFailure("Auto-switch failed for \(deviceName) -> \(targetSourceName).")
            return false
        }

        refreshInputSourceState()
        // Only a switch that took effect becomes the baseline. One that did not
        // (seen with some CJK input methods) must be retried on the next key,
        // not mistaken for the user picking the old source.
        endManualHold(appliedSourceId: currentInputSourceId == targetInputSourceId ? targetInputSourceId : nil)
        lastAction = SwitchAction(
            timestamp: clock.now,
            fromInputSourceId: freshCurrentInputSourceId,
            toInputSourceId: targetInputSourceId,
            deviceDisplayName: deviceName
        )
        clearLastError()
        recordAction("Auto-switched \(deviceName) -> \(targetSourceName).")
        return true
    }

    /// The input source changed since InputPilot last set it, so someone else
    /// chose it. Applies the user's policy; returns whether to switch anyway.
    private func shouldOverrideManualChange(to manualSourceId: String?) -> Bool {
        let sourceName = manualSourceId.map(inputSourceName(for:)) ?? "your choice"

        switch manualChangePolicy {
        case .revertOnNextKeyPress:
            return true
        case .keepUntilKeyboardChange:
            beginManualHold("Keeping \(sourceName) until you switch keyboards.")
            return false
        case .keepUntilSwitchBack:
            heldSourceId = manualSourceId
            beginManualHold("Keeping \(sourceName) until you switch back yourself.")
            return false
        case .turnOffAutoSwitch:
            setAutoSwitchEnabled(false)
            autoSwitchOffReason = "Turned off because you changed the input source to \(sourceName) yourself."
            logInfo(category: "manual-change", message: "Auto-switch turned off after a manual change to \(sourceName).")
            return false
        }
    }

    /// Logs once per hold: every key press during a hold lands here again.
    private func beginManualHold(_ description: String) {
        guard manualHoldDescription != description else {
            return
        }

        manualHoldDescription = description
        recordAction(description)
        logInfo(category: "manual-change", message: description)
    }

    private func endManualHold(appliedSourceId: String?) {
        lastAppliedSourceId = appliedSourceId
        heldSourceId = nil
        if manualHoldDescription != nil {
            manualHoldDescription = nil
        }
    }

    /// Settings changes are deliberate: they end any manual hold and apply to
    /// the keyboard in use straight away.
    private func reevaluateActiveDevice() {
        endManualHold(appliedSourceId: nil)
        guard let activeDeviceKey else {
            return
        }

        evaluateSwitch(for: activeDeviceKey, eventKind: .deviceStabilized)
    }

    private func addKnownDevice(_ deviceKey: KeyboardDeviceKey) {
        guard !knownDeviceKeys.contains(deviceKey) else {
            return
        }

        knownDeviceKeys.append(deviceKey)
        sortKnownDevices()
    }

    private func sortKnownDevices() {
        knownDeviceKeys.sort { lhs, rhs in
            let leftName = deviceTitle(for: lhs)
            let rightName = deviceTitle(for: rhs)
            let order = leftName.localizedCaseInsensitiveCompare(rightName)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    func inputSourceName(for id: String) -> String {
        enabledInputSources.first(where: { $0.id == id })?.name
            ?? inputSourceService.installedInputSourceName(id: id)
            ?? id
    }

    /// The keyboard's mapping, its own fallback, then the global one - the
    /// first that is still enabled.
    func resolvedTargetInputSourceId(for deviceKey: KeyboardDeviceKey) -> String? {
        [
            mappingStore.getMapping(for: deviceKey),
            mappingStore.getPerDeviceFallback(for: deviceKey),
            globalFallbackInputSourceId
        ]
        .compactMap { $0 }
        .first(where: inputSourceService.existsEnabledInputSource(id:))
    }

    private func refreshMappingConflicts(usingEnabledSources sources: [InputSourceInfo]) {
        let enabledIds = Set(sources.map(\.id))
        let conflicts = mappingStore.validateMappings(availableEnabledIds: enabledIds)
        guard mappingConflicts != conflicts else {
            return
        }

        let previousCount = mappingConflicts.count
        mappingConflicts = conflicts

        if let conflictFixTargetDeviceKey,
           !mappingConflicts.contains(where: { $0.deviceKey == conflictFixTargetDeviceKey }) {
            self.conflictFixTargetDeviceKey = nil
        }

        if conflicts.isEmpty, previousCount > 0 {
            logInfo(category: "conflict", message: "All mapping conflicts resolved.")
        } else if !conflicts.isEmpty {
            logWarn(category: "conflict", message: "Detected \(conflicts.count) mapping conflict(s).")
        }
    }

    private func attemptSelectInputSource(id: String, reason: String) -> Bool {
        let sourceName = inputSourceName(for: id)
        logInfo(category: "input-source", message: "Attempting \(reason): \(sourceName) (\(id)).")

        let didSelect = inputSourceService.selectInputSource(id: id)
        if didSelect {
            logInfo(category: "input-source", message: "Selection succeeded for \(sourceName) (\(id)).")
        } else {
            logError(category: "input-source", message: "Selection failed for \(sourceName) (\(id)).")
        }

        return didSelect
    }

    private func logInfo(category: String, message: String) {
        debugLogService.logInfo(category: category, message: message)
        debugLogEntries = debugLogService.entries
    }

    private func logWarn(category: String, message: String) {
        debugLogService.logWarn(category: category, message: message)
        debugLogEntries = debugLogService.entries
    }

    private func logError(category: String, message: String) {
        debugLogService.logError(category: category, message: message)
        debugLogEntries = debugLogService.entries
    }

    private func recordAction(_ message: String) {
        lastAutoSwitchAction = message
        debugLog(message)
    }

    private func recordFailure(_ message: String) {
        lastAutoSwitchAction = message
        lastAutoSwitchError = message
        debugLog("ERROR: \(message)")
    }

    private func clearLastError() {
        if lastAutoSwitchError != nil {
            lastAutoSwitchError = nil
        }
    }

    private func permissionStatus(for accessType: IOHIDAccessType) -> PermissionStatus {
        switch accessType {
        case kIOHIDAccessTypeGranted:
            return .granted
        case kIOHIDAccessTypeDenied:
            return .denied
        default:
            return .unknown
        }
    }

    private func refreshPauseStateIfNeeded() {
        guard let pauseUntil else {
            return
        }

        guard pauseUntil < clock.now else {
            return
        }

        self.pauseUntil = nil
        appSettingsStore.set(Optional<Date>.none, forKey: Self.pauseUntilDefaultsKey)
        recordAction("Pause ended.")

        if isAutoSwitchActive {
            reevaluateActiveDevice()
        }
    }

    private func debugLog(_ message: String) {
#if DEBUG
        logger.debug("\(message, privacy: .public)")
#endif
    }
}
