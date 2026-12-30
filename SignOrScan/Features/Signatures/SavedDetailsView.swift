import SwiftUI

/// Shows what is remembered on this device and lets the user clear it.
struct SavedDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = SavedProfile()
    @State private var newText = ""
    @State private var confirmingClearAll = false
    @State private var error: String?
    private let store = ProfileStore()

    private var trimmed: String { newText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Signature", isSaved: profile.signature != nil || profile.typedSignature != nil) {
                        preview(profile.signature, profile.typedSignature)
                    } clear: {
                        ($0.signature, $0.typedSignature) = (nil, nil)
                    }
                    row("Initials", isSaved: profile.initials != nil || profile.typedInitials != nil) {
                        preview(profile.initials, profile.typedInitials)
                    } clear: {
                        ($0.initials, $0.typedInitials) = (nil, nil)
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
                    ForEach(profile.savedTexts, id: \.self) { text in
                        HStack {
                            Text(text)
                            Spacer()
                            Button("Remove \(text)", systemImage: "trash", role: .destructive) { remove(text) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                        }
                        .swipeActions { Button("Remove", role: .destructive) { remove(text) } }
                    }
                    HStack {
                        TextField("Address, phone, title…", text: $newText)
                            .onSubmit(add)
                        Button("Add", action: add).disabled(trimmed.isEmpty)
                            .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Other")
                } footer: {
                    Text("Anything you fill in often. It's offered when you add text to a document.")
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

    @ViewBuilder
    private func preview(_ drawn: CapturedSignature?, _ typed: TypedSignature?) -> some View {
        if let drawn {
            InkPreview(signature: drawn)
        } else if let typed {
            Text(typed.text).font(.custom(typed.font.fontName, size: 28))
        }
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        var updated = profile
        updated.remember(text: String(trimmed.prefix(120)))
        save(updated)
        newText = ""
    }

    private func remove(_ text: String) {
        var updated = profile
        updated.forget(text: text)
        save(updated)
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
