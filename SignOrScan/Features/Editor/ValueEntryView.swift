import SwiftUI

struct ValueEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    @State private var remember: Bool
    @FocusState private var focused: Bool
    let request: ValueRequest
    let onSave: (String, Bool) -> Void

    init(request: ValueRequest, remembered: Bool, onSave: @escaping (String, Bool) -> Void) {
        self.request = request
        self.onSave = onSave
        _value = State(initialValue: request.currentText)
        _remember = State(initialValue: remembered)
    }

    private var title: String {
        switch request.kind {
        case .name: "Your name"
        case .date: "Date"
        default: request.label.isEmpty ? "Add text" : request.label
        }
    }

    private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField(title, text: $value)
                    .focused($focused)
                    .textContentType(request.kind == .name ? .name : nil)
                    .submitLabel(.done)
                    .onSubmit(save)
                if request.kind == .name {
                    Toggle("Remember on this device", isOn: $remember)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save).disabled(trimmed.isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(String(trimmed.prefix(120)), remember)
        dismiss()
    }
}
