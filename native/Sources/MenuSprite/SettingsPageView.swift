import AgentProtocol
import AIAccounts
import AppKit
import AppUpdates
import Darwin
import ProductFeedback
import ServiceManagement
import SwiftUI
import SystemMonitoring

/// Sub-tabs inside the dedicated Settings page (`⌘,`).
enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case menuBar = "Menu Bar & Strip"
    case permissions = "Permissions & Access"
    case updates = "Updates"
    case aiAndAgents = "AI & Agent CLI"
    case feedback = "Feedback & About"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menuBar: "menubar.rectangle"
        case .permissions: "lock.shield"
        case .updates: "arrow.down.circle"
        case .aiAndAgents: "terminal"
        case .feedback: "bubble.left.and.bubble.right"
        }
    }
}

/// Shared preference key controlling whether the local-only Work & Clients section appears in the sidebar.
enum WorkSectionPreference {
    static let key = "MenuSprite.ShowWorkSection"
    static var isVisible: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Dedicated macOS Settings page consolidating app-wide preferences previously scattered across Hub → Tools
/// and standalone tabs: General, Menu Bar & Strip, Permissions & Access, Updates, AI & Agent CLI, Feedback & About.
struct SettingsPageView: View {
    @ObservedObject var power: PowerStore
    @ObservedObject var permissionStore: PermissionStore
    let updates: AppUpdatesModel
    var accounts: AccountsStore?
    var openPowerControls: (() -> Void)?
    var agentServerRunning: (() -> Bool)?
    @State private var tab: SettingsTab

    init(
        power: PowerStore,
        permissionStore: PermissionStore,
        updates: AppUpdatesModel,
        accounts: AccountsStore? = nil,
        openPowerControls: (() -> Void)? = nil,
        agentServerRunning: (() -> Bool)? = nil,
        initialTab: SettingsTab = .general
    ) {
        self.power = power
        self.permissionStore = permissionStore
        self.updates = updates
        self.accounts = accounts
        self.openPowerControls = openPowerControls
        self.agentServerRunning = agentServerRunning
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 700, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("settings-page")
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { item in
                    let selected = tab == item
                    Button { tab = item } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12, weight: .medium))
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                            if item == .updates && updates.state.needsAttention {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .background(
                            selected ? Color.accentColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(selected ? Color.accentColor.opacity(0.35) : .clear, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-tab-\(item.id)")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .general:
            SettingsGeneralTab(power: power)
        case .menuBar:
            SettingsMenuBarTab()
        case .permissions:
            PermissionsView(store: permissionStore, openPowerControls: openPowerControls, embedded: true)
                .onAppear {
                    if !permissionStore.isVisible { permissionStore.opened() }
                }
        case .updates:
            SettingsUpdatesTab(updates: updates)
        case .aiAndAgents:
            SettingsAIAgentsTab(accounts: accounts, agentServerRunning: agentServerRunning)
        case .feedback:
            SettingsFeedbackAboutTab(updates: updates)
        }
    }
}

// MARK: - 1. General

private struct SettingsGeneralTab: View {
    @ObservedObject var power: PowerStore
    @AppStorage(WorkSectionPreference.key) private var showWorkSection = true
    @State private var atLogin = LoginItem.isEnabled
    @State private var loginNeedsApproval = LoginItem.needsApproval
    @State private var loginFailed = false
    @State private var iconChoice = MenuBarIconChoice.saved
    @State private var iconMonochrome = MenuBarIconChoice.monochrome

