import AppKit
import AppUpdates
import SwiftUI

/// Prominent update callout shown directly below the Hub header whenever an update is available or
/// downloaded and ready to install.
struct HubUpdateBanner: View {
    let updates: AppUpdatesModel
    let close: () -> Void

    var body: some View {
        if updates.state.needsAttention {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let title = AppUpdateCopy.bannerTitle(for: updates.state) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    if let message = AppUpdateCopy.bannerMessage(for: updates.state) {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 6)
                if let actionTitle = AppUpdateCopy.actionTitle(for: updates.state) {
                    Button(actionTitle) {
                        close()
                        updates.installNow()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("hub-update-banner-action")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.11)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
            )
            .accessibilityIdentifier("hub-update-banner")
        }
    }
}

/// Dedicated Updates card in Hub → Tools: shows version, update state, auto-update switches, and
/// a direct "Check for Updates" / "Restart to Update" action.
struct HubUpdatesCard: View {
    let updates: AppUpdatesModel
    let close: () -> Void

    var body: some View {
        HubCard(
            title: "Updates",
            trailing: AnyView(
                Text("MenuSprite \(updates.currentVersionDescription)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            )
        ) {
            if updates.state.needsAttention {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppUpdateCopy.statusSummary(for: updates.state, unavailableReason: nil))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let note = AppUpdateCopy.menuNote(for: updates.state) {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 6)
                    if let actionTitle = AppUpdateCopy.actionTitle(for: updates.state) {
                        Button(actionTitle) {
                            close()
                            updates.installNow()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("hub-updates-install")
                    }
                }
                .padding(9)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.30), lineWidth: 1))
            } else if let reason = updates.unavailableReason {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                    Text(reason)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text("Up to date")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(updates.lastCheckText())
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Check for updates automatically")
                            .font(.system(size: 12.5))
                        Text("Checks GitHub hourly for newer beta builds.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { updates.automaticallyChecks },
                        set: { updates.setAutomaticallyChecks($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(!updates.isAvailable)
                    .accessibilityLabel("Check for updates automatically")
                    .accessibilityIdentifier("hub-updates-auto-check")
                }

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Download updates in the background")
                            .font(.system(size: 12.5))
                        Text("Downloads quietly and installs the next time MenuSprite quits.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { updates.automaticallyDownloads },
                        set: { updates.setAutomaticallyDownloads($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(!updates.isAvailable || !updates.automaticallyChecks)
                    .accessibilityLabel("Download updates in the background")
                    .accessibilityIdentifier("hub-updates-auto-download")
                }
            }

            if !updates.state.needsAttention {
                HStack(spacing: 8) {
                    Button {
                        close()
                        updates.checkNow()
                    } label: {
                        Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                    .disabled(!updates.isAvailable || !updates.canCheckNow)
                    .accessibilityIdentifier("hub-updates-check")
                    Spacer(minLength: 0)
                }
            }
        }
        .onAppear { updates.refresh() }
    }
}

/// Top banner hosted in `AppWindowController` above the active tab whenever an update needs attention.
struct AppWindowUpdateBanner: View {
    let updates: AppUpdatesModel

    var body: some View {
        if updates.state.needsAttention {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if let title = AppUpdateCopy.bannerTitle(for: updates.state) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        if let message = AppUpdateCopy.bannerMessage(for: updates.state) {
                            Text(message)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 10)
                    if let actionTitle = AppUpdateCopy.actionTitle(for: updates.state) {
                        Button(actionTitle) { updates.installNow() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .accessibilityIdentifier("app-window-update-action")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    Color(nsColor: .windowBackgroundColor)
                        .overlay(Color.accentColor.opacity(0.12))
                )
                Divider()
            }
            .accessibilityIdentifier("app-window-update-banner")
        }
    }
}

/// Subtle bottom chrome strip in `AppWindowController` so users can always see the installed version
/// and trigger "Check for Updates…" (or "Restart to Update") from any tab without changing the 5-tab model.
struct AppWindowVersionFooter: View {
    let updates: AppUpdatesModel

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text("MenuSprite \(updates.currentVersionDescription)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("·")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                if updates.state.needsAttention {
                    HStack(spacing: 5) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text(AppUpdateCopy.statusSummary(for: updates.state, unavailableReason: nil))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                } else if let reason = updates.unavailableReason {
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Up to date · \(updates.lastCheckText())")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if updates.state.needsAttention, let actionTitle = AppUpdateCopy.actionTitle(for: updates.state) {
                    Button(actionTitle) { updates.installNow() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("app-window-footer-install")
                } else {
                    Button(AppUpdateCopy.checkTitle) { updates.checkNow() }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5, weight: .medium))
                        .disabled(!updates.isAvailable || !updates.canCheckNow)
                        .accessibilityIdentifier("app-window-footer-check")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .onAppear { updates.refresh() }
    }
}

/// Compact version & update status pill pinned to the bottom of the Open Window sidebar.
struct AppSidebarVersionPill: View {
    let updates: AppUpdatesModel
    let onOpenUpdates: () -> Void

    var body: some View {
        Button(action: onOpenUpdates) {
            HStack(spacing: 7) {
                if updates.state.needsAttention {
                    Circle().fill(Color(nsColor: .controlAccentColor)).frame(width: 7, height: 7)
                    Text(AppUpdateCopy.statusSummary(for: updates.state, unavailableReason: nil))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                } else {
                    Text("MenuSprite \(updates.currentVersionDescription)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: updates.state.needsAttention ? "arrow.down.circle.fill" : "chevron.right")
                    .font(.system(size: updates.state.needsAttention ? 12 : 9, weight: .semibold))
                    .foregroundStyle(updates.state.needsAttention ? Color(nsColor: .controlAccentColor) : Color(nsColor: .secondaryLabelColor))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                updates.state.needsAttention
                    ? Color(nsColor: .controlAccentColor).opacity(0.14)
                    : Color(nsColor: .labelColor).opacity(0.05),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(updates.state.needsAttention ? Color(nsColor: .controlAccentColor).opacity(0.35) : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(updates.state.needsAttention ? "Open Software Update settings" : "Version & Updates")
        .accessibilityIdentifier("sidebar-version-pill")
        .onAppear { updates.refresh() }
    }
}

/// Crisp non-hit-testing accent dot badge pinned to the top-right corner of the brand status-item button.
final class StatusItemUpdateBadgeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 3.5
        layer?.borderWidth = 1
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            layer?.borderColor = NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor
        }
    }
}

/// Off-screen renderer for MenuSprite's update banners, Hub card, and One Window chrome across states
/// and appearances. Never touches the network or live app.
///
///     MenuSprite --updates-render <dir>
@MainActor
enum UpdatesRenderHarness {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--updates-render"), arguments.indices.contains(index + 1) else { return }
        let directory = URL(fileURLWithPath: arguments[index + 1])
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let recentCheck = Date().addingTimeInterval(-900)
        let readyModel = AppUpdatesModel(updater: FakeAppUpdater(state: .readyToInstall(version: "0.6.3"), lastCheck: recentCheck, currentVersionDescription: "v0.6.2 (23)"))
        let availableModel = AppUpdatesModel(updater: FakeAppUpdater(state: .available(version: "0.6.3"), automaticallyDownloads: false, lastCheck: recentCheck, currentVersionDescription: "v0.6.2 (23)"))
        let idleModel = AppUpdatesModel(updater: FakeAppUpdater(state: .idle, lastCheck: recentCheck, currentVersionDescription: "v0.6.2 (23)"))
        let unavailableModel = AppUpdatesModel(updater: DisabledAppUpdater(currentVersionDescription: "v0.6.2 (23)"))

        var written: [String] = []
        let surfaces: [(String, AnyView)] = [
            ("hub-banner-ready", AnyView(HubUpdateBanner(updates: readyModel, close: {}).frame(width: 456).padding(12).background(Color(nsColor: .windowBackgroundColor)))),
            ("hub-banner-available", AnyView(HubUpdateBanner(updates: availableModel, close: {}).frame(width: 456).padding(12).background(Color(nsColor: .windowBackgroundColor)))),
            ("hub-card-ready", AnyView(HubUpdatesCard(updates: readyModel, close: {}).frame(width: 452).padding(14).background(Color(nsColor: .windowBackgroundColor)))),
            ("hub-card-idle", AnyView(HubUpdatesCard(updates: idleModel, close: {}).frame(width: 452).padding(14).background(Color(nsColor: .windowBackgroundColor)))),
            ("hub-card-unavailable", AnyView(HubUpdatesCard(updates: unavailableModel, close: {}).frame(width: 452).padding(14).background(Color(nsColor: .windowBackgroundColor)))),
            ("window-chrome-ready", AnyView(VStack(spacing: 0) {
                AppWindowUpdateBanner(updates: readyModel)
                Color(nsColor: .windowBackgroundColor).frame(height: 60)
                AppWindowVersionFooter(updates: readyModel)
            }.frame(width: 820))),
            ("window-chrome-idle", AnyView(VStack(spacing: 0) {
                AppWindowUpdateBanner(updates: idleModel)
                Color(nsColor: .windowBackgroundColor).frame(height: 60)
                AppWindowVersionFooter(updates: idleModel)
            }.frame(width: 820))),
        ]

        for (name, view) in surfaces {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                if write(view, appearance: appearance, to: directory.appendingPathComponent("\(name)-\(suffix).png")) {
                    written.append("\(name)-\(suffix)")
                }
            }
        }
        print("Updates render: \(written.count) images in \(directory.path) · Sparkle starts: \(SparkleAppUpdater.startsMade)")
        exit(written.count == surfaces.count * 2 && SparkleAppUpdater.startsMade == 0 ? 0 : 1)
    }

    private static func write(_ view: AnyView, appearance: NSAppearance.Name, to url: URL) -> Bool {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: url)) != nil
    }
}
