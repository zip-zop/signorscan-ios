import PDFKit
import SwiftData
import SwiftUI

enum HighlightColor: String, CaseIterable, Identifiable {
    case yellow = "FFD43B", blue = "69B5FF", green = "69D99A", pink = "FF8FBB", purple = "C9A0FF"

    var id: String { rawValue }
    var title: String { String(describing: self).capitalized }

    var uiColor: UIColor {
        let value = UInt32(rawValue, radix: 16) ?? 0xFFD43B
        return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                       green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

struct DocumentEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Query private var records: [DocumentRecord]
    @State private var model: EditorModel
    @State private var shareFile: TemporarySignedPDF?
    @State private var showingStyle = false
    @State private var confirmingLeave = false
    @AppStorage("showSignatureSuggestions") private var showHighlights = true
    @AppStorage("signatureSuggestionColor") private var highlightHex = HighlightColor.yellow.rawValue

    init(id: UUID) {
        _records = Query(filter: #Predicate<DocumentRecord> { $0.id == id })
        _model = State(initialValue: EditorModel(id: id))
    }

    private var documentName: String { records.first?.name ?? "Document" }
    private var highlightColor: HighlightColor { HighlightColor(rawValue: highlightHex) ?? .yellow }
    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView("Opening PDF…")
            case .failed:
                ContentUnavailableView("Unable to open document", systemImage: "doc",
                                       description: Text("Return to the library and try again."))
            case .editing:
                editor
            case .viewing:
                viewer
            }
        }
        .navigationTitle(documentName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(theme.surface, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .background(theme.background.ignoresSafeArea())
        .navigationBarBackButtonHidden(model.phase == .editing && model.hasUnsavedChanges)
        .toolbar {
            if model.phase == .editing && model.hasUnsavedChanges {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back", systemImage: "chevron.left") { confirmingLeave = true }
                }
            }
            if model.phase == .editing {
                ToolbarItem(placement: .topBarTrailing) { highlightMenu }
            }
            if model.phase == .viewing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { model.beginEditing() }
                }
            }
        }
        .confirmationDialog("Save your changes?", isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button("Save signed copy") {
                Task {
                    if await save() { dismiss() }
                }
            }
            Button("Discard changes", role: .destructive) {
                model.discardChanges()
                dismiss()
            }
            Button("Keep editing", role: .cancel) {}
        }
        .task { await model.load() }
        .task(id: model.phase == .editing || model.phase == .viewing) {
            if model.phase == .editing || model.phase == .viewing { await model.detectFields() }
        }
        .sheet(item: $model.request) { request in
            if request.kind.usesInk {
                SignatureCaptureView(title: "Add \(request.kind.title.lowercased())",
                                     remembered: model.isRemembered(request.kind),
                                     suggestion: typedSuggestion(for: request.kind),
                                     currentText: request.currentText) { content, font, remember in
                    model.provide(content, font: font, remember: remember, for: request)
                }
            } else {
                ValueEntryView(request: request,
                               remembered: request.kind == .text
                                   ? model.profile.savedTexts.contains(request.currentText)
                                   : model.isRemembered(request.kind),
                               suggestions: model.suggestions(for: request.kind),
                               onReuse: { model.reuse($0, for: request) }) { value, remember in
                    model.provide(.text(value), remember: remember, for: request)
                }
            }
        }
        .sheet(item: $shareFile) { file in
            ShareSignedPDF(file: file) { completed, shareError in
                if completed { model.didShare() }
                do {
                    try file.remove()
                } catch {
                    model.report(shareError.map { CleanupFailure(underlying: $0, cleanup: error) } ?? error)
                    return
                }
                if let shareError { model.report(shareError) }
            }
        }
        .alert("Document error", isPresented: Binding(get: { model.error != nil },
                                                      set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    // MARK: Editing

    private var editor: some View {
        Group {
            if let document = model.document {
                FillPDFView(model: model, document: document, items: model.items, selection: model.selection,
                            fields: model.fields, openFields: model.fields.filter { !model.isFilled($0) },
                            highlightColor: showHighlights ? highlightColor.uiColor : nil,
                            scrollTarget: model.scrollTarget)
                    .allowsHitTesting(!model.isSaving)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .safeAreaInset(edge: .top, spacing: 0) { fillToolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) { editorBar }
    }

    private var fillToolbar: some View {
        HStack(spacing: 0) {
            ForEach(FieldKind.allCases) { kind in
                Button {
                    model.addFromToolbar(kind)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: kind.symbol).font(.system(size: 19))
                            .frame(height: 22)
                        Text(kind.title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Add \(kind.title.lowercased())")
            }
        }
        .disabled(model.isSaving)
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(theme.surface)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var highlightMenu: some View {
        Menu {
            Toggle("Highlight fields", isOn: $showHighlights)
            Picker("Highlight color", selection: $highlightHex) {
                ForEach(HighlightColor.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .disabled(!showHighlights)
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(showHighlights ? Color(uiColor: highlightColor.uiColor) : .clear)
                    .stroke(.secondary, lineWidth: 1)
                    .frame(width: 18, height: 12)
                Text("Highlights").font(.subheadline)
            }
        }
        .accessibilityLabel("Field highlight settings")
    }

    private var editorBar: some View {
        footer {
            if let item = model.selectedItem { selectionControls(item) }
            Button {
                Task { await save() }
            } label: {
                Group {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Label(model.items.isEmpty && model.hasSignedCopy ? "Remove signed copy" : "Done",
                              systemImage: "checkmark")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(PaperFinchTheme.rust)
            .controlSize(.large)
            .disabled(model.isSaving || (model.items.isEmpty && !model.hasSignedCopy))
            if model.selectedItem == nil { footnote(hint) }
        }
    }

    private func selectionControls(_ item: PlacedItem) -> some View {
        VStack(spacing: 10) {
            if showingStyle { styleControls(item) }
            if case .text = item.content { fontPicker(item) }
            HStack(spacing: 12) {
                Button(item.kind.usesInk ? "Redraw" : "Edit",
                       systemImage: item.kind.usesInk ? "pencil.and.scribble" : "pencil") {
                    model.edit(item.id)
                }
                Spacer(minLength: 0)
                Button {
                    showingStyle.toggle()
                } label: {
                    Label("Style", systemImage: showingStyle ? "chevron.down" : "slider.horizontal.3")
                }
                .accessibilityHint("Thickness and opacity")
                Spacer(minLength: 0)
                Button("Delete", systemImage: "trash", role: .destructive) { model.delete(item.id) }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 36)
            }
        }
    }

    private func fontPicker(_ item: PlacedItem) -> some View {
        let options: [HandFont?] = (item.isTypedSignature ? [] : [nil]) + HandFont.allCases
        let current = item.handwritten == true ? item.font ?? .casual : nil
        return HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                Button {
                    model.setFont(option, for: item.id)
                } label: {
                    Text(option?.title ?? "Typed")
                        .font(option.map { .custom($0.fontName, size: 17) } ?? .subheadline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(option == current ? theme.surface : theme.ink)
                        .background(option == current ? theme.ink : theme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option?.title ?? "Typed") font")
                .accessibilityAddTraits(option == current ? .isSelected : [])
            }
        }
    }

    private func styleControls(_ item: PlacedItem) -> some View {
        let isDrawn = if case .ink = item.content { true } else { false }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Thickness").font(.caption)
                Picker("Thickness", selection: Binding(
                    get: { isDrawn ? item.weight ?? .regular : item.weight == .bold ? .bold : .regular },
                    set: { model.setWeight($0, for: item.id) })) {
                    // Fonts can be made bolder but not thinner.
                    ForEach(isDrawn ? InkWeight.allCases : [.regular, .bold]) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            GridRow {
                Text("Opacity").font(.caption)
                Picker("Opacity", selection: Binding(get: { item.opacity ?? 1 },
                                                     set: { model.setOpacity($0, for: item.id) })) {
                    ForEach([1, 0.75, 0.5], id: \.self) { Text($0, format: .percent).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private func typedSuggestion(for kind: FieldKind) -> String {
        guard let name = model.suggestions(for: .name).first else { return "" }
        return kind == .initials ? String(name.split(separator: " ").compactMap(\.first)) : name
    }

    private var hint: String {
        if model.isDetecting { return "Looking for fields… you can also tap anywhere." }
        if !model.items.isEmpty { return "Tap Done to save your signed copy." }
        if model.fields.isEmpty { return "Tap anywhere on the page to add something." }
        return showHighlights ? "Tap a highlighted field, or anywhere else." : "Tap a field or anywhere on the page."
    }

    @discardableResult
    private func save() async -> Bool {
        guard await model.save() else { return false }
        if let record = records.first {
            record.signedAt = model.hasSignedCopy ? Date() : nil
            do {
                try context.save()
            } catch {
                context.rollback()
                model.report(error)
                return false
            }
        }
        return true
    }

    // MARK: Viewing

    private var viewer: some View {
        Group {
            if let data = model.version == .signed ? model.signedData : model.original {
                PDFReaderView(data: data,
                              fields: model.version == .signed ? model.fields : [],
                              highlightColor: showHighlights ? highlightColor.uiColor : nil)
                    .id(model.version)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 14) {
                Picker("Version", selection: $model.version) {
                    Text("Signed").tag(EditorModel.Version.signed)
                    Text("Original").tag(EditorModel.Version.original)
                }
                .pickerStyle(.segmented)
                if model.version == .signed { highlightMenu }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(theme.surface)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer {
                Button {
                    shareFile = model.shareFile(documentName: documentName)
                } label: {
                    Label(model.version == .signed ? "Share signed copy" : "Share original",
                          systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(PaperFinchTheme.rust)
                .controlSize(.large)
                footnote(viewerNote)
            }
        }
    }

    private var viewerNote: String {
        guard model.version == .signed else { return "Your original, unchanged." }
        let note = "Visible signature, not a certificate-based digital signature."
        guard showHighlights, !model.fields.isEmpty else { return note }
        return note + "\nHighlights are only a guide and aren't included when you share."
    }

    private func footer(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 8) { content() }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .background(theme.background.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Divider() }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(theme.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PDFReaderView: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let data: Data
    var fields: [FormField] = []
    var highlightColor: UIColor?

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayBox = .cropBox
        view.displayMode = .singlePageContinuous
        let document = PDFDocument(data: data)
        document?.lockFormWidgets()
        view.document = document
        view.backgroundColor = UIColor(PaperFinchTheme(colorScheme: colorScheme).pdfBackground)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.backgroundColor = UIColor(PaperFinchTheme(colorScheme: colorScheme).pdfBackground)
        // Marks go on this on-screen copy only; sharing uses the saved bytes.
        guard let document = view.document else { return }
        context.coordinator.highlighter.update(fields, color: highlightColor, in: document)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var highlighter = FieldHighlighter()
    }
}

extension PDFDocument {
    /// Stops PDFKit from editing form fields on screen; such edits would not reach the saved copy.
    func lockFormWidgets() {
        for index in 0..<pageCount {
            for annotation in page(at: index)?.annotations ?? [] where annotation.type == "Widget" {
                annotation.isReadOnly = true
            }
        }
    }
}

private struct ShareSignedPDF: UIViewControllerRepresentable {
    let file: TemporarySignedPDF
    let completion: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            completion(completed, error)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