    var body: some View {
        Form {
            Section("Startup") {
                Toggle(isOn: Binding(get: { atLogin }, set: setLogin)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open MenuSprite at login")
                        Text(MenuBarSpacing.owned == nil
                             ? "Starts MenuSprite quietly in the menu bar when you sign in."
                             : "Starts at login and restores your chosen menu-bar spacing if macOS resets it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings-open-at-login")

                if loginNeedsApproval {
                    LabeledContent {
                        Button("Open Login Items…") {
                            PanelInteraction.hold(for: 3)
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } label: {
                        Text("Switched off in System Settings → General → Login Items.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else if loginFailed {
                    Text("macOS could not update Open at login. Check System Settings → General → Login Items.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Menu Bar Icon") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(MenuBarIconChoice.Family.allCases) { family in
                        Text(family.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                            ForEach(MenuBarIconChoice.allCases.filter { $0.family == family }) { option in
                                iconTile(option)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                Toggle(isOn: Binding(
                    get: { iconChoice.hasMonochrome && iconMonochrome },
                    set: { MenuBarIconChoice.monochrome = $0; iconMonochrome = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Monochrome icon")
                        Text(iconChoice.hasMonochrome
                             ? "Follows the menu bar appearance automatically (black on light, white on dark)."
                             : "\(iconChoice.title) is a 3D render and uses colour only.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!iconChoice.hasMonochrome)
                .accessibilityIdentifier("settings-menubar-icon-monochrome")

                Picker("Right-click on MenuSprite icon", selection: Binding(
                    get: { power.rightClick },
                    set: { power.rightClick = $0; power.settingsChanged() }
                )) {
                    ForEach(AwakeRightClick.allCases) { Text($0.title).tag($0) }
                }
            }

            if !BuildFeatures.publicPreview {
                Section("Optional Sections") {
                    Toggle(isOn: $showWorkSection) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show Work & Clients in sidebar")
                            Text("Displays the local paneclock hours, billing and CSV export report.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings-show-work")
                }
            }

            Section("Data & Backups") {
                let dataURL = AgentSocket.supportDirectory
                LabeledContent {
                    Button("Reveal in Finder") {
                        try? FileManager.default.createDirectory(at: dataURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([dataURL])
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Application Support folder")
                        Text(dataURL.path)
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshLogin)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshLogin() }
        .onReceive(NotificationCenter.default.publisher(for: MenuBarIconChoice.changed)) { _ in
            iconChoice = MenuBarIconChoice.saved
            iconMonochrome = MenuBarIconChoice.monochrome
        }
    }

    private func iconTile(_ option: MenuBarIconChoice) -> some View {
        let selected = option == iconChoice
        let template = iconMonochrome && option.hasMonochrome
        return Button {
            MenuBarIconChoice.saved = option
            iconChoice = option
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = option.image(monochrome: template) {
                        Image(nsImage: image)
                            .resizable()
                            .renderingMode(template ? .template : .original)
                            .aspectRatio(contentMode: .fit)
                            .foregroundStyle(.primary)
                    } else {
                        Image(systemName: "questionmark.square.dashed").foregroundStyle(.secondary)
                    }
                }
                .frame(height: 26)
                Text(option.title)
                    .font(.system(size: 10))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8).padding(.horizontal, 4)
            .background(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(option.title)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func refreshLogin() {
        atLogin = LoginItem.isEnabled
        loginNeedsApproval = LoginItem.needsApproval
    }

    private func setLogin(_ enabled: Bool) {
        let ok = LoginItem.set(enabled)
        atLogin = LoginItem.isEnabled
        loginNeedsApproval = LoginItem.needsApproval
        loginFailed = !ok && !loginNeedsApproval
    }
}

// MARK: - 2. Menu Bar & Strip

private struct SettingsMenuBarTab: View {
    @State private var savedSpacing = MenuBarSpacing.current()
    @State private var spacingFailed = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Item spacing") {
                    Picker("Menu bar item spacing", selection: Binding<MenuBarSpacing.Preset?>(
                        get: { savedSpacing.preset },
                        set: { if let preset = $0 { chooseSpacing(preset) } }
                    )) {
                        ForEach(MenuBarSpacing.Preset.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityIdentifier("settings-menubar-spacing")
                }
                LabeledContent("Saved value") {
                    Text(savedSpacing.summary).foregroundStyle(.secondary)
                }
                if spacingFailed {
                    Text("macOS did not accept the spacing change.")
                        .font(.caption).foregroundStyle(.red)
                } else if savedSpacing != MenuBarSpacing.atLaunch {
                    LabeledContent {
                        Button { MenuBarSpacing.relaunch() } label: {
                            Label("Relaunch MenuSprite now", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Text("Log out and back in to apply to every app. Reopening an app picks it up immediately.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else if MenuBarSpacing.owned != nil {
                    Text("MenuSprite enforces this spacing at login and wake so no separate spacing utility is needed. macOS-owned icons may keep their own gaps.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Pick a preset to let MenuSprite manage global menu-bar item spacing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Global Menu Bar Spacing")
            }

            Section {
                LeftStripControls(compact: false)
                    .padding(.vertical, 4)
            } header: {
                Text("Left Strip")
            } footer: {
                Text("Move individual sprites between Left and Right directly in the Menu Bar Composer or from any sprite's right-click menu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { savedSpacing = MenuBarSpacing.current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            savedSpacing = MenuBarSpacing.current()
        }
    }

    private func chooseSpacing(_ preset: MenuBarSpacing.Preset) {
        spacingFailed = !MenuBarSpacing.apply(preset)
        savedSpacing = MenuBarSpacing.current()
    }
}

// MARK: - 4. Updates

private struct SettingsUpdatesTab: View {
    let updates: AppUpdatesModel

    var body: some View {
        Form {
            Section("Software Update") {
                HStack(spacing: 14) {
                    if let image = NSImage(named: "BrandIcon") {
                        Image(nsImage: image)
                            .resizable().frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MenuSprite \(updates.currentVersionDescription)")
                            .font(.headline).textSelection(.enabled)
                        statusSubtitle
                    }
                    Spacer(minLength: 10)
                    if updates.state.needsAttention, let actionTitle = AppUpdateCopy.actionTitle(for: updates.state) {
                        Button(actionTitle) { updates.installNow() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("settings-updates-install")
                    } else {
                        Button("Check for Updates") { updates.checkNow() }
                            .disabled(!updates.isAvailable || !updates.canCheckNow)
                            .accessibilityIdentifier("settings-updates-check")
                    }
                }
                .padding(.vertical, 4)

                if updates.state.needsAttention, let note = AppUpdateCopy.menuNote(for: updates.state) {
                    Label(note, systemImage: "arrow.down.circle.fill")
                        .font(.callout).foregroundStyle(Color.accentColor)
                }
            }

            Section("Automatic Updates") {
                Toggle(isOn: Binding(
                    get: { updates.automaticallyChecks },
                    set: { updates.setAutomaticallyChecks($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check for updates automatically")
                        Text("Checks GitHub Releases hourly for newer signed builds.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!updates.isAvailable)
                .accessibilityIdentifier("settings-updates-auto-check")

                Toggle(isOn: Binding(
                    get: { updates.automaticallyDownloads },
                    set: { updates.setAutomaticallyDownloads($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download updates in the background")
                        Text("Downloads quietly and installs the next time MenuSprite restarts.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!updates.isAvailable || !updates.automaticallyChecks)
                .accessibilityIdentifier("settings-updates-auto-download")
            }

            Section("Release Channel") {
                LabeledContent("Updater") {
                    Text("Sparkle 2 (EdDSA-verified)").foregroundStyle(.secondary)
                }
                LabeledContent("Feed") {
                    Text("GitHub Releases · Beta Preview").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { updates.refresh() }
    }

    @ViewBuilder private var statusSubtitle: some View {
        if updates.state.needsAttention {
            Text(AppUpdateCopy.statusSummary(for: updates.state, unavailableReason: nil))
                .font(.callout).foregroundStyle(Color.accentColor)
        } else if let reason = updates.unavailableReason {
            Text(reason)
                .font(.callout).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 7, height: 7)
                Text("Up to date · \(updates.lastCheckText())")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 5. AI & Agent CLI

private struct SettingsAIAgentsTab: View {
    enum AgentClient: String, CaseIterable, Identifiable {
        case claudeCode = "Claude Code"
        case codex = "Codex"
        case cursor = "Cursor"
        case antigravity = "Antigravity"
        var id: String { rawValue }
    }

    var accounts: AccountsStore?
    var agentServerRunning: (() -> Bool)?
    @State private var socketListening: Bool?
    @State private var selectedClient: AgentClient = .claudeCode
    @State private var copiedKey: String?
    @State private var barriers: [Barrier] = []
    @State private var showResolvedBarriers = false
    @State private var refreshInterval: TimeInterval = UsageRefreshInterval.current
    @State private var resumeAfterSwitch = ResumePreference.isEnabled
    @State private var spendEstimates = SpendPreference.isEnabled

    private var bundledCLIPath: String {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/menusprite").path
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        let localBin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/menusprite").path
        if FileManager.default.isExecutableFile(atPath: localBin) { return localBin }
        return "menusprite"
    }

    private var barriersURL: URL {
        SpriteFolders.root.deletingLastPathComponent().appendingPathComponent("barriers.jsonl")
    }

    private var openBarriers: [Barrier] { barriers.filter { $0.resolved == nil } }
    private var resolvedBarriers: [Barrier] { barriers.filter { $0.resolved != nil } }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(socketListening == true ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                            Text(socketListening == true ? "Listening" : (socketListening == false ? "Not listening" : "Checking…"))
                                .font(.callout)
                        }
                        Button { refreshAgentState() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help("Re-check agent socket")
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Agent socket")
                        Text(AgentSocket.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }

                LabeledContent {
                    Button(copiedKey == "cli" ? "Copied" : "Copy path") {
                        copyText(bundledCLIPath, key: "cli")
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CLI helper (`menusprite`)")
                        Text(bundledCLIPath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Agent Authoring (`menusprite` CLI & MCP)")
            }

            Section("Connect an AI Agent (MCP)") {
                Picker("Client", selection: $selectedClient) {
                    ForEach(AgentClient.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                let snippet = mcpSnippet(for: selectedClient)
                VStack(alignment: .leading, spacing: 8) {
                    Text(snippet)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.separator.opacity(0.45)))

                    HStack {
                        Text("Any MCP-capable agent can design, preview, and install sprites safely through the running app.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button(copiedKey == "mcp" ? "Copied" : "Copy Snippet") {
                            copyText(snippet, key: "mcp")
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("AI Usage Defaults") {
                LabeledContent("Refresh cadence") {
                    Picker("Reload", selection: Binding(
                        get: { accounts?.refreshInterval ?? refreshInterval },
                        set: { value in
                            refreshInterval = value
                            if let accounts { accounts.setRefreshInterval(value) }
                            else { UsageRefreshInterval.current = value }
                        }
                    )) {
                        ForEach(UsageRefreshInterval.choices, id: \.self) { seconds in
                            Text(seconds == UsageRefreshInterval.auto ? "Auto" : "\(Int(seconds / 60))m").tag(seconds)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }

                Toggle(isOn: Binding(
                    get: { accounts?.resumeAfterSwitch ?? resumeAfterSwitch },
                    set: { value in
                        resumeAfterSwitch = value
                        if let accounts { accounts.setResumeAfterSwitch(value) }
                        else { ResumePreference.isEnabled = value }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Continue stopped Claude sessions after a switch")
                        Text("Sends a continue line to iTerm2 sessions paused at a usage limit.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { spendEstimates },
                    set: { value in
                        spendEstimates = value
                        if let accounts { accounts.setSpendEstimates(value) }
                        else { SpendPreference.isEnabled = value }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Estimate spend from session logs")
                        Text("Opt-in API-rate cost estimate for spend sprites; first pass scans local logs.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                HStack {
                    Text("\(openBarriers.count) open · \(resolvedBarriers.count) resolved")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if !resolvedBarriers.isEmpty {
                        Toggle("Show resolved", isOn: $showResolvedBarriers)
                            .toggleStyle(.checkbox).controlSize(.small)
                    }
                    Button("Reveal log") {
                        if FileManager.default.fileExists(atPath: barriersURL.path) {
                            NSWorkspace.shared.activateFileViewerSelecting([barriersURL])
                        } else {
                            NSWorkspace.shared.activateFileViewerSelecting([barriersURL.deletingLastPathComponent()])
                        }
                    }
                    .controlSize(.small)
                }

                let shown = showResolvedBarriers ? barriers : openBarriers
                if shown.isEmpty {
                    Text("No open agent barriers recorded in barriers.jsonl.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(shown, id: \.id) { barrier in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(barrier.report.missing)
                                    .font(.system(size: 12.5, weight: .semibold))
                                if let area = barrier.report.area {
                                    Text(area).font(.caption2).foregroundStyle(.secondary)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                if barrier.count > 1 {
                                    Text("×\(barrier.count)").font(.caption2).foregroundStyle(.orange).monospacedDigit()
                                }
                                Spacer()
                                if barrier.resolved != nil {
                                    Label("Resolved", systemImage: "checkmark.circle.fill")
                                        .font(.caption2).foregroundStyle(.green)
                                }
                            }
                            Text("Asked: \(barrier.report.asked)")
                                .font(.caption).foregroundStyle(.secondary)
                            if let resolution = barrier.resolution {
                                Text("Resolution: \(resolution)")
                                    .font(.caption).foregroundStyle(.green)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                Text("Agent Barriers Log")
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshAgentState)
    }

    private func refreshAgentState() {
        refreshInterval = accounts?.refreshInterval ?? UsageRefreshInterval.current
        resumeAfterSwitch = accounts?.resumeAfterSwitch ?? ResumePreference.isEnabled
        spendEstimates = SpendPreference.isEnabled
        let liveStatus = agentServerRunning?()
        if let liveStatus {
            socketListening = liveStatus
        }
        let socketPath = AgentSocket.path
        let url = barriersURL
        Task { @MainActor in
            let (fallbackListening, loaded) = await Task.detached(priority: .utility) {
                var info = stat()
                let hasSocketFile = lstat(socketPath, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
                return (hasSocketFile, BarrierLog(url: url).read())
            }.value
            if liveStatus == nil {
                socketListening = fallbackListening
            }
            barriers = loaded
        }
    }

    private func mcpSnippet(for client: AgentClient) -> String {
        let bin = bundledCLIPath
        switch client {
        case .claudeCode:
            return "claude mcp add menusprite -- \"\(bin)\" mcp"
        case .codex:
            return "codex mcp add menusprite -- \"\(bin)\" mcp"
        case .cursor, .antigravity:
            return """
            {
              "mcpServers": {
                "menusprite": {
                  "command": "\(bin)",
                  "args": ["mcp"]
                }
              }
            }
            """
        }
    }

    private func copyText(_ text: String, key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedKey = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if copiedKey == key { copiedKey = nil }
        }
    }
}

// MARK: - 6. Feedback & About

private struct SettingsFeedbackAboutTab: View {
    let updates: AppUpdatesModel
    @State private var copiedDiagnostics = false

    private var diagnosticSummary: String {
        FeedbackContext.current(appName: FeedbackWindowController.appName).summary
    }

    var body: some View {
        Form {
            Section("Help & Feedback") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Spotted a bug or have an idea for MenuSprite? Messages go directly to Prerak — nothing is sent until you press Send.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button { FeedbackWindowController.shared.show(.problem) } label: {
                            Label("Report a Problem…", systemImage: "exclamationmark.bubble")
                        }
                        .accessibilityIdentifier("settings-report-problem")
                        Button { FeedbackWindowController.shared.show(.idea) } label: {
                            Label("Send Feedback…", systemImage: "bubble.left")
                        }
                        .accessibilityIdentifier("settings-send-feedback")
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Diagnostics") {
                LabeledContent {
                    Button(copiedDiagnostics ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnosticSummary, forType: .string)
                        copiedDiagnostics = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            copiedDiagnostics = false
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Environment summary")
                        Text(diagnosticSummary)
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }

            Section("About MenuSprite") {
                HStack(spacing: 14) {
                    if let image = NSImage(named: "BrandIcon") {
                        Image(nsImage: image)
                            .resizable().frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MenuSprite").font(.headline)
                        Text(updates.currentVersionDescription)
                            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("Native macOS menu-bar studio & system tools · Open-source under the MIT License.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                LabeledContent("Source code") {
                    if let url = URL(string: "https://github.com/PrerakGada/MenuSprite") {
                        Link("github.com/PrerakGada/MenuSprite", destination: url)
                    }
                }
                LabeledContent("Website") {
                    if let url = URL(string: "https://menusprite.prerakgada.in") {
                        Link("menusprite.prerakgada.in", destination: url)
                    }
                }
                LabeledContent("License & notices") {
                    Text("MIT License · Includes Sparkle 2 (MIT)").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
