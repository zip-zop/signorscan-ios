import PencilKit
import SwiftUI

struct SignatureCaptureView: View {
    private enum Mode { case draw, type }

    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()
    @State private var hasSignature = false
    @State private var remember: Bool
    @State private var mode: Mode
    @State private var typed: String
    @State private var font = HandFont.script
    @State private var error: String?
    let title: String
    let onSave: (PlacedItem.Content, HandFont?, Bool) -> Void

    /// `suggestion` prefills the typed option; `currentText` reopens an already typed signature.
    init(title: String, remembered: Bool, suggestion: String, currentText: String,
         onSave: @escaping (PlacedItem.Content, HandFont?, Bool) -> Void) {
        self.title = title
        self.onSave = onSave
        _remember = State(initialValue: remembered)
        _mode = State(initialValue: currentText.isEmpty ? .draw : .type)
        _typed = State(initialValue: currentText.isEmpty ? suggestion : currentText)
    }

    private var trimmed: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isReady: Bool { mode == .draw ? hasSignature : !trimmed.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Method", selection: $mode) {
                    Text("Draw").tag(Mode.draw)
                    Text("Type").tag(Mode.type)
                }
                .pickerStyle(.segmented)
                if mode == .draw { drawing } else { typing }
                Toggle("Remember on this device", isOn: $remember)
                Spacer(minLength: 0)
            }
            .padding()
            .serifNavigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use", action: use).disabled(!isReady)
                }
            }
            .alert("Signature error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(hasSignature)
    }

    private var drawing: some View {
        Group {
            Text("Use your finger or Apple Pencil.")
                .foregroundStyle(.secondary)
            SignatureCanvas(canvas: canvas, hasSignature: $hasSignature)
                .frame(minHeight: 180, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.3)))
                .accessibilityLabel("Drawing area")
            Button("Clear") {
                canvas.drawing = PKDrawing()
                hasSignature = false
            }
            .disabled(!hasSignature)
        }
    }

    private var typing: some View {
        Group {
            TextField("Type it here", text: $typed)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            ForEach(HandFont.allCases) { option in
                Button {
                    font = option
                } label: {
                    Text(trimmed.isEmpty ? option.title : trimmed)
                        .font(.custom(option.fontName, size: 30))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .padding(.horizontal, 8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(font == option ? Color.accentColor : .secondary.opacity(0.3),
                                          lineWidth: font == option ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.title) style")
                .accessibilityAddTraits(font == option ? .isSelected : [])
            }
        }
    }

    private func use() {
        if mode == .type {
            onSave(.text(String(trimmed.prefix(60))), font, remember)
            dismiss()
            return
        }
        do {
            onSave(.ink(try CapturedSignature(drawing: canvas.drawing)), nil, remember)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
