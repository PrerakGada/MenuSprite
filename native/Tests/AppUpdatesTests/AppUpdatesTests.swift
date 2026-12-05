import Foundation
import Testing
@testable import AppUpdates

@Suite("AppUpdates")
struct AppUpdatesTests {
    @Test("Real Info.plist carries valid Sparkle beta keys and EdDSA public key")
    func realInfoPlistPassesVerification() throws {
        // #filePath = .../native/Tests/AppUpdatesTests/AppUpdatesTests.swift
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // AppUpdatesTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // native
            .appendingPathComponent("Resources/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let info = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        try AppUpdateBundleKeys.verify(info)
        #expect(AppUpdateBundleKeys.versionDescription(from: info).hasPrefix("v"))
    }

    @Test("Bundle key verification rejects wrong feed, bad key, wrong interval, or profiling")
    func bundleKeyVerificationRejectsInvalidValues() {
        let valid: [String: Any] = [
            "SUFeedURL": AppUpdateBundleKeys.feedURL,
            "SUPublicEDKey": Data(repeating: 0x42, count: 32).base64EncodedString(),
            "SUEnableAutomaticChecks": true,
            "SUAutomaticallyUpdate": true,
            "SUAllowsAutomaticUpdates": true,
            "SUScheduledCheckInterval": 3600,
            "SUVerifyUpdateBeforeExtraction": true,
            "SUEnableSystemProfiling": false,
        ]
        #expect(throws: Never.self) { try AppUpdateBundleKeys.verify(valid) }

        var badFeed = valid
        badFeed["SUFeedURL"] = "https://example.com/appcast.xml"
        #expect(throws: AppUpdateBundleKeys.VerificationError.self) { try AppUpdateBundleKeys.verify(badFeed) }

        var badKey = valid
        badKey["SUPublicEDKey"] = "not-base64"
        #expect(throws: AppUpdateBundleKeys.VerificationError.self) { try AppUpdateBundleKeys.verify(badKey) }

        var badInterval = valid
        badInterval["SUScheduledCheckInterval"] = 86_400
        #expect(throws: AppUpdateBundleKeys.VerificationError.self) { try AppUpdateBundleKeys.verify(badInterval) }

        var profilingOn = valid
        profilingOn["SUEnableSystemProfiling"] = true
        #expect(throws: AppUpdateBundleKeys.VerificationError.self) { try AppUpdateBundleKeys.verify(profilingOn) }
    }

    @Test("AppUpdateState and AppUpdateCopy cover idle, available, and readyToInstall")
    func stateAndCopy() {
        let idle = AppUpdateState.idle
        #expect(!idle.needsAttention)
        #expect(!idle.isReadyToInstall)
        #expect(idle.version == nil)
        #expect(AppUpdateCopy.menuTitle(for: idle) == nil)
        #expect(AppUpdateCopy.bannerTitle(for: idle) == nil)
        #expect(AppUpdateCopy.actionTitle(for: idle) == nil)
        #expect(AppUpdateCopy.tooltipStatus(for: idle) == nil)
        #expect(AppUpdateCopy.statusSummary(for: idle, unavailableReason: nil) == "Up to date")

        let available = AppUpdateState.available(version: "0.6.3")
        #expect(available.needsAttention)
        #expect(!available.isReadyToInstall)
        #expect(available.version == "0.6.3")
        #expect(AppUpdateCopy.menuTitle(for: available) == "Update to 0.6.3 Available…")
        #expect(AppUpdateCopy.bannerTitle(for: available) == "MenuSprite 0.6.3 Available")
        #expect(AppUpdateCopy.actionTitle(for: available) == "Install Update")
        #expect(AppUpdateCopy.tooltipStatus(for: available) == "MenuSprite — Update 0.6.3 available")

        let ready = AppUpdateState.readyToInstall(version: "0.6.3")
        #expect(ready.needsAttention)
        #expect(ready.isReadyToInstall)
        #expect(ready.version == "0.6.3")
        #expect(AppUpdateCopy.menuTitle(for: ready) == "Restart to Update to 0.6.3")
        #expect(AppUpdateCopy.bannerTitle(for: ready) == "MenuSprite 0.6.3 is ready")
        #expect(AppUpdateCopy.actionTitle(for: ready) == "Restart to Update")
        #expect(AppUpdateCopy.tooltipStatus(for: ready) == "MenuSprite — Update 0.6.3 ready to install")
        #expect(AppUpdateCopy.statusSummary(for: ready, unavailableReason: nil) == "Update 0.6.3 ready — installs on quit")
        #expect(AppUpdateCopy.statusSummary(for: idle, unavailableReason: "Off") == "Off")
    }

    @Test("Gating permits only real installed app launches and blocks headless, dev, and test runs")
    func updaterGating() {
        let installedApp = URL(fileURLWithPath: "/Applications/MenuSprite.app")
        let userApp = URL(fileURLWithPath: "/Users/example/Applications/MenuSprite.app")
        let buildApp = URL(fileURLWithPath: "/Users/example/MenuSprite/native/.build/MenuSprite.app")
        let publicPreviewBuildApp = URL(fileURLWithPath: "/Users/example/MenuSprite/native/.build/public-preview/MenuSprite.app")
        let bareExecutable = URL(fileURLWithPath: "/Users/example/MenuSprite/native/.build/debug/MenuSprite")

        // Real launches allowed
        #expect(AppUpdateGating.usesRealUpdater(bundleURL: installedApp, arguments: ["MenuSprite"], environment: [:], releaseChannel: "public-preview"))
        #expect(AppUpdateGating.usesRealUpdater(bundleURL: userApp, arguments: ["MenuSprite", "--background"], environment: [:], releaseChannel: "public-preview"))
        #expect(AppUpdateGating.usesRealUpdater(bundleURL: installedApp, arguments: ["MenuSprite", "-psn_0_99123"], environment: [:], releaseChannel: "public-preview"))

        // Non-installed / build / bare executables blocked
        #expect(!AppUpdateGating.usesRealUpdater(bundleURL: buildApp, arguments: ["MenuSprite"], environment: [:], releaseChannel: "public-preview"))
        #expect(!AppUpdateGating.usesRealUpdater(bundleURL: publicPreviewBuildApp, arguments: ["MenuSprite"], environment: [:], releaseChannel: "public-preview"))
        #expect(!AppUpdateGating.usesRealUpdater(bundleURL: bareExecutable, arguments: ["MenuSprite"], environment: [:], releaseChannel: "public-preview"))

        // Test environment blocked
        #expect(!AppUpdateGating.usesRealUpdater(
            bundleURL: installedApp,
            arguments: ["MenuSprite"],
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            releaseChannel: "public-preview"
        ))

