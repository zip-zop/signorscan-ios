import SwiftUI

struct ScanReviewView: View {
    let scan: ScanSession
    let onAddPages: () -> Void
    let onSave: () -> Void
    let onDiscard: () -> Void

    @State private var current: UUID?
    @State private var cropping: ScanSession.Page?
    @State private var confirmingDiscard = false
    @State private var busy = false
    @State private var error: String?

    private var page: ScanSession.Page? {
        scan.pages.first { $0.id == current } ?? scan.pages.last
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: Binding(get: { page?.id }, set: { current = $0 })) {
                    ForEach(scan.pages) { page in
                        Image(uiImage: page.preview)
                            .resizable()
                            .scaledToFit()
                            .shadow(radius: 4)
                            .padding(20)
                            .tag(Optional(page.id))
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .overlay { if busy { ProgressView() } }

                if let page, let index = scan.pages.firstIndex(where: { $0.id == page.id }) {
                    Text("Page \(index + 1) of \(scan.pages.count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Picker("Look", selection: Binding(get: { page.edits.filter }, set: { filter in
                        var edits = page.edits
                        edits.filter = filter
                        apply(edits, to: page)
                    })) {
                        ForEach(ScanFilter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                    HStack {
                        tool("Add page", "plus.viewfinder", action: onAddPages)
                        tool("Crop", "crop") { cropping = page }
                        tool("Rotate", "rotate.right") {
                            var edits = page.edits
                            edits.quarterTurns = (edits.quarterTurns + 1) % 4
                            apply(edits, to: page)
                        }
                        tool("Delete", "trash") { delete(page) }
                    }
                    .padding(.bottom, 8)
                }
            }
            .disabled(busy)
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { confirmingDiscard = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: onSave)
                        .disabled(scan.pages.isEmpty || busy || scan.isProcessing)
                }
            }
            .confirmationDialog("Discard this scan?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: onDiscard)
                Button("Keep editing", role: .cancel) {}
            }
            .fullScreenCover(item: $cropping) { page in
                CropView(page: page) { quad in
                    var edits = page.edits
                    edits.quad = quad
                    apply(edits, to: page)
                }
            }
            .alert("Scanner", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .onAppear { current = scan.pages.last?.id }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3).frame(height: 24)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
    }

    private func apply(_ edits: PageEdits, to page: ScanSession.Page) {
        busy = true
        Task {
            defer { busy = false }
            do { try await scan.update(page.id, edits: edits) } catch { self.error = error.localizedDescription }
        }
    }

    private func delete(_ page: ScanSession.Page) {
        let index = scan.pages.firstIndex { $0.id == page.id } ?? 0
        do {
            try scan.delete(page.id)
            if scan.pages.isEmpty {
                onAddPages()
            } else {
                current = scan.pages[min(index, scan.pages.count - 1)].id
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
