import SwiftUI

/// A small ⓘ that keeps an explanation off the page: hovering shows it as a tooltip, clicking opens it
/// in a popover that stays until the next click elsewhere.
struct InfoTip: View {
    let text: String
    @State private var open = false

    init(_ text: String) { self.text = text }

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel("More information")
        .accessibilityHint(text)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            HStack(alignment: .top, spacing: 10) {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { open = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close")
                .accessibilityLabel("Close")
            }
            .frame(width: 310, alignment: .leading)
            .padding(14)
        }
        .onDisappear { open = false }
    }
}
