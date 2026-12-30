import SwiftUI

struct ConvertedDocument: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
}

/// Lets the user check a converted Word document before anything is saved.
struct ConvertedPreviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    let document: ConvertedDocument
    let onUse: () -> Void
    let onCancel: () -> Void

    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        NavigationStack {
            PDFReaderView(data: document.data)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Check the layout", systemImage: "eye")
                            .font(.headline)
                        Text("Converting from Word can change fonts and layout, and can leave content out. Compare with your original before signing. Your Word file isn't changed.")
                            .font(.footnote)
                            .foregroundStyle(theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(theme.surface)
                    .overlay(alignment: .bottom) { Divider() }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button(action: onUse) {
                        Text("Use this PDF")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PaperFinchTheme.rust)
                    .controlSize(.large)
                    .padding()
                    .background(theme.background.ignoresSafeArea(edges: .bottom))
                    .overlay(alignment: .top) { Divider() }
                }
                .foregroundStyle(theme.ink)
                .navigationTitle(document.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
        }
        .tint(theme.tint)
    }
}
