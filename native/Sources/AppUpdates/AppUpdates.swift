import Foundation
import Observation

/// Where MenuSprite's self-update stands. When an update needs attention, the brand menu-bar icon
/// shows an accent dot, the Hub and main window show an unmistakable banner, and the app menu
/// switches to a direct install/restart action.
public enum AppUpdateState: Sendable, Equatable {
    /// Nothing newer is known.
    case idle
    /// A newer version was found and is waiting for the user (background downloads off, or quiet
    /// download could not complete).
    case available(version: String)
    /// A newer version is downloaded and verified: installs when MenuSprite quits, or immediately
    /// on "Restart to Update".
    case readyToInstall(version: String)

    public var needsAttention: Bool { self != .idle }

    public var isReadyToInstall: Bool {
        if case .readyToInstall = self { return true }
        return false
    }

    public var version: String? {
        switch self {
        case .idle: nil
        case let .available(version), let .readyToInstall(version): version
        }
    }
}

/// Cancels an update-state observation when released or explicitly cancelled.
public final class AppUpdateObservationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelHandler: (@Sendable () -> Void)?

    public init(_ onCancel: @escaping @Sendable () -> Void) {
        self.cancelHandler = onCancel
    }

    public func cancel() {
        lock.lock()
        let handler = cancelHandler
        cancelHandler = nil
        lock.unlock()
        handler?()
    }

    deinit {
        cancel()
    }
}

/// Abstraction over MenuSprite's self-updater. Only real interactive launches of the installed
/// `MenuSprite.app` bundle receive `SparkleAppUpdater`; headless modes, render harnesses, tests,
/// bare executables and `.build/` bundles receive `DisabledAppUpdater` so they never touch the
/// network or alter installed binaries.
@MainActor
public protocol AppUpdateControlling: AnyObject {
    /// Nil when updates work in this build; otherwise one plain sentence for the UI.
    var unavailableReason: String? { get }
    var state: AppUpdateState { get }
    /// Check automatically on Sparkle's schedule (hourly during beta).
    var automaticallyChecks: Bool { get set }
    /// Download a found update quietly and install it at the next quit.
    var automaticallyDownloads: Bool { get set }
    var lastCheck: Date? { get }
    /// False while a check or install is already under way, or when updates are unavailable.
    var canCheckNow: Bool { get }
    /// Human-readable current version string, e.g. `"v0.6.2 (23)"`.
    var currentVersionDescription: String { get }
    /// Trigger an interactive check for updates now.
    func checkNow()
    /// Restart into a downloaded update, or show the available update's release notes and Install.
    func installNow()
    /// Observe transitions of `state`.
    func observe(_ handler: @escaping @MainActor (AppUpdateState) -> Void) -> AppUpdateObservationToken
}

extension AppUpdateControlling {
    public var isAvailable: Bool { unavailableReason == nil }
}

/// Shared copy for the brand menu-bar icon, main menu, Hub popover, Hub Tools card, and One Window.
public enum AppUpdateCopy {
    public static let checkTitle = "Check for Updates…"

    public static func menuTitle(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case let .available(version): "Update to \(version) Available…"
        case let .readyToInstall(version): "Restart to Update to \(version)"
        }
    }

    public static func menuNote(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case .available: "See what's new and install"
        case .readyToInstall: "Downloaded. Installs when MenuSprite quits"
        }
    }

    public static func tooltipStatus(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case let .available(version): "MenuSprite — Update \(version) available"
        case let .readyToInstall(version): "MenuSprite — Update \(version) ready to install"
        }
    }

    public static func bannerTitle(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case let .available(version): "MenuSprite \(version) Available"
        case let .readyToInstall(version): "MenuSprite \(version) is ready"
        }
    }

    public static func bannerMessage(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case .available: "A newer version is ready to download and install."
        case .readyToInstall: "Downloaded and ready — installs when MenuSprite quits, or restart now."
        }
    }

    public static func actionTitle(for state: AppUpdateState) -> String? {
        switch state {
        case .idle: nil
        case .available: "Install Update"
        case .readyToInstall: "Restart to Update"
        }
    }

    public static func statusSummary(for state: AppUpdateState, unavailableReason: String?) -> String {
        if let unavailableReason { return unavailableReason }
        switch state {
        case .idle: return "Up to date"
        case let .available(version): return "Update \(version) available"
        case let .readyToInstall(version): return "Update \(version) ready — installs on quit"
        }
    }
}