        // A personal development build (no public channel) never updates itself, even when installed.
        #expect(!AppUpdateGating.usesRealUpdater(bundleURL: installedApp, arguments: ["MenuSprite"], environment: [:], releaseChannel: nil))
        #expect(!AppUpdateGating.usesRealUpdater(bundleURL: installedApp, arguments: ["MenuSprite"], environment: [:], releaseChannel: "development"))

        // Every diagnostic / render / validate / measure / isolated mode blocked
        for flag in [
            "--validate", "--release-validate", "--hub-validate", "--monitor-measure",
            "--updates-render", "--feedback-render", "--newcomer-render", "--render-accounts",
            "--data-dir", "--agent-sandbox", "--helper-status", "--limit-set"
        ] {
            #expect(!AppUpdateGating.usesRealUpdater(
                bundleURL: installedApp,
                arguments: ["MenuSprite", flag, "/tmp/out"],
                environment: [:],
                releaseChannel: "public-preview"
            ), "Expected \(flag) to disable real Sparkle updater")
        }
    }

    @Test("DisabledAppUpdater is unavailable and never allows checks")
    @MainActor
    func disabledUpdater() {
        let updater = DisabledAppUpdater(currentVersionDescription: "v0.6.2 (23)")
        #expect(!updater.isAvailable)
        #expect(updater.unavailableReason == DisabledAppUpdater.defaultReason)
        #expect(!updater.canCheckNow)
        #expect(updater.state == .idle)
        #expect(updater.currentVersionDescription == "v0.6.2 (23)")
        updater.automaticallyChecks = true
        updater.automaticallyDownloads = true
        #expect(!updater.automaticallyChecks)
        #expect(!updater.automaticallyDownloads)
    }

    @Test("FakeAppUpdater and AppUpdatesModel propagate state changes and actions")
    @MainActor
    func fakeUpdaterAndModelObservation() async {
        let fake = FakeAppUpdater(state: .idle, currentVersionDescription: "v0.6.2 (23)")
        let model = AppUpdatesModel(updater: fake)

        #expect(model.isAvailable)
        #expect(model.state == .idle)
        #expect(model.lastCheckText() == "Not checked yet")

        var observedStates: [AppUpdateState] = []
        let token = fake.observe { observedStates.append($0) }

        fake.state = .available(version: "0.6.3")
        #expect(model.state == .available(version: "0.6.3"))
        #expect(observedStates == [.available(version: "0.6.3")])

        fake.state = .readyToInstall(version: "0.6.3")
        #expect(model.state == .readyToInstall(version: "0.6.3"))
        #expect(observedStates == [.available(version: "0.6.3"), .readyToInstall(version: "0.6.3")])

        token.cancel()
        await Task.yield()
        fake.state = .idle
        #expect(model.state == .idle)
        #expect(observedStates.count == 2)

        model.setAutomaticallyChecks(false)
        #expect(!fake.automaticallyChecks)
        #expect(!model.automaticallyChecks)

        model.setAutomaticallyDownloads(false)
        #expect(!fake.automaticallyDownloads)
        #expect(!model.automaticallyDownloads)

        model.checkNow()
        model.installNow()
        #expect(fake.checks == 1)
        #expect(fake.installs == 1)

        fake.lastCheck = Date(timeIntervalSince1970: 1_700_000_000)
        model.refresh()
        #expect(model.lastCheckText(locale: Locale(identifier: "en_US_POSIX")).hasPrefix("Last checked "))
    }

    @Test("Version description formatting handles missing fields cleanly")
    func versionDescriptionFormatting() {
        #expect(AppUpdateBundleKeys.versionDescription(from: [
            "CFBundleShortVersionString": "0.6.2",
            "CFBundleVersion": "23",
        ]) == "v0.6.2 (23)")
        #expect(AppUpdateBundleKeys.versionDescription(from: [
            "CFBundleShortVersionString": "0.6.2",
        ]) == "v0.6.2")
        #expect(AppUpdateBundleKeys.versionDescription(from: [
            "CFBundleVersion": "23",
        ]) == "build 23")
        #expect(AppUpdateBundleKeys.versionDescription(from: [:]) == "Development build")
    }
}
