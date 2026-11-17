import AIAccounts
import AppKit
import SwiftUI
import SystemMonitoring

/// Shows the AI Accounts board in the same borderless key panel style as the memory and energy boards.
/// The panel, its hosting view and the loaded usage are released when it closes.
@MainActor
final class AccountsPanelController: NSObject, NSWindowDelegate {
    private let store: AccountsStore
    private var panel: AccountsPanel?
    private weak var anchorWindow: NSWindow?
    private var eventMonitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    init(store: AccountsStore) {
        self.store = store
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle(anchor: NSRect?, anchorWindow: NSWindow?) {
        if isVisible { close() } else { show(anchor: anchor, anchorWindow: anchorWindow) }
    }

    func show(anchor: NSRect?, anchorWindow: NSWindow?) {
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        self.anchorWindow = anchorWindow
        let screen = anchorWindow?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 850)
        let anchor = anchor ?? NSRect(x: visible.maxX - 20, y: visible.maxY + 6, width: 1, height: 1)
        let width: CGFloat = 440
        // The compact board (17 Nov) fits three accounts in about 460 pt; more accounts scroll.
        let height = max(420, min(640, visible.height - 20))
        let origin = NSPoint(x: min(max(anchor.midX - width / 2, visible.minX + 8), visible.maxX - width - 8),
                             y: max(visible.minY + 8, anchor.minY - height - 6))
        let panel = AccountsPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "MenuSprite — AI Accounts"
        panel.isOpaque = true
        panel.backgroundColor = .windowBackgroundColor
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.dismiss = { [weak self] in self?.close() }
        panel.reload = { [weak self] in self?.store.reload(force: true) }
        panel.delegate = self
        let hosting = NSHostingController(rootView: AccountsBoard(store: store, close: { [weak self] in self?.close() }))
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        panel.setContentSize(NSSize(width: width, height: height))
        self.panel = panel
        store.opened()
        panel.makeKeyAndOrderFront(nil)
        installDismissal()
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors = []
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        store.closed()
        panel?.contentViewController = nil
        panel?.delegate = nil
        panel?.dismiss = nil
        panel?.reload = nil
        panel = nil
    }

    /// Closes on outside clicks, app switches, sleep and Space changes, like the other boards. Clicks on
    /// the sprite that opened the board are left to its button, which toggles the board.
    private func installDismissal() {
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !PanelInteraction.holdsBoards, !PanelAnchor.pointerIsOver(self.anchorWindow) else { return }
                self.close()
            }
        }) { eventMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard !PanelInteraction.holdsBoards else { return }
                if let self, event.window !== self.panel, event.window !== self.anchorWindow,
                   !PanelAnchor.pointerIsOver(self.anchorWindow) { self.close() }
            }
            return event
        }) { eventMonitors.append(local) }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    guard !PanelInteraction.holdsBoards else { return }
                    if let activatedPID {
                        if activatedPID == ProcessInfo.processInfo.processIdentifier { return }
                        if NSWorkspace.shared.frontmostApplication?.processIdentifier != activatedPID { return }
                    }
                    self?.close()
                }
            })
        }
    }
}

@MainActor
final class AccountsPanel: NSPanel {
    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var reload: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
    /// A borderless panel in a menu-bar app has no menu to carry ⌘R, so the panel answers it itself.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.isReloadShortcut, let reload { reload(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// A menu-bar panel is toggled by the status item that opened it. Outside-click dismissal must leave a
/// click on that item alone: otherwise the mouse-down closes the panel and the item's action, arriving
/// after it, finds the panel closed and opens it again — a second click could never close it.
enum PanelAnchor {
    static func pointerIsOver(_ itemWindow: NSWindow?) -> Bool {
        guard let itemWindow, itemWindow.isVisible else { return false }
        return itemWindow.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }
}

extension NSEvent {
    /// ⌘R with no other modifier.
    var isReloadShortcut: Bool {
        type == .keyDown && modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command
            && charactersIgnoringModifiers?.lowercased() == "r"
    }
}

extension SpriteConfiguration {
    /// Sprites built only from AI usage readings open the accounts board instead of the generic board.
    var opensAccountsBoard: Bool { !metricIDs.isEmpty && metricIDs.allSatisfy { $0.hasPrefix("ai.") } }
}

/// The AI Accounts board, kept to what is read at a glance (Prerak, 17 Nov: "very simply, the account
/// name and the weekly and fable bars"): each account with its limit bars and the resets it holds.
/// Settings — reload interval, auto-switch, adding and removing accounts, spend estimates — sit
/// behind the gear, closed by default.
struct AccountsBoard: View {
    @ObservedObject var store: AccountsStore
    let close: () -> Void
    /// Inside the hub the surrounding panel already supplies a title, refresh and close, so the
    /// board drops its own header rather than showing a second one.
    var embedded = false
    @State private var showsSettings: Bool

