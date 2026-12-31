import SwiftUI

/// Asks once whether anonymous usage counts may be shared. Both answers leave the app fully usable.
struct UsageConsentView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onChoice: (Bool) -> Void

    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Help improve SignOrScan?")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Share anonymous counts with our analytics service, TelemetryDeck, such as how many documents are added and signed, and why an import failed.")
                    Label("Never your documents, file names, or anything you type", systemImage: "lock")
                    Label("Optional, and you can change it in Settings", systemImage: "gearshape")
                    Link("Read the privacy policy", destination: AppLinks.privacyPolicy)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 28)
            }
            // Same style for both, so neither answer is pushed.
            Group {
                Button { onChoice(true) } label: { Text("Share anonymous usage").frame(maxWidth: .infinity) }
                Button { onChoice(false) } label: { Text("Don't share").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .foregroundStyle(theme.ink)
        .tint(theme.tint)
        .background(theme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }
}
