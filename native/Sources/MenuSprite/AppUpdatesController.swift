import AppKit
import AppUpdates
import Sparkle

/// Wraps Sparkle 2 behind `AppUpdateControlling`. Instantiated and started ONLY during ordinary
/// interactive launches of the installed `MenuSprite.app` bundle (see `AppUpdateGating`).
@MainActor
final class SparkleAppUpdater: NSObject, AppUpdateControlling {
    /// Count of updaters started in this process; validation runs assert this remains 0.
    private(set) static var startsMade = 0

    let unavailableReason: String? = nil
    let currentVersionDescription: String
    private(set) var state: AppUpdateState = .idle {
        didSet {
            if state != oldValue {
                for handler in handlers.values {
                    handler(state)
                }
            }
        }
    }

    /// Optional callback invoked right before Sparkle terminates the app to relaunch into the new bundle.
    var onWillRelaunch: (() -> Void)?

    private var controller: SPUStandardUpdaterController!
    private var immediateInstall: (() -> Void)?
    private var launchCheckTask: Task<Void, Never>?
    private var handlers: [UUID: @MainActor (AppUpdateState) -> Void] = [:]

    override init() {
        self.currentVersionDescription = AppUpdateBundleKeys.versionDescription(from: Bundle.main.infoDictionary ?? [:])
        super.init()
        self.controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: self
        )
    }

    /// Starts Sparkle's hourly scheduler and runs one quiet background check ~10 seconds after launch.
    func start() {
        Self.startsMade += 1
        do {
            try controller.updater.start()
            NSLog("MenuSprite: updater started; feed %@", controller.updater.feedURL?.absoluteString ?? "none")
            launchCheckTask?.cancel()
            launchCheckTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled,
                      let updater = self?.controller?.updater,
                      updater.automaticallyChecksForUpdates,
                      !updater.sessionInProgress else { return }
                updater.checkForUpdatesInBackground()
            }
        } catch {
            NSLog("MenuSprite: updater did not start: %@", String(describing: error))
        }
    }

    func stop() {
        launchCheckTask?.cancel()
        launchCheckTask = nil
    }

    private var updater: SPUUpdater { controller.updater }

    var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloads: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue }
    }

    var lastCheck: Date? { updater.lastUpdateCheckDate }
    var canCheckNow: Bool { updater.canCheckForUpdates }

    func checkNow() {
        // MenuSprite runs as an accessory menu-bar app: activate so Sparkle's window comes to the front.
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates()
    }

    func installNow() {
        if let install = immediateInstall {
            // Retain the handler without clearing: Sparkle 2.3+ allows re-invocation if termination is cancelled.
            NSLog("MenuSprite: installing downloaded update now")
            NSApp.activate(ignoringOtherApps: true)
            install()
        } else {
            // Found update not yet downloaded: show Sparkle's update sheet with release notes and Install.
            checkNow()
        }
    }

    func observe(_ handler: @escaping @MainActor (AppUpdateState) -> Void) -> AppUpdateObservationToken {
        let id = UUID()
        handlers[id] = handler
        return AppUpdateObservationToken { [weak self] in
            Task { @MainActor in
                self?.handlers.removeValue(forKey: id)
            }
        }
    }
}

extension SparkleAppUpdater: SPUUpdaterDelegate {
    /// Quiet background download finished: installs automatically on quit, and retains the immediate
    /// install block so "Restart to Update" buttons can install and relaunch right away.
    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        immediateInstall = immediateInstallHandler
        state = .readyToInstall(version: item.displayVersionString)
        NSLog("MenuSprite: update %@ downloaded; installs on quit", item.displayVersionString)
        return true
    }

    /// Sparkle is about to terminate MenuSprite to replace the bundle and relaunch.
    /// Logging cleanly and allowing `NSApp.terminate` to run `AppDelegate.applicationWillTerminate`
    /// ensures `powerStore.shutdown()` invalidates its XPC connection so `MenuSpritePowerHelper`
    /// hands control back and exits cleanly instead of holding the old bundle open.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        NSLog("MenuSprite: updater will relaunch application; running standard shutdown for MenuSpritePowerHelper handover")
        onWillRelaunch?()
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        NSLog("MenuSprite: update check stopped: %@", String(describing: error))
    }
}

extension SparkleAppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    /// Gentle reminders: scheduled background checks never steal focus with an unsolicited window;
    /// the brand status-item dot, Hub banner, One Window banner, and app menu carry the notice.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        // A downloaded update outranks an available one; manual checks already show Sparkle's window.
        guard !handleShowingUpdate, case .idle = self.state else { return }
        self.state = .available(version: update.displayVersionString)
    }

    func standardUserDriverWillFinishUpdateSession() {
        // Dismissed, skipped or failed: clear available dot until next check; keep readyToInstall.
        if case .available = state {
            state = .idle
        }
    }
}

/// Builds the appropriate updater for the current launch (real Sparkle vs safe disabled stand-in).
@MainActor
enum AppUpdatesFactory {
    static func makeUpdater(
        bundleURL: URL = Bundle.main.bundleURL,
        arguments: [String] = CommandLine.arguments
    ) -> (controller: any AppUpdateControlling, sparkle: SparkleAppUpdater?) {
        if AppUpdateGating.usesRealUpdater(bundleURL: bundleURL, arguments: arguments) {
            let sparkle = SparkleAppUpdater()
            return (sparkle, sparkle)
        }
        return (DisabledAppUpdater(), nil)
    }
}