    init(store: AccountsStore, close: @escaping () -> Void, embedded: Bool = false, startsWithSettings: Bool = false) {
        self.store = store; self.close = close; self.embedded = embedded
        _showsSettings = State(initialValue: startsWithSettings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !embedded {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.circle").font(.system(size: 14))
                        .foregroundStyle(Color(red: 0.72, green: 0.63, blue: 0.95))
                    Text("AI Accounts").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button { store.reload(force: true) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }
                        .buttonStyle(.borderless).help("Refresh usage (⌘R)").accessibilityLabel("Refresh usage")
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 12)) }
                        .buttonStyle(.borderless).help("Close").accessibilityLabel("Close AI Accounts")
                }
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
            }
            StatusStrip(store: store, showsSettings: $showsSettings)
                .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if showsSettings {
                        SettingsBlock(store: store)
                    }
                    if let message = store.message {
                        MessageBanner(text: message) { store.message = nil }
                    }
                    ForEach(store.overview.problems, id: \.self) { problem in
                        Text(problem).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(AIProvider.allCases) { provider in
                        ProviderSection(store: store, provider: provider, editing: showsSettings)
                    }
                }
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// One quiet line: how old the figures are, when the board asks again, and the gear.
/// The countdown redraws once a second only while the board is on screen.
private struct StatusStrip: View {
    @ObservedObject var store: AccountsStore
    @Binding var showsSettings: Bool

