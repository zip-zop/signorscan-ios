import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum AppAppearance: String {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    func toggled(systemScheme: ColorScheme) -> AppAppearance {
        (colorScheme ?? systemScheme) == .dark ? .light : .dark
    }
}

struct LibraryLayout {
    let scale: CGFloat

    init(width: CGFloat) {
        scale = min(width, 620) / 346
    }

    func size(_ value: CGFloat) -> CGFloat {
        value * scale
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @Query(sort: \DocumentRecord.createdAt, order: .reverse) private var documents: [DocumentRecord]
    @State private var importing = false
    @State private var scanning = false
    @State private var pendingScan: ScanSession?
    @State private var scanCleanupFailure: Error?
    @State private var scanTask: Task<Void, Never>?
    @State private var scannedPages = 0
    @State private var totalScanPages = 0
    @State private var error: String?
    @State private var path: [UUID] = []
    @State private var renaming: DocumentRecord?
    @State private var newName = ""
    @State private var deleting: DocumentRecord?
    @State private var showingSettings = false
    @State private var conversionTask: Task<Void, Never>?
    @State private var converted: ConvertedDocument?
    private let analytics = Analytics.shared

    private var effectiveColorScheme: ColorScheme {
        appearance.colorScheme ?? colorScheme
    }

    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: effectiveColorScheme) }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geometry in
                let layout = LibraryLayout(width: geometry.size.width)
                ScrollView {
                    libraryContent(layout)
                        .padding(.horizontal, layout.size(21))
                        .padding(.top, layout.size(15))
                        .padding(.bottom, layout.size(20))
                        .frame(maxWidth: 620, alignment: .leading)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                        .frame(maxWidth: .infinity)
                }
                .background(theme.background.ignoresSafeArea())
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.pdf] + WordConverter.contentTypes) { result in
                do {
                    try importFile(result.get())
                } catch { self.error = error.localizedDescription }
            }
            .sheet(item: $converted) { document in
                ConvertedPreviewView(document: document) {
                    converted = nil
                    do { try ingest(document.data, name: document.name, source: .word) } catch {
                        analytics.record(.importFailed(.word, .init(error)))
                        self.error = error.localizedDescription
                    }
                } onCancel: {
                    converted = nil
                    analytics.record(.wordPreviewCancelled)
                }
            }
            .sheet(isPresented: Binding(get: { analytics.needsConsent }, set: { _ in })) {
                UsageConsentView { analytics.setAllowed($0) }
            }
            .fullScreenCover(isPresented: $scanning, onDismiss: handleScanDismissal) {
                ScannerFlowView(onFinish: { scan in
                    pendingScan = scan
                    scanning = false
                }, onCancel: { failure in
                    scanCleanupFailure = failure
                    scanning = false
                })
            }
            .overlay {
                if scanTask != nil {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: 16) {
                            Text("Preparing scanned document")
                                .font(.headline)
                            ProgressView(value: Double(scannedPages), total: Double(max(1, totalScanPages)))
                            Text("\(scannedPages) of \(totalScanPages) pages")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("Cancel") { scanTask?.cancel() }
                        }
                        .padding(24)
                        .frame(maxWidth: 320)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding()
                    }
                    .accessibilityAddTraits(.isModal)
                }
                if conversionTask != nil {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: 16) {
                            Text("Converting Word document")
                                .font(.headline)
                            ProgressView()
                            Button("Cancel") { conversionTask?.cancel() }
                        }
                        .padding(24)
                        .frame(maxWidth: 320)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding()
                    }
                    .accessibilityAddTraits(.isModal)
                }
            }
            .alert("Document error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") { error = nil } } message: { Text(error ?? "") }
            .alert("Rename document", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") { rename() }
            }
            .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete() }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("This removes the original and its signed copy from SignOrScan. This can't be undone.")
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
                    .tint(theme.tint)
            }
            .navigationDestination(for: UUID.self) { DocumentEditorView(id: $0) }
        }
        .preferredColorScheme(appearance.colorScheme)
        .tint(theme.tint)
    }

    private func libraryContent(_ layout: LibraryLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader(layout)
                .padding(.bottom, layout.size(12))

            Divider()
                .padding(.bottom, layout.size(18))

            Text("Documents")
                .font(.system(size: layout.size(30) * textScale, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, layout.size(12))

            if documents.isEmpty {
                Spacer(minLength: layout.size(6))
                emptyLibrary(layout)
                Spacer(minLength: layout.size(6))
                VStack(spacing: layout.size(9)) {
                    importButton(layout)
                    scanButton(layout)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: layout.size(9)) { importButton(layout); scanButton(layout) }
                    VStack(spacing: layout.size(9)) { importButton(layout); scanButton(layout) }
                }
                .padding(.bottom, layout.size(26))

                Text("Recent documents")
                    .font(.system(size: layout.size(14) * textScale, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, layout.size(12))

                LazyVStack(spacing: 0) {
                    ForEach(documents) { document in
                        HStack(spacing: 0) {
                            NavigationLink(value: document.id) {
                                documentRow(document, layout: layout)
                            }
                            .buttonStyle(.plain)
                            Menu {
                                documentActions(document)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: layout.size(14) * textScale, weight: .semibold))
                                    .foregroundStyle(theme.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("More actions for \(document.name)")
                        }
                        .contextMenu { documentActions(document) }

                        if document.id != documents.last?.id {
                            Divider()
                        }
                    }
                }
                Spacer(minLength: layout.size(12))
            }

            Spacer(minLength: layout.size(18))
            Label("Stored on this device. Device backups may include documents.", systemImage: "lock")
                .font(.system(size: layout.size(11) * textScale))
                .foregroundStyle(theme.secondary)
        }
        .foregroundStyle(theme.ink)
    }

    private func brandHeader(_ layout: LibraryLayout) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: layout.size(10)) {
                brandLockup(layout)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                settingsButton(layout)
            }
            VStack(alignment: .leading, spacing: layout.size(4)) {
                HStack {
                    Spacer()
                    settingsButton(layout)
                }
                brandLockup(layout)
            }
        }
    }

    private func brandLockup(_ layout: LibraryLayout) -> some View {
        HStack(spacing: layout.size(9)) {
            Image("BrandMark")
                .resizable()
                .frame(width: layout.size(32), height: layout.size(32))
                .clipShape(RoundedRectangle(cornerRadius: layout.size(8)))
                .accessibilityHidden(true)
            Text("SignOrScan")
                .font(.custom("AlegreyaSans-Bold", fixedSize: layout.size(21) * textScale))
        }
        .accessibilityElement(children: .combine)
    }

    private func settingsButton(_ layout: LibraryLayout) -> some View {
        Button { showingSettings = true } label: {
            Label("Menu", systemImage: "line.3.horizontal")
                .font(.system(size: layout.size(13) * textScale, weight: .medium))
                .foregroundStyle(theme.ink)
                .padding(.horizontal, layout.size(4))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityHint("Opens settings and app information.")
        .buttonStyle(.plain)
    }

    private func importButton(_ layout: LibraryLayout) -> some View {
        Button { importing = true } label: {
            Label("Import", systemImage: "plus")
                .font(.system(size: layout.size(13) * textScale, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, layout.size(12))
                .padding(.vertical, layout.size(10))
                .frame(maxWidth: .infinity, minHeight: max(44, layout.size(48)))
                .foregroundStyle(.white)
                .background(PaperFinchTheme.rust, in: RoundedRectangle(cornerRadius: layout.size(12)))
        }
        .buttonStyle(.plain)
    }

    private func scanButton(_ layout: LibraryLayout) -> some View {
        Button {
            scanning = true
        } label: {
            Label("Scan", systemImage: "doc.viewfinder")
                .font(.system(size: layout.size(13) * textScale, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, layout.size(12))
                .padding(.vertical, layout.size(10))
                .frame(maxWidth: .infinity, minHeight: max(44, layout.size(48)))
                .foregroundStyle(theme.ink)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: layout.size(12)))
                .overlay {
                    RoundedRectangle(cornerRadius: layout.size(12))
                        .strokeBorder(theme.secondary.opacity(0.35))
                }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Scan a paper document.")
    }

    private func emptyLibrary(_ layout: LibraryLayout) -> some View {
        VStack(spacing: layout.size(6)) {
            PaperFinchIllustration(ink: theme.ink)
                .frame(width: layout.size(95), height: layout.size(80))
            Text("A clear desk")
                .font(.custom("AlegreyaSans-Bold", fixedSize: layout.size(22) * textScale))
            Text("Import a PDF or Word document, or scan paper, to begin.")
                .font(.system(size: layout.size(12) * textScale))
                .foregroundStyle(theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: layout.size(225) * textScale)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, layout.size(15))
    }

    private func documentRow(_ document: DocumentRecord, layout: LibraryLayout) -> some View {
        HStack(spacing: layout.size(12)) {
            Image(systemName: "doc.text")
                .font(.system(size: layout.size(20) * textScale))
                .foregroundStyle(theme.tint)
                .frame(width: layout.size(38), height: layout.size(44))
                .background(theme.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: layout.size(9)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: layout.size(5)) {
                Text(document.name)
                    .font(.system(size: layout.size(13) * textScale, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: layout.size(6)) {
                    Text(document.createdAt, format: .dateTime.year().month(.abbreviated).day())
                        .foregroundStyle(theme.secondary)
                    if document.signedAt != nil {
                        Label("Signed", systemImage: "checkmark.seal")
                            .foregroundStyle(theme.tint)
                    }
                }
                .font(.system(size: layout.size(11) * textScale))
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, layout.size(12))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func documentActions(_ document: DocumentRecord) -> some View {
        Button("Rename", systemImage: "pencil") {
            newName = document.name
            renaming = document
        }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = document }
    }

    private func rename() {
        guard let document = renaming else { return }
        renaming = nil
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        document.name = String(trimmed.prefix(120))
        do { try context.save() } catch {
            context.rollback()
            self.error = error.localizedDescription
        }
    }

    private func delete() {
        guard let document = deleting else { return }
        deleting = nil
        do {
            // Files go first: if anything fails the record stays visible and delete can be retried.
            try DocumentStore.removeFiles(for: document.id)
            context.delete(document)
            try context.save()
        } catch {
            context.rollback()
            self.error = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let fileExtension = url.pathExtension.lowercased()
        let source: UsageEvent.Source = WordConverter.fileExtensions.contains(fileExtension) ? .word : .pdf
        do {
            try readFile(url, fileExtension: fileExtension, source: source)
        } catch {
            analytics.record(.importFailed(source, .init(error)))
            throw error
        }
    }

    private func readFile(_ url: URL, fileExtension: String, source: UsageEvent.Source) throws {
        guard source == .word else {
            try ingest(Data(contentsOf: url), name: url.lastPathComponent, source: source)
            return
        }
        // Checked before reading so an oversized file is never loaded into memory.
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > WordConverter.maximumBytes {
            throw WordConversionError.tooLarge
        }
        let data = try Data(contentsOf: url)
        let name = url.deletingPathExtension().lastPathComponent + ".pdf"
        conversionTask = Task {
            do {
                let pdf = try await WordConverter.pdf(from: data, fileExtension: fileExtension)
                try Task.checkCancellation()
                converted = ConvertedDocument(name: name, data: pdf)
            } catch is CancellationError {
            } catch {
                analytics.record(.importFailed(.word, .init(error)))
                self.error = error.localizedDescription
            }
            conversionTask = nil
        }
    }

    private func ingest(_ data: Data, name: String, source: UsageEvent.Source) throws {
        let record = try DocumentStore.save(data, name: name)
        try insert(record, source: source)
    }

    private func insert(_ record: DocumentRecord, source: UsageEvent.Source) throws {
        context.insert(record)
        do { try context.save() } catch {
            context.rollback()
            try DocumentStore.cleanupAfterFailedSave(at: DocumentStore.url(for: record.id), underlying: error)
            throw error
        }
        path = [record.id]
        analytics.record(.documentAdded(source))
    }

    private func processScan(_ scan: ScanSession) {
        scannedPages = 0
        totalScanPages = scan.pages.count
        scanTask = Task {
            do {
                let file = try await ScanPDFRenderer.render(pageCount: scan.pages.count) { index in
                    try await scan.renderedPage(index)
                } progress: { completed, _ in
                    scannedPages = completed
                }
                let worker = Task.detached(priority: .userInitiated) { try DocumentStore.prepareScan(file) }
                let prepared = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                do {
                    try Task.checkCancellation()
                } catch {
                    try DocumentStore.cleanupAfterFailedSave(at: DocumentStore.url(for: prepared.id), underlying: error)
                    throw error
                }
                try insert(DocumentRecord(id: prepared.id, name: "Scanned document.pdf",
                                          originalHash: prepared.originalHash), source: .scan)
            } catch is CancellationError {
            } catch {
                analytics.record(.importFailed(.scan, .init(error)))
                self.error = error.localizedDescription
            }
            do { try scan.discard() } catch { self.error = error.localizedDescription }
            scanTask = nil
        }
    }

    private func handleScanDismissal() {
        if let failure = scanCleanupFailure {
            scanCleanupFailure = nil
            error = failure.localizedDescription
        }
        guard let scan = pendingScan else { return }
        pendingScan = nil
        processScan(scan)
    }
}
