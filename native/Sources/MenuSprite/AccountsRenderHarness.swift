import AIAccounts
import AppKit
import SwiftUI

/// The AI Accounts board drawn to PNG files from fixed sample accounts: no keychain is read, no
/// provider is asked and nothing appears on screen.
///
///     MenuSprite --accounts-render <dir> [--marks <native/Resources/ProviderMarks>]
@MainActor
enum AccountsRenderHarness {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--accounts-render"), arguments.indices.contains(index + 1) else { return }
        let directory = URL(fileURLWithPath: arguments[index + 1])
        if let marks = arguments.firstIndex(of: "--marks"), arguments.indices.contains(marks + 1) {
            ProviderMark.directory = URL(fileURLWithPath: arguments[marks + 1])
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scratch = directory.appendingPathComponent("scratch")
        let switcher = AccountSwitcher(paths: .sandbox(root: scratch, keychainPrefix: "render-"), keychain: InMemoryKeychain())
        let store = AccountsStore(switcher: switcher, usage: SampleUsage()) { _ in }
        store.presentSample(overview: sampleOverview(), usage: sampleUsage())
        Task { @MainActor in
            let size = NSSize(width: 440, height: 640)
            for (name, appearance, settings) in [("accounts-dark", NSAppearance.Name.darkAqua, false),
                                                 ("accounts-light", .aqua, false),
                                                 ("accounts-settings", .darkAqua, true)] {
                let board = AccountsBoard(store: store, close: {}, startsWithSettings: settings).frame(width: size.width, height: size.height)
                await SpriteStudioRenderHarness.snapshot(board, appearance: appearance, size: size,
                                                         to: directory.appendingPathComponent("\(name).png"))
            }
            try? FileManager.default.removeItem(at: scratch)
            print("rendered → \(directory.path)")
            exit(0)
        }
        NSApplication.shared.run()
    }

    private static func sampleOverview() -> AccountsOverview {
        var config = SwitcherConfig()
        config.accounts = [
            SwitcherAccount(email: "work@example.com", subscriptionType: "max", orgName: "", active: false, keychainAccount: "x", provider: .claude),
            SwitcherAccount(email: "me@example.com", subscriptionType: "max", orgName: "", active: true, keychainAccount: "x", provider: .claude),
            SwitcherAccount(email: "me@example.com", subscriptionType: "pro", orgName: "", active: true, keychainAccount: "x", provider: .codex)
        ]
        return AccountsOverview(config: config,
                                live: [.claude: LiveLogin(provider: .claude, email: "me@example.com", plan: "max", tokenFingerprint: "a"),
                                       .codex: LiveLogin(provider: .codex, email: "me@example.com", plan: "pro", tokenFingerprint: "b")],
                                savedCredentials: ["claude:work@example.com", "claude:me@example.com", "codex:me@example.com"],
                                antigravityInstalled: true)
    }

    private static func sampleUsage() -> [String: AccountsStore.UsageState] {
        let now = Date()
        func window(_ id: String, _ label: String, _ used: Double, days: Double) -> UsageWindow {
            UsageWindow(id: id, label: label, usedPercent: used, resetsAt: now.addingTimeInterval(days * 86_400), windowSeconds: 604_800)
        }
        let december = now.addingTimeInterval(23 * 86_400)
        let work = UsageSnapshot(provider: .claude, accountEmail: "work@example.com", plan: "Max 20x",
                                 windows: [window("weekly", "Weekly", 78, days: 2.8), window("fable", "Fable", 26, days: 2.8)],
                                 resetCredits: ResetCredits(available: 1, expiries: [december], grants: [
                                     ResetGrant(id: "full", label: "Full reset", left: 1, expiresAt: december, usableNow: false,
                                                unavailableReason: "Usable once you reach a limit")]),
                                 fetchedAt: now.addingTimeInterval(-95))
        let me = UsageSnapshot(provider: .claude, accountEmail: "me@example.com", plan: "Max 20x",
                               windows: [window("weekly", "Weekly", 21, days: 0.28), window("fable", "Fable", 21, days: 0.28)],
                               resetCredits: ResetCredits(available: 2, expiries: [december], grants: [
                                   ResetGrant(id: "full", label: "Full reset", left: 1, expiresAt: december, usableNow: true, unavailableReason: nil),
                                   ResetGrant(id: "fable", label: "Fable reset", left: 1, expiresAt: december, usableNow: true, unavailableReason: nil)]),
                               fetchedAt: now.addingTimeInterval(-95))
        let codex = UsageSnapshot(provider: .codex, accountEmail: "me@example.com", plan: "Pro 20x",
                                  windows: [window("weekly", "Weekly", 36, days: 2.6)],
                                  resetCredits: ResetCredits(available: 3, expiries: [now.addingTimeInterval(14 * 86_400)]),
                                  fetchedAt: now.addingTimeInterval(-95))
        let antigravity = UsageSnapshot(provider: .antigravity, accountEmail: nil, plan: nil,
                                        windows: [
                                            UsageWindow(id: "session", label: "Gemini 5h", usedPercent: 18,
                                                        resetsAt: now.addingTimeInterval(3.5 * 3600), windowSeconds: 18_000),
                                            window("weekly", "Gemini 7d", 42, days: 4.5)
                                        ],
                                        fetchedAt: now.addingTimeInterval(-45))
        return ["claude:work@example.com": .loaded(work), "claude:me@example.com": .loaded(me),
                "codex:me@example.com": .loaded(codex), "antigravity:Antigravity CLI": .loaded(antigravity)]
    }
}

private struct SampleUsage: UsageFetching {
    func activeUsage(_ provider: AIProvider, force: Bool) async -> Result<UsageSnapshot, UsageError> { .failure(.notLoggedIn) }
    func savedUsage(_ provider: AIProvider, email: String, force: Bool) async -> Result<UsageSnapshot, UsageError> { .failure(.notLoggedIn) }
    func invalidate(_ provider: AIProvider) async {}
}
