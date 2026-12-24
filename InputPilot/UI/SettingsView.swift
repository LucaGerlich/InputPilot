import SwiftUI

struct SettingsView: View {
    let updaterService: UpdaterService

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var loginItem: LoginItemController
    @State private var checksForUpdatesAutomatically = true

    var body: some View {
        Form {
            if appState.hasMappingConflicts {
                conflictsSection
            }

            keyboardsSection
            switchingSection
            fallbackSection
            updatesSection
            statusSection

            AboutSection()
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 520)
        .onAppear {
            appState.refreshInputSourcesNow()
            loginItem.refresh()
            checksForUpdatesAutomatically = updaterService.automaticallyChecksForUpdates
        }
        // Back from System Settings, where a login item is approved.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .onChange(of: checksForUpdatesAutomatically) { newValue in
            updaterService.automaticallyChecksForUpdates = newValue
        }
    }

    // MARK: - Sections

    private var conflictsSection: some View {
        Section("Needs Attention") {
            ForEach(appState.mappingConflicts) { conflict in
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text("\(appState.deviceTitle(for: conflict.deviceKey)) → \(appState.inputSourceName(for: conflict.mappedSourceId))")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }

                    Text(conflict.reason.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Choose Another Input Source") {
                        appState.openMappingFix(for: conflict.deviceKey)
                    }
                    .accessibilityLabel("Choose another input source for \(appState.deviceTitle(for: conflict.deviceKey))")
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var keyboardsSection: some View {
        Section {
            if appState.knownDeviceKeys.isEmpty {
                Text("Type a few keys on each keyboard you use, and it appears here.")
                    .foregroundStyle(.secondary)
            }

            ForEach(orderedDeviceKeys, id: \.self) { deviceKey in
                deviceMappingRow(for: deviceKey)
            }
        } header: {
            Text("Keyboards")
        } footer: {
            if appState.knownDeviceKeys.count == 1 {
                Text("InputPilot switches when you move between keyboards. Give this one an input source now; the next keyboard you type on appears here too.")
            }
        }
    }

    private var switchingSection: some View {
        Section {
            Toggle(
                "Automatic switching",
                isOn: Binding(
                    get: { appState.autoSwitchEnabled },
                    set: { appState.setAutoSwitchEnabled($0) }
                )
            )

            if let reason = appState.autoSwitchOffReason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.isAutoSwitchPaused, let pauseUntil = appState.pauseUntil {
                LabeledContent(appState.pausedUntilText(pauseUntil)) {
                    Button("Resume") {
                        appState.resume()
                    }
                }
            }

            Toggle(
                "Open InputPilot at login",
                isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                )
            )

            if loginItem.status == .requiresApproval {
                LabeledContent("Waiting for your approval in System Settings") {
                    Button("Open Login Items…") {
                        loginItem.openSystemSettingsLoginItems()
                    }
                }
            }

            if let error = loginItem.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Picker(
                "When you change the input source yourself",
                selection: Binding(
                    get: { appState.manualChangePolicy },
                    set: { appState.setManualChangePolicy($0) }
                )
            ) {
                ForEach(ManualChangePolicy.allCases) { policy in
                    Text(policy.title)
                        .tag(policy)
                }
            }

            Toggle(
                "Switch on modifier-only key presses",
                isOn: Binding(
                    get: { appState.switchOnModifierOnlyKeys },
                    set: { appState.setSwitchOnModifierOnlyKeys($0) }
                )
            )

            Toggle(
                "Ignore F1\u{2013}F12",
                isOn: Binding(
                    get: { appState.ignoreFunctionKeys },
                    set: { appState.setIgnoreFunctionKeys($0) }
                )
            )
        } header: {
            Text("Switching")
        } footer: {
            Text("A change counts as yours when anything but InputPilot makes it: ⌃Space, the input menu, Undo, or macOS's own \u{201C}Automatically switch to a document's input source\u{201D}. A lone Shift, Control, Option, or Command press only switches when modifier-only switching is on. On Apple keyboards F1\u{2013}F12 include the brightness and volume keys. Any other key, including the Tab in Cmd+Tab, counts as typing on that keyboard.")
        }
    }

    private var fallbackSection: some View {
        Section {
            if appState.selectableInputSources.isEmpty {
                Text("No selectable input sources available.")
                    .foregroundStyle(.secondary)
            } else {
                inputSourcePicker(
                    "Every other keyboard",
                    none: "No fallback",
                    selected: appState.globalFallbackInputSourceId,
                    onSelect: appState.setGlobalFallbackInputSourceId
                )

                Button("Use Current Input Source for Every Other Keyboard") {
                    appState.useCurrentInputSourceAsGlobalFallback()
                }
                .disabled(appState.currentInputSourceId == nil)
            }
        } header: {
            Text("Fallbacks")
        } footer: {
            Text("A keyboard's own fallback is used when it has no input source or its input source was removed. This one covers every keyboard without either.")
        }
    }

    private var updatesSection: some View {
        Section {
            Toggle("Check for updates automatically", isOn: $checksForUpdatesAutomatically)

            Button("Check Now…") {
                updaterService.checkForUpdates()
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Asks GitHub about once a day whether a newer version exists. Nothing about your keyboards or typing is sent.")
        }
    }

    private var statusSection: some View {
        Section("Status") {
            statusRow(appState.permissionLine)
            statusRow(appState.monitorLine)
            statusRow(appState.activeKeyboardLine)
            statusRow(appState.activeInputSourceLine)
            // A failure is both; say it once.
            if appState.lastAutoSwitchAction != appState.lastAutoSwitchError {
                LabeledContent("Last action", value: appState.lastAutoSwitchAction)
            }

            if let error = appState.lastAutoSwitchError {
                LabeledContent("Error") {
                    Text(error).foregroundStyle(.red)
                }
            }

            if let hint = appState.keyboardMonitorHint, hint != appState.lastAutoSwitchError {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !appState.isInputMonitoringGranted {
                Button("Open Input Monitoring Settings…") {
                    appState.openInputMonitoringSettings()
                }
            } else if !appState.isKeyboardMonitorRunning || appState.monitorHasPartialAccess {
                Button("Relaunch InputPilot") {
                    appState.relaunch()
                }
            }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func deviceMappingRow(for deviceKey: KeyboardDeviceKey) -> some View {
        let title = appState.deviceTitle(for: deviceKey)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.headline)

                if appState.conflictFixTargetDeviceKey == deviceKey {
                    Text("Needs a new input source")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.15), in: Capsule())
                }
            }

            Text(appState.deviceSubtitle(for: deviceKey))
                .font(.caption)
                .foregroundStyle(.secondary)

            if appState.selectableInputSources.isEmpty {
                Text("No selectable input sources available.")
                    .foregroundStyle(.secondary)
            } else {
                inputSourcePicker(
                    "Input source",
                    none: "Not mapped",
                    selected: appState.mappedInputSourceId(for: deviceKey),
                    onSelect: { appState.setMapping(for: deviceKey, inputSourceId: $0) }
                )
                .accessibilityLabel("Input source for \(title)")

                inputSourcePicker(
                    "Fallback",
                    none: "No fallback",
                    selected: appState.perDeviceFallbackInputSourceId(for: deviceKey),
                    onSelect: { appState.setPerDeviceFallback(for: deviceKey, inputSourceId: $0) }
                )
                .accessibilityLabel("Fallback input source for \(title)")
            }

            Button("Forget This Keyboard", role: .destructive) {
                appState.forgetDevice(deviceKey)
            }
            .accessibilityLabel("Forget \(title)")
        }
        .padding(.vertical, 4)
    }

    /// A stored source that was removed or disabled stays visible. Shown as
    /// "none", it would look as if it had never been set.
    private func inputSourcePicker(
        _ title: String,
        none: String,
        selected: String?,
        onSelect: @escaping @MainActor (String?) -> Void
    ) -> some View {
        Picker(title, selection: Binding(get: { selected }, set: { onSelect($0) })) {
            Text(none)
                .tag(String?.none)

            if let selected, !appState.selectableInputSources.contains(where: { $0.id == selected }) {
                Text("\(appState.inputSourceName(for: selected)) (unavailable)")
                    .tag(String?.some(selected))
            }

            ForEach(appState.selectableInputSources) { inputSource in
                Text(inputSource.name)
                    .tag(String?.some(inputSource.id))
            }
        }
    }

    private func statusRow(_ line: String) -> some View {
        Text(line)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Order

    private var orderedDeviceKeys: [KeyboardDeviceKey] {
        guard let fixTarget = appState.conflictFixTargetDeviceKey else {
            return appState.knownDeviceKeys
        }

        var keys = appState.knownDeviceKeys
        if let index = keys.firstIndex(of: fixTarget) {
            keys.remove(at: index)
            keys.insert(fixTarget, at: 0)
        }
        return keys
    }
}
