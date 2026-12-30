import SwiftUI

struct ValueEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    @State private var remember: Bool
    @FocusState private var focused: Bool
    let request: ValueRequest
    let suggestions: [String]
    let onReuse: (String) -> Void
    let onSave: (String, Bool) -> Void

    init(request: ValueRequest, remembered: Bool, suggestions: [String],
         onReuse: @escaping (String) -> Void, onSave: @escaping (String, Bool) -> Void) {
        self.request = request
        self.suggestions = suggestions
        self.onReuse = onReuse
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
                Section {
                    TextField(title, text: $value)
                        .focused($focused)
                        .textContentType(request.kind == .name ? .name : nil)
                        .submitLabel(.done)
                        .onSubmit(save)
                    if request.kind == .name || request.kind == .text {
                        Toggle("Remember on this device", isOn: $remember)
                    }
                }
                if !suggestions.isEmpty {
                    Section("Saved") {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                onReuse(suggestion)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .serifNavigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save).disabled(trimmed.isEmpty)
                }
            }
            // With saved values to choose from, the keyboard waits until it is wanted.
            .onAppear { focused = suggestions.isEmpty }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(String(trimmed.prefix(120)), remember)
        dismiss()
    }
}
