import AIAccounts
import AppKit
import SwiftUI

/// Full-window AI Accounts page: Claude, Codex and Antigravity live usage cards, account switching,
/// banked reset credits, and directly visible automation & reload settings (no hidden popover gear).
struct AIAccountsPageView: View {
    @ObservedObject var store: AccountsStore

    init(store: AccountsStore) {
        self.store = store
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeader
            Divider()
            GeometryReader { proxy in
                let wide = proxy.size.width >= 820
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let message = store.message {
                            noticeBanner(text: message) { store.message = nil }
                        }
                        ForEach(store.overview.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if wide {
                            HStack(alignment: .top, spacing: 20) {
                                providersColumn
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                settingsColumn
                                    .frame(width: 300, alignment: .topLeading)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 18) {
                                providersColumn
                                settingsColumn
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 1120, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("ai-accounts-page")
    }

    // MARK: Header

    private var statusHeader: some View {
        HStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6) {
                    if store.isLoadingUsage {
                        ProgressView().controlSize(.mini)
                        Text("Reloading usage…")
                    } else {
                        Circle()
                            .fill(store.dataUpdatedAt != nil ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(updatedText(now: context.date))
                        if let next = store.nextReloadAt {
                            Text("· next check in \(Self.countdown(next.timeIntervalSince(context.date)))")
                        }
                    }
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { store.reload(force: true) } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.isLoadingUsage)
            .accessibilityIdentifier("ai-page-refresh")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Providers Column

    private var providersColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(AIProvider.allCases) { provider in
                AIProviderCard(store: store, provider: provider)
            }
        }
    }

    // MARK: Settings Column

    private var settingsColumn: some View {
        let overview = store.overview
        return VStack(alignment: .leading, spacing: 14) {
            sectionCard(title: "Refresh Cadence", symbol: "clock.arrow.circlepath") {
                Picker("Reload interval", selection: Binding(get: { store.refreshInterval }, set: { store.setRefreshInterval($0) })) {
                    ForEach(UsageRefreshInterval.choices, id: \.self) { seconds in
                        Text(seconds == UsageRefreshInterval.auto ? "Auto" : "\(Int(seconds / 60))m").tag(seconds)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityIdentifier("ai-page-reload-picker")
                Text("Auto checks every 2 minutes during active AI use, backs off toward an hour when idle, and checks every minute near the 5-hour cap. Menu-bar sprites follow this setting.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            sectionCard(title: "Auto-Switch & Sessions", symbol: "arrow.triangle.2.circlepath") {
                ForEach(AIProvider.switchable) { provider in
                    HStack(spacing: 8) {
                        ProviderMark(provider: provider, size: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(provider.title) auto-switch").font(.system(size: 12.5, weight: .medium))
                            Text("Switches near \(Int(AutoSwitchPolicy.switchPoint(overview.config.autoSwitchThreshold)))% usage")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        Toggle("", isOn: Binding(
                            get: { overview.config.isAutoSwitchEnabled(provider) },
                            set: { store.setAutoSwitch(provider, enabled: $0) }
                        ))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .accessibilityLabel("Auto-switch \(provider.title)")
                    }
                    if provider != AIProvider.switchable.last { Divider() }
                }

                Divider()

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Resume stopped Claude sessions").font(.system(size: 12.5, weight: .medium))
                        Text("After switching Claude accounts, types a continue line into iTerm2 sessions paused at a usage limit.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(get: { store.resumeAfterSwitch }, set: { store.setResumeAfterSwitch($0) }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .accessibilityLabel("Continue stopped Claude sessions after a switch")
                }
            }

            sectionCard(title: "Estimated Spend", symbol: "dollarsign.circle") {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Estimate spend from session logs").font(.system(size: 12.5, weight: .medium))
                        Text("Prices local CLI session logs at published API rates for spend sprites. First scan reads all logs on this Mac.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(get: { SpendPreference.isEnabled }, set: { store.setSpendEstimates($0) }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .accessibilityLabel("Estimate spend from session logs")
                }
            }
        }
    }

    // MARK: Helpers

    private func sectionCard<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.separator.opacity(0.35)))
    }

    private func noticeBanner(text: String, dismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
            Text(text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).accessibilityLabel("Dismiss message")
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.22)))
    }

    private func updatedText(now: Date) -> String {
        guard let updated = store.dataUpdatedAt else { return store.lastReloadAt == nil ? "Not loaded yet" : "No usage figures" }
        let seconds = max(0, Int(now.timeIntervalSince(updated)))
        let age = seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m" : "\(seconds / 3600)h \((seconds % 3600) / 60)m"
        return "Updated \(age) ago"
    }

    private static func countdown(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.up)))
        if seconds >= 3600 { return String(format: "%dh %02dm", seconds / 3600, (seconds % 3600) / 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Provider Card

private struct AIProviderCard: View {
    @ObservedObject var store: AccountsStore
    let provider: AIProvider
    @State private var confirmingRemoval: String?

    var body: some View {
        let overview = store.overview
        let rows = store.rows(provider)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProviderMark(provider: provider, size: 18)
                Text(provider.title).font(.system(size: 15, weight: .semibold))
                if !provider.supportsAccountSwitching {
                    Text("Read-only").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Spacer(minLength: 8)
                if provider.supportsAccountSwitching {
                    if store.signingIn.contains(provider) {
                        ProgressView().controlSize(.small)
                        Button("Cancel sign-in") { store.cancelSignIn(provider) }.controlSize(.small)
                    } else {
                        Button { store.addAccount(provider) } label: {
                            Label("Add Account…", systemImage: "plus")
                        }
                        .controlSize(.small)
                        .disabled(store.busy.contains(provider) || (provider == .codex && overview.codexUsesKeyring))
                        .help("Saves the current login, then opens \(provider.title) sign-in in Terminal")
                    }
                }
            }

            if provider == .codex && overview.codexUsesKeyring {
                Text(SwitchingError.codexKeyringMode.localizedDescription)
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            if provider.supportsAccountSwitching && overview.live[provider] != nil && !overview.isLiveLoginSaved(provider) {
                HStack(spacing: 8) {
                    Text(overview.liveEmail(provider).map { "\($0) isn't saved yet." } ?? "This login doesn't name its account yet.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Save Login") { store.saveCurrentLogin(provider) }
                        .controlSize(.small).buttonStyle(.borderedProminent)
                        .disabled(store.busy.contains(provider) || overview.liveEmail(provider) == nil)
                }
                .padding(9)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if rows.isEmpty {
                Text(provider == .antigravity
                     ? "Antigravity CLI (agy) was not found on this Mac."
                     : "No \(provider.title) accounts saved yet. Sign in with the CLI or click Add Account…")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in
                        AIAccountCardRow(store: store, row: row, confirmingRemoval: $confirmingRemoval)
                    }
                }
            }

            if SpendPreference.isEnabled, let spend = store.spend[provider] {
                HStack(spacing: 12) {
                    Image(systemName: "chart.bar").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(String(format: "Est. API spend: $%.2f today · $%.2f (7d) · $%.2f (30d)%@",
                                spend.today, spend.last7Days, spend.last30Days, spend.partial ? " · scanning…" : ""))
                        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }

            if overview.config.isAutoSwitchEnabled(provider) && store.claudeSwitcherRunning {
                Text("Claude Switcher is running — it handles auto-switch.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach([store.autoSwitchStatus[provider], provider == .claude ? store.resumeStatus : nil].compactMap { $0 }, id: \.self) { status in
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.separator.opacity(0.35)))
    }
}

private struct AIAccountCardRow: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    @Binding var confirmingRemoval: String?

    var body: some View {
        let state = store.usage[row.id]
        let busy = store.busy.contains(row.provider) || store.signingIn.contains(row.provider)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: row.isLive ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(row.isLive ? Color.green : Color.secondary)
                Text(displayTitle(state))
                    .font(.system(size: 13.5, weight: row.isLive ? .semibold : .medium))
                    .lineLimit(1).truncationMode(.middle)
                let plan = planText(state)
                if !plan.isEmpty {
                    Text(plan).font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
                Spacer(minLength: 8)
                if row.provider.supportsAccountSwitching && row.isSaved && !row.isLive && confirmingRemoval != row.id {
                    Button("Remove…") { confirmingRemoval = row.id }
                        .buttonStyle(.borderless).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .disabled(busy)
                }
                if row.provider.supportsAccountSwitching && !row.isLive {
                    Button("Switch") { store.switchAccount(row.provider, to: row.email) }
                        .controlSize(.small)
                        .disabled(busy || !row.hasCredential)
                }
            }

            if confirmingRemoval == row.id {
                HStack(spacing: 8) {
                    Text("Remove this saved login from MenuSprite and Claude Switcher?").font(.system(size: 12))
                    Spacer()
                    Button("Cancel") { confirmingRemoval = nil }.controlSize(.small)
                    Button("Remove", role: .destructive) {
                        confirmingRemoval = nil
                        store.remove(row.provider, email: row.email)
                    }.controlSize(.small)
                }
                .padding(.vertical, 2)
            }

            switch state {
            case .loaded(let snapshot)?:
                ForEach(snapshot.windows) { window in
                    AIUsageWindowBar(label: window.label, window: window)
                }
                if let resets = snapshot.resetCredits {
                    AIResetCreditsList(store: store, row: row, resets: resets)
                }
                if let notice = snapshot.notice {
                    Text(notice).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            case .failed(let text)?:
                Text(text).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case .loading?:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading usage…").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            case nil:
                if !row.hasCredential && !row.isLive {
                    Text("No saved login for this account. Use Add Account… above.").font(.system(size: 11.5)).foregroundStyle(.orange)
                }
            }
        }
        .padding(11)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(row.isLive ? Color.green.opacity(0.30) : Color.primary.opacity(0.08)))
    }

    private func displayTitle(_ state: AccountsStore.UsageState?) -> String {
        if case .loaded(let snapshot)? = state, let email = snapshot.accountEmail, !email.isEmpty { return email }
        return row.email
    }

    private func planText(_ state: AccountsStore.UsageState?) -> String {
        if case .loaded(let snapshot)? = state, let plan = snapshot.plan { return plan }
        if !row.provider.supportsAccountSwitching { return "" }
        if !row.isSaved { return "Not saved" }
        return row.plan.isEmpty ? "" : row.plan.capitalized
    }
}

private struct AIUsageWindowBar: View {
    let label: String
    let window: UsageWindow

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: 88, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(tint).frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 7)
            Text(resetText)
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 60, alignment: .trailing)
            Text("\(Int(window.usedPercent.rounded()))%")
                .font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 20)
    }

    private var fraction: CGFloat { CGFloat(min(1, max(0, window.usedPercent / 100))) }

    private var tint: Color {
        if window.usedPercent >= 90 { return .red }
        if window.usedPercent >= 70 { return .orange }
        return Color(red: 0.47, green: 0.87, blue: 0.74)
    }

    private var resetText: String {
        guard let date = window.resetsAt else { return "" }
        let minutes = Int(date.timeIntervalSinceNow / 60)
        if minutes <= 0 { return "now" }
        if minutes >= 1440 { return "\(minutes / 1440)d \((minutes % 1440) / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

private struct AIResetCreditsList: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    let resets: ResetCredits

    var body: some View {
        if !resets.grants.isEmpty {
            ForEach(resets.grants) { grant in
                resetRow(title: (grant.label.isEmpty ? "Reset" : grant.label) + " · \(grant.left) left",
                         detail: grant.usableNow ? grant.expiresAt.map { "use by \($0.formatted(.dateTime.day().month(.abbreviated)))" } : grant.unavailableReason,
                         warning: !grant.usableNow, enabled: grant.usableNow, grantID: grant.id)
            }
        } else if row.provider == .codex && resets.available > 0 {
            resetRow(title: resets.available == 1 ? "1 reset" : "\(resets.available) resets",
                     detail: resets.expiries.first.map { "next expires \($0.formatted(.dateTime.day().month(.abbreviated)))" },
                     warning: false, enabled: true, grantID: nil)
        }
    }

    private func resetRow(title: String, detail: String?, warning: Bool, enabled: Bool, grantID: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.counterclockwise.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color(red: 0.55, green: 0.62, blue: 1.0))
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if let detail {
                Text(detail).font(.system(size: 11)).lineLimit(1).foregroundStyle(warning ? .orange : .secondary)
            }
            Spacer(minLength: 6)
            AIResetUseButton(store: store, row: row, grantID: grantID, enabled: enabled)
        }
        .padding(.top, 2)
    }
}

private struct AIResetUseButton: View {
    @ObservedObject var store: AccountsStore
    let row: AccountsStore.Row
    let grantID: String?
    let enabled: Bool
    @State private var armedAt: Date?

    var body: some View {
        if store.resetting.contains(row.id) {
            ProgressView().controlSize(.mini).frame(width: 54)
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
                Text(armedAt == nil ? "Use" : "Use now?")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .foregroundStyle(armedAt == nil ? Color.primary : Color.white)
                    .background(armedAt == nil ? Color.secondary.opacity(0.18) : Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!enabled || store.busy.contains(row.provider))
            .opacity(enabled ? 1 : 0.4)
            .help(armedAt == nil ? "Click twice to spend one reset on \(row.email)" : "Click again to confirm")
        }
    }
}
