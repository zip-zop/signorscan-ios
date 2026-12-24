import SwiftUI

/// Shows what is remembered on this device and lets the user clear it.
struct SavedDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = SavedProfile()
    @State private var confirmingClearAll = false
    @State private var error: String?
    private let store = ProfileStore()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Signature", isSaved: profile.signature != nil) {
                        if let signature = profile.signature { InkPreview(signature: signature) }
                    } clear: {
                        $0.signature = nil
                    }
                    row("Initials", isSaved: profile.initials != nil) {
                        if let initials = profile.initials { InkPreview(signature: initials) }
                    } clear: {
                        $0.initials = nil
                    }
                    row("Name", isSaved: profile.name != nil) {
                        Text(profile.name ?? "")
                    } clear: {
                        $0.name = nil
                    }
                } footer: {
                    Text("Details are saved only when you turn on “Remember on this device” while adding them. "
                         + "Clearing them doesn't change documents you already signed.")
                }
                Section {
                    Button("Clear all", role: .destructive) { confirmingClearAll = true }
                        .frame(maxWidth: .infinity)
                        // Stays available when the saved file can't be read, so it can still be removed.
                        .disabled(profile.isEmpty && error == nil)
                }
            }
            .serifNavigationTitle("Saved details")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear all saved details?", isPresented: $confirmingClearAll,
                                titleVisibility: .visible) {
                Button("Clear all", role: .destructive) { save(SavedProfile()) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Saved details", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
            .onAppear {
                do { profile = try store.load() } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func row(_ title: String, isSaved: Bool, @ViewBuilder preview: () -> some View,
                     clear: @escaping (inout SavedProfile) -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if isSaved {
                    preview()
                } else {
                    Text("Not saved").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isSaved {
                Button("Clear", role: .destructive) {
                    var updated = profile
                    clear(&updated)
                    save(updated)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Clear saved \(title.lowercased())")
            }
        }
        .padding(.vertical, 4)
    }

    private func save(_ updated: SavedProfile) {
        do {
            try store.save(updated)
            profile = updated
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct InkPreview: View {
    let signature: CapturedSignature

    var body: some View {
        Canvas { context, size in
            let width = min(size.width, size.height * signature.aspectRatio)
            let height = width / signature.aspectRatio
            let origin = CGPoint(x: (size.width - width) / 2, y: (size.height - height) / 2)
            var path = Path()
            for stroke in signature.strokes {
                path.addLines(stroke.map { CGPoint(x: origin.x + $0.x * width, y: origin.y + $0.y * height) })
            }
            context.stroke(path, with: .color(.black),
                           style: StrokeStyle(lineWidth: max(1.5, width * signature.relativeLineWidth),
                                              lineCap: .round, lineJoin: .round))
        }
        .frame(width: 150, height: 56)
        .padding(6)
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.3)))
        .accessibilityLabel("Saved drawing")
    }
}
