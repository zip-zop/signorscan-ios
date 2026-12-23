import PencilKit
import SwiftUI

struct SignatureCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()
    @State private var hasSignature = false
    @State private var remember: Bool
    @State private var error: String?
    let title: String
    let onSave: (CapturedSignature, Bool) -> Void

    init(title: String, remembered: Bool, onSave: @escaping (CapturedSignature, Bool) -> Void) {
        self.title = title
        self.onSave = onSave
        _remember = State(initialValue: remembered)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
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
                Toggle("Remember on this device", isOn: $remember)
                Spacer()
            }
            .padding()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        do {
                            onSave(try CapturedSignature(drawing: canvas.drawing), remember)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .disabled(!hasSignature)
                }
            }
            .alert("Signature error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(hasSignature)
    }
}