/// Expected Sparkle `Info.plist` keys and version formatting helpers, shared by runtime validation
/// and unit tests.
public enum AppUpdateBundleKeys {
    public static let feedURL = "https://raw.githubusercontent.com/PrerakGada/menusprite-releases/main/appcast.xml"
    public static let scheduledCheckInterval = 3_600

    public struct VerificationError: Error, LocalizedError, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    public static func verify(_ info: [String: Any]) throws {
        guard info["SUFeedURL"] as? String == feedURL else {
            throw VerificationError("SUFeedURL is \(info["SUFeedURL"] ?? "missing"), expected \(feedURL)")
        }
        let key = info["SUPublicEDKey"] as? String ?? ""
        guard Data(base64Encoded: key)?.count == 32 else {
            throw VerificationError("SUPublicEDKey is not a 32-byte EdDSA key: \(key)")
        }
        guard info["SUEnableAutomaticChecks"] as? Bool == true else {
            throw VerificationError("SUEnableAutomaticChecks is not true")
        }
        guard info["SUAutomaticallyUpdate"] as? Bool == true else {
            throw VerificationError("SUAutomaticallyUpdate is not true")
        }
        guard info["SUAllowsAutomaticUpdates"] as? Bool == true else {
            throw VerificationError("SUAllowsAutomaticUpdates is not true")
        }
        guard info["SUScheduledCheckInterval"] as? Int == scheduledCheckInterval else {
            throw VerificationError("SUScheduledCheckInterval is \(info["SUScheduledCheckInterval"] ?? "missing"), expected \(scheduledCheckInterval)")
        }
        guard info["SUVerifyUpdateBeforeExtraction"] as? Bool == true else {
            throw VerificationError("SUVerifyUpdateBeforeExtraction is not true")
        }
        guard info["SUEnableSystemProfiling"] as? Bool != true else {
            throw VerificationError("SUEnableSystemProfiling must not be true")
        }
    }

    public static func versionDescription(from info: [String: Any]) -> String {
        let short = (info["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let build = (info["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (short.isEmpty, build.isEmpty) {
        case (false, false): return "v\(short) (\(build))"
        case (false, true): return "v\(short)"
        case (true, false): return "build \(build)"
        case (true, true): return "Development build"
        }
    }
}

/// Decides whether this launch is allowed to instantiate and start the real Sparkle updater.
public enum AppUpdateGating {
    public static let releaseChannelKey = "MenuSpriteReleaseChannel"
    public static let publicReleaseChannel = "public-preview"
    /// True ONLY for ordinary interactive launches of an installed `.app` bundle outside `.build/`
    /// and outside test/headless/render/validate/measure/diagnostic invocations.
    public static func usesRealUpdater(
        bundleURL: URL,
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        releaseChannel: String? = Bundle.main.object(forInfoDictionaryKey: releaseChannelKey) as? String
    ) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        // Only a public build (`build-native.sh --public-preview` writes the channel) updates itself. A personal
        // development build installed in ~/Applications would otherwise take the public build on its next quit,
        // trading its signing identity and local-only features for the public ones (seen 5 Dec, before 0.6.4).
        guard releaseChannel == publicReleaseChannel else { return false }
        let components = bundleURL.standardizedFileURL.pathComponents
        if components.contains(".build") { return false }
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil {
            return false
        }
        // Only plain launches (no `--` flags, or the `--background` relaunch flag) get live updates.
        // Every `--*-validate`, `--*-render`, `--*-measure`, `--data-dir`, `--agent-sandbox`,
        // `--helper-status`, `--limit-set`, `--render-*` mode is excluded automatically.
        return arguments.dropFirst().allSatisfy { !$0.hasPrefix("--") || $0 == "--background" }
    }
}

/// Safe no-op updater for tests, render harnesses, validation runs, bare executables and `.build/` bundles.
@MainActor
public final class DisabledAppUpdater: AppUpdateControlling {
    public static let shared = DisabledAppUpdater()
    public nonisolated static let defaultReason = "Updates are off in this build. Only the public download of MenuSprite checks for them."

    public let unavailableReason: String?
    public let currentVersionDescription: String

    public init(
        reason: String = DisabledAppUpdater.defaultReason,
        currentVersionDescription: String = AppUpdateBundleKeys.versionDescription(from: Bundle.main.infoDictionary ?? [:])
    ) {
        self.unavailableReason = reason
        self.currentVersionDescription = currentVersionDescription
    }

