import AppKit
import Sparkle

/// Finds, checks and installs new versions with Sparkle. It only exists in a build with a
/// public update channel (release.sh); any other build keeps the manual check.
@MainActor
final class Updater: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    /// A version found in the background, waiting for you in Plano's menu.
    private(set) var waiting: String?
    /// Called when a check in the background finds a version.
    var onFound: (String) -> Void = { _ in }
    private var controller: SPUStandardUpdaterController?

    init?(bundle: Bundle = .main) {
        guard bundle.object(forInfoDictionaryKey: "SUFeedURL") is String else { return nil }
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    }

    /// Starts the daily check, unless you turned it off.
    func start() { controller?.startUpdater() }

    var checksDaily: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Looks now, or brings up the version already found.
    func check() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    // MARK: SPUStandardUserDriverDelegate

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Sparkle's window only comes up by itself right after Plano opens or when the Mac is
    /// idle. While you work it would open behind the other windows: Plano says it instead.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        waiting = update.displayVersionString
        onFound(update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { waiting = nil }

    func standardUserDriverWillFinishUpdateSession() { waiting = nil }
}
