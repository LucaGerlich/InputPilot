import Combine
import Foundation
import Sparkle

/// Thin wrapper around Sparkle's standard updater so UI code has one
/// obvious entry point and no direct framework dependency.
@MainActor
final class UpdaterService: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
	/// The version Sparkle found on its own and is waiting to install. For an
	/// app without a Dock icon its window opens behind everything else, so the
	/// menu bar has to point to it.
	@Published private(set) var pendingUpdateVersion: String?

	private var updaterController: SPUStandardUpdaterController?

	override init() {
		super.init()
		// Created here, not on first use: creating it starts the daily check.
		updaterController = SPUStandardUpdaterController(
			startingUpdater: true,
			updaterDelegate: nil,
			userDriverDelegate: self
		)
	}

	/// Also brings an update window that is already open to the front.
	func checkForUpdates() {
		updaterController?.checkForUpdates(nil)
	}

	/// Sparkle's own setting: on, it asks GitHub about once a day.
	var automaticallyChecksForUpdates: Bool {
		get { updaterController?.updater.automaticallyChecksForUpdates ?? false }
		set { updaterController?.updater.automaticallyChecksForUpdates = newValue }
	}

	// MARK: - SPUStandardUserDriverDelegate

	var supportsGentleScheduledUpdateReminders: Bool {
		true
	}

	func standardUserDriverWillHandleShowingUpdate(
		_ handleShowingUpdate: Bool,
		forUpdate update: SUAppcastItem,
		state: SPUUserUpdateState
	) {
		if !state.userInitiated {
			pendingUpdateVersion = update.displayVersionString
		}
	}

	func standardUserDriverWillFinishUpdateSession() {
		pendingUpdateVersion = nil
	}
}