    public var state: AppUpdateState { .idle }
    public var automaticallyChecks: Bool { get { false } set {} }
    public var automaticallyDownloads: Bool { get { false } set {} }
    public var lastCheck: Date? { nil }
    public var canCheckNow: Bool { false }
    public func checkNow() {}
    public func installNow() {}
    public func observe(_ handler: @escaping @MainActor (AppUpdateState) -> Void) -> AppUpdateObservationToken {
        AppUpdateObservationToken {}
    }
}

/// Controllable updater for unit tests and off-screen UI renders; never touches the network.
@MainActor
public final class FakeAppUpdater: AppUpdateControlling {
    public var unavailableReason: String?
    public var state: AppUpdateState {
        didSet {
            if state != oldValue {
                for handler in handlers.values {
                    handler(state)
                }
            }
        }
    }
    public var automaticallyChecks: Bool
    public var automaticallyDownloads: Bool
    public var lastCheck: Date?
    public var canCheckNow: Bool
    public var currentVersionDescription: String
    public private(set) var checks = 0
    public private(set) var installs = 0
    private var handlers: [UUID: @MainActor (AppUpdateState) -> Void] = [:]

    public init(
        state: AppUpdateState = .idle,
        automaticallyChecks: Bool = true,
        automaticallyDownloads: Bool = true,
        lastCheck: Date? = nil,
        canCheckNow: Bool = true,
        unavailableReason: String? = nil,
        currentVersionDescription: String = "v0.6.2 (23)"
    ) {
        self.state = state
        self.automaticallyChecks = automaticallyChecks
        self.automaticallyDownloads = automaticallyDownloads
        self.lastCheck = lastCheck
        self.canCheckNow = unavailableReason == nil ? canCheckNow : false
        self.unavailableReason = unavailableReason
        self.currentVersionDescription = currentVersionDescription
    }

    public func checkNow() {
        guard isAvailable && canCheckNow else { return }
        checks += 1
    }

    public func installNow() {
        installs += 1
    }

    public func observe(_ handler: @escaping @MainActor (AppUpdateState) -> Void) -> AppUpdateObservationToken {
        let id = UUID()
        handlers[id] = handler
        return AppUpdateObservationToken { [weak self] in
            Task { @MainActor in
                self?.handlers.removeValue(forKey: id)
            }
        }
    }
}

/// Observable SwiftUI view model backed by any `AppUpdateControlling`.
@MainActor
@Observable
public final class AppUpdatesModel {
    @ObservationIgnored private let updater: any AppUpdateControlling
    @ObservationIgnored private var token: AppUpdateObservationToken?

    public private(set) var state: AppUpdateState
    public private(set) var automaticallyChecks: Bool
    public private(set) var automaticallyDownloads: Bool
    public private(set) var lastCheck: Date?
    public private(set) var canCheckNow: Bool

    public init(updater: any AppUpdateControlling) {
        self.updater = updater
        self.state = updater.state
        self.automaticallyChecks = updater.automaticallyChecks
        self.automaticallyDownloads = updater.automaticallyDownloads
        self.lastCheck = updater.lastCheck
        self.canCheckNow = updater.canCheckNow
        self.token = updater.observe { [weak self] _ in
            self?.refresh()
        }
    }

    public var unavailableReason: String? { updater.unavailableReason }
    public var isAvailable: Bool { updater.isAvailable }
    public var currentVersionDescription: String { updater.currentVersionDescription }

    public func refresh() {
        state = updater.state
        automaticallyChecks = updater.automaticallyChecks
        automaticallyDownloads = updater.automaticallyDownloads
        lastCheck = updater.lastCheck
        canCheckNow = updater.canCheckNow
    }

    public func setAutomaticallyChecks(_ enabled: Bool) {
        updater.automaticallyChecks = enabled
        refresh()
    }

    public func setAutomaticallyDownloads(_ enabled: Bool) {
        updater.automaticallyDownloads = enabled
        refresh()
    }

    public func checkNow() {
        updater.checkNow()
        refresh()
    }

    public func installNow() {
        updater.installNow()
        refresh()
    }

    public func lastCheckText(locale: Locale = .current) -> String {
        guard let lastCheck else { return "Not checked yet" }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.formattingContext = .middleOfSentence
        return "Last checked \(formatter.string(from: lastCheck))"
    }
}