    var body: some View {
        HStack(spacing: 6) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6) {
                    if store.isLoadingUsage {
                        ProgressView().controlSize(.mini)
                        Text("Reloading…")
                    } else {
                        Text(updatedText(now: context.date))
                        if let next = store.nextReloadAt {
                            Text("· next in \(Self.countdown(next.timeIntervalSince(context.date)))")
                        }
                    }
                }
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button { showsSettings.toggle() } label: {
                Image(systemName: showsSettings ? "gearshape.fill" : "gearshape").font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help(showsSettings ? "Hide settings" : "Reload interval, auto-switch, add or remove accounts")
            .accessibilityLabel(showsSettings ? "Hide settings" : "Show settings")
        }
        .accessibilityIdentifier("ai-reload-strip")
    }

    private func updatedText(now: Date) -> String {
        guard let updated = store.dataUpdatedAt else { return store.lastReloadAt == nil ? "Not loaded yet" : "No usage figures" }
        let seconds = max(0, Int(now.timeIntervalSince(updated)))
        let age = seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m" : "\(seconds / 3600)h \((seconds % 3600) / 60)m"
        return "Updated \(age) ago"
    }

    static func countdown(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.up)))
        if seconds >= 3600 { return String(format: "%dh %02dm", seconds / 3600, (seconds % 3600) / 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Everything that is set once rather than read: shown only while the gear is on.
private struct SettingsBlock: View {
    @ObservedObject var store: AccountsStore

    var body: some View {
        let overview = store.overview
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Reload").font(.system(size: 12)).foregroundStyle(.secondary)
                Picker("Reload", selection: Binding(get: { store.refreshInterval }, set: { store.setRefreshInterval($0) })) {
                    ForEach(UsageRefreshInterval.choices, id: \.self) { seconds in
                        Text(seconds == UsageRefreshInterval.auto ? "Auto" : "\(Int(seconds / 60))m").tag(seconds)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                .help("Auto asks every 2 minutes while you are using AI, backs off towards an hour when nothing changes, and asks every minute when the 5-hour session is nearly full. ⌘R starts it again from 2 minutes. The menu-bar readings follow the same choice.")
            }
            ForEach(AIProvider.allCases) { provider in
                HStack(spacing: 8) {
                    ProviderMark(provider: provider, size: 13)
                    Text(provider.title).font(.system(size: 12, weight: .medium)).frame(width: 46, alignment: .leading)
                    if store.signingIn.contains(provider) {
                        ProgressView().controlSize(.mini)
                        Button("Cancel sign-in") { store.cancelSignIn(provider) }.controlSize(.small)
                    } else {
                        Button("Add account…") { store.addAccount(provider) }
                            .controlSize(.small)
                            .disabled(store.busy.contains(provider) || (provider == .codex && overview.codexUsesKeyring))
                            .help("Saves the current login, then opens the \(provider.title) sign-in in Terminal")
                    }
                    Spacer()
                    Toggle("Auto-switch", isOn: Binding(get: { overview.config.isAutoSwitchEnabled(provider) },
                                                        set: { store.setAutoSwitch(provider, enabled: $0) }))
                        .toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
                        .help("Switch to another saved account just before session or weekly usage reaches \(Int(overview.config.autoSwitchThreshold))% (at \(Int(AutoSwitchPolicy.switchPoint(overview.config.autoSwitchThreshold)))%), or as soon as a Claude Code session is refused for the limit. Shared with Claude Switcher.")
                }
            }
            settingToggle("Continue stopped Claude sessions after a switch", isOn: store.resumeAfterSwitch, set: store.setResumeAfterSwitch)
                .help("After the Claude login changes, types a continue line into each Claude Code session in iTerm2 that stopped at a usage limit, so it does not wait for the reset.")
            settingToggle("Estimate spend from session logs (for sprites)", isOn: SpendPreference.isEnabled, set: store.setSpendEstimates)
                .help("Prices the work in your own session logs at published API rates for the estimated-spend readings. The first pass reads every log on this Mac — minutes of work.")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    }

    private func settingToggle(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12))
            Spacer()
            Toggle(title, isOn: Binding(get: { isOn }, set: set)).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }
}

private struct ProviderSection: View {
    @ObservedObject var store: AccountsStore
    let provider: AIProvider
    let editing: Bool
    @State private var confirmingRemoval: String?

    var body: some View {
        let overview = store.overview
        let rows = store.rows(provider)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProviderMark(provider: provider, size: 16)
                Text(provider.title).font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            if provider == .codex && overview.codexUsesKeyring {
                Text(SwitchingError.codexKeyringMode.localizedDescription)
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if overview.live[provider] != nil && !overview.isLiveLoginSaved(provider) {
                HStack(spacing: 8) {
                    Text(overview.liveEmail(provider).map { "\($0) isn't saved yet." } ?? "This login doesn't name its account yet.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Save") { store.saveCurrentLogin(provider) }
                        .controlSize(.small).buttonStyle(.borderedProminent)
                        .disabled(store.busy.contains(provider) || overview.liveEmail(provider) == nil)
                        .help("Save this login so you can switch back to it without signing in again")
                }
            }
            if rows.isEmpty {
                Text("No \(provider.title) accounts saved yet.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                AccountRowView(store: store, row: row, editing: editing, confirmingRemoval: $confirmingRemoval)
            }
            if overview.config.isAutoSwitchEnabled(provider) && store.claudeSwitcherRunning {
                Text("Claude Switcher is running — it handles auto-switch.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach([store.autoSwitchStatus[provider], provider == .claude ? store.resumeStatus : nil].compactMap { $0 }, id: \.self) { status in
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct AccountRowView: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    let editing: Bool
    @Binding var confirmingRemoval: String?

    var body: some View {
        let state = store.usage[row.id]
        let busy = store.busy.contains(row.provider) || store.signingIn.contains(row.provider)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: row.isLive ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
                    .foregroundStyle(row.isLive ? Color.green : Color.secondary)
                    .help(row.isLive ? "\(row.provider.title) is signed in to this account" : "Saved account")
                Text(row.email).font(.system(size: 13, weight: row.isLive ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.middle)
                Text(planText(state)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
                Spacer(minLength: 6)
                if editing && row.isSaved && confirmingRemoval != row.id {
                    Button("Remove…") { confirmingRemoval = row.id }
                        .buttonStyle(.borderless).font(.system(size: 11))
                        .disabled(row.isLive || busy)
                        .help(row.isLive ? "Switch to another account before removing this one" : "Delete this saved login from MenuSprite and Claude Switcher")
                }
                if !row.isLive {
                    Button("Switch") { store.switchAccount(row.provider, to: row.email) }
                        .controlSize(.small)
                        .disabled(busy || !row.hasCredential)
                        .help(row.hasCredential
                              ? "Sign \(row.provider.title) in to \(row.email). " + (row.provider == .claude
                                  ? "Running Claude Code sessions follow within about 30 seconds."
                                  : "Running Codex sessions keep their account — start a new session.")
                              : "No saved login for this account — use Add account… under the gear")
                }
            }
            .frame(minHeight: 20)
            if confirmingRemoval == row.id {
                HStack(spacing: 8) {
                    Text("Remove this saved login?").font(.system(size: 12))
                    Spacer()
                    Button("Cancel") { confirmingRemoval = nil }.controlSize(.small)
                    Button("Remove", role: .destructive) {
                        confirmingRemoval = nil
                        store.remove(row.provider, email: row.email)
                    }.controlSize(.small)
                }
            }
            switch state {
            case .loaded(let snapshot)?:
                // Every window the provider reports, including model-scoped ones MenuSprite never expected.
                ForEach(snapshot.windows) { window in
                    UsageBar(label: window.label, window: window)
                }
                if let resets = snapshot.resetCredits {
                    ResetLines(store: store, row: row, resets: resets)
                }
                if let notice = snapshot.notice {
                    Text(notice).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            case .failed(let text)?:
                Text(text).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case .loading?:
                Text("Loading usage…").font(.system(size: 11)).foregroundStyle(.secondary)
            case nil:
                if !row.hasCredential && !row.isLive {
                    Text("No saved login for this account.").font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.separator.opacity(0.4)))
    }

    private func planText(_ state: AccountsStore.UsageState?) -> String {
        if case .loaded(let snapshot)? = state, let plan = snapshot.plan { return plan }
        if !row.isSaved { return "not saved" }
        return row.plan.isEmpty ? "" : row.plan.capitalized
    }
}

/// The resets an account holds, each with a Use button. Claude lists each grant it holds (a full
/// reset, a model's weekly reset); Codex's credits are interchangeable and spent oldest first. Nothing
/// is shown when the account holds none.
private struct ResetLines: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    let resets: ResetCredits

    var body: some View {
        if !resets.grants.isEmpty {
            ForEach(resets.grants) { grant in
                line(title: (grant.label.isEmpty ? "Reset" : grant.label) + " · \(grant.left) left",
                     detail: grant.usableNow ? grant.expiresAt.map { "use by \(Self.day($0))" } : grant.unavailableReason,
                     detailIsWarning: !grant.usableNow,
                     help: grant.expiresAt.map { "Expires \($0.formatted(date: .abbreviated, time: .shortened))" },
                     enabled: grant.usableNow, grantID: grant.id)
            }
        } else if row.provider == .codex && resets.available > 0 {
            line(title: resets.available == 1 ? "1 reset" : "\(resets.available) resets",
                 detail: resets.expiries.first.map { "next expires \(Self.day($0))" },
                 detailIsWarning: false,
                 help: resets.expiries.first.map { "Next expires \($0.formatted(date: .abbreviated, time: .shortened)). Each one clears a Codex limit." },
                 enabled: true, grantID: nil)
        }
    }

    private func line(title: String, detail: String?, detailIsWarning: Bool, help: String?, enabled: Bool, grantID: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.counterclockwise.circle.fill").font(.system(size: 12))
                .foregroundStyle(Color(red: 0.55, green: 0.62, blue: 1.0))
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let detail {
                Text(detail).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(detailIsWarning ? Color.orange : Color.secondary)
            }
            Spacer(minLength: 6)
            UseResetButton(store: store, row: row, grantID: grantID, enabled: enabled)
        }
        .frame(height: 22)
        .help(help ?? "")
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
}

/// Spending a reset cannot be undone, so it takes two clicks on the same button: the first arms it
/// for five seconds, the second spends one. A second click within half a second is taken as an
/// impatient double-click and ignored.
private struct UseResetButton: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    let grantID: String?
    let enabled: Bool
    @State private var armedAt: Date?

    var body: some View {
        if store.resetting.contains(row.id) {
            ProgressView().controlSize(.mini).frame(width: 52)
        } else {
            Button {
                if let armedAt {
                    guard Date().timeIntervalSince(armedAt) >= 0.5 else { return }
                    self.armedAt = nil
                    store.useReset(row, grantID: grantID)
                } else {
                    let now = Date()
                    armedAt = now
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(5))
                        if armedAt == now { armedAt = nil }
                    }
                }
            } label: {
                Text(armedAt == nil ? "Use" : "Use now?").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .foregroundStyle(armedAt == nil ? Color.primary : Color.white)
                    .background(armedAt == nil ? Color.secondary.opacity(0.18) : Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!enabled || store.busy.contains(row.provider))
            .opacity(enabled ? 1 : 0.4)
            .help(armedAt == nil ? "Use one reset on \(row.email) — click twice" : "Click again to use one reset now")
            .accessibilityLabel(armedAt == nil ? "Use a reset" : "Confirm using a reset")
        }
    }
}

/// The official Claude and Codex marks, so each section is recognised before it is read. Loaded once
/// from the app bundle; a plain symbol stands in when the bundle has none (tests, `swift run`).
struct ProviderMark: View {
    let provider: AIProvider
    var size: CGFloat = 16

    var body: some View {
        if let image = Self.image(provider) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).accessibilityLabel(provider.title)
        } else {
            Image(systemName: provider == .claude ? "asterisk" : "chevron.left.forwardslash.chevron.right")
                .font(.system(size: size * 0.75, weight: .bold)).frame(width: size, height: size)
                .foregroundStyle(provider == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color(red: 0.45, green: 0.5, blue: 1.0))
        }
    }

    @MainActor private static var cache: [AIProvider: NSImage?] = [:]
    /// Off-screen renders from an unbundled build point this at `native/Resources/ProviderMarks`.
    @MainActor static var directory: URL?

    @MainActor static func image(_ provider: AIProvider) -> NSImage? {
        if let cached = cache[provider] { return cached }
        let file = provider == .claude ? ("claude", "svg") : ("codex", "png")
        let url = directory.map { $0.appendingPathComponent("\(file.0).\(file.1)") }
            ?? Bundle.main.url(forResource: file.0, withExtension: file.1, subdirectory: "ProviderMarks")
        let image = url.flatMap(NSImage.init(contentsOf:))
        cache[provider] = image
        return image
    }
}

/// One limit window on one line: name, bar, time to reset, and the percentage large enough to read at a glance.
private struct UsageBar: View {
    let label: String
    let window: UsageWindow?

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 70, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(tint).frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 6)
            Text(resetText).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 52, alignment: .trailing)
            Text(window.map { "\(Int($0.usedPercent.rounded()))%" } ?? "—")
                .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(window == nil ? Color.secondary : Color.primary)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 19)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(window.map { "\(Int($0.usedPercent.rounded())) percent used" } ?? "not reported"). Resets in \(resetText)")
        .help(resetText.isEmpty ? label : "\(label) resets in \(resetText)")
    }

    private var fraction: CGFloat { CGFloat(min(1, max(0, (window?.usedPercent ?? 0) / 100))) }

    private var tint: Color {
        let percent = window?.usedPercent ?? 0
        if percent >= 90 { return .red }
        if percent >= 70 { return .orange }
        return Color(red: 0.47, green: 0.87, blue: 0.74)
    }

    private var resetText: String {
        guard let date = window?.resetsAt else { return "" }
        let minutes = Int(date.timeIntervalSinceNow / 60)
        if minutes <= 0 { return "now" }
        if minutes >= 1440 { return "\(minutes / 1440)d \((minutes % 1440) / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

private struct MessageBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).accessibilityLabel("Dismiss message")
        }
        .padding(9)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
