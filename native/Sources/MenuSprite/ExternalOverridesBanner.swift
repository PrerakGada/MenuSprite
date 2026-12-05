import PowerControl
import SwiftUI

/// Under the hub's header while another app's leftover power setting is on (see `ExternalOverrides`).
/// It only points at the Power page, where each one is explained and cleared on a click.
struct HubExternalOverridesBanner: View {
    @ObservedObject var power: PowerStore
    let openPowerControls: () -> Void
    let close: () -> Void

    var body: some View {
        let external = power.external
        if external.any {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(external))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("Left on by another app, likely one you removed. MenuSprite can switch it back.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button("Fix…") {
                    close()
                    openPowerControls()
                }
                .controlSize(.small)
                .accessibilityIdentifier("hub-external-overrides-fix")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .accessibilityIdentifier("hub-external-overrides")
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

    static func title(_ external: ExternalOverrides) -> String {
        if external.count > 1 { return "\(external.count) power settings are stuck" }
        if external.sleepDisabled { return "System sleep is switched off" }
        if external.chargingBlocked { return "Charging is switched off" }
        return "Fans are held at a fixed speed"
    }
}
