import SwiftUI

/// Public pages published from the repository's site folder.
enum AppLinks {
    static let privacyPolicy = URL(string: "https://zip-zop.github.io/signorscan-ios/privacy.html")!
    static let support = URL(string: "https://zip-zop.github.io/signorscan-ios/support.html")!
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var showingSavedDetails = false
    private let analytics = Analytics.shared

    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        NavigationStack {
            List {
                Section("Preferences") {
                    Button {
                        showingSavedDetails = true
                    } label: {
                        settingsLabel("Saved details", symbol: "signature")
                    }

                    Picker(selection: $appearance) {
                        Text("System").tag(AppAppearance.system)
                        Text("Light").tag(AppAppearance.light)
                        Text("Dark").tag(AppAppearance.dark)
                    } label: {
                        settingsLabel("Appearance", symbol: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.navigationLink)

                    if analytics.isAvailable {
                        Toggle(isOn: Binding(get: { analytics.consent == .allowed },
                                             set: { analytics.setAllowed($0) })) {
                            settingsLabel("Share anonymous usage", symbol: "chart.bar")
                        }
                    }
                }
                .listRowBackground(theme.surface)

                Section("Information") {
                    NavigationLink {
                        PrivacyAndDataView()
                    } label: {
                        settingsLabel("Privacy & data", symbol: "hand.raised")
                    }
                    NavigationLink {
                        FAQView()
                    } label: {
                        settingsLabel("FAQ", symbol: "questionmark.circle")
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        settingsLabel("About", symbol: "info.circle")
                    }
                }
                .listRowBackground(theme.surface)
            }
            .paperFinchList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingSavedDetails) {
                SavedDetailsView()
            }
        }
    }

    private func settingsLabel(_ title: String, symbol: String) -> some View {
        Label {
            Text(title).foregroundStyle(theme.ink)
        } icon: {
            Image(systemName: symbol).foregroundStyle(theme.tint)
        }
    }
}

private struct PrivacyAndDataView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        List {
            Section("On this device") {
                Text("SignOrScan processes documents on your device. The app does not require an account or upload documents to a service.")
                Text("Word documents are converted to PDF on your device. SignOrScan keeps that PDF, not the Word file.")
                Text("Your original PDF, signed copy, and editing values are stored with your documents. Device backups may include them.")
            }
            .listRowBackground(theme.surface)
            if Analytics.shared.isAvailable {
                Section("Usage sharing") {
                    Text("Off unless you agree. When on, the app sends TelemetryDeck counts of documents added, signed and shared, whether blanks were found, and why an import failed, with a random ID and the app and iOS versions. Never documents, file names or anything you type.")
                }
                .listRowBackground(theme.surface)
            }
            Section("Saved details") {
                Text("A signature, initials, name, or other text is saved for reuse only when you choose “Remember on this device” or add it under Saved details. Saved details are excluded from device backups.")
                Text("You can clear saved details in Settings. This does not remove them from documents you have already signed.")
            }
            .listRowBackground(theme.surface)
            Section("Sharing and temporary files") {
                Text("When you share a document, the app or person you choose receives a copy. Their handling of that copy is outside SignOrScan.")
                Text("Scanning and sharing use temporary files that are normally removed after use. An unexpected interruption can leave temporary files on the device.")
            }
            .listRowBackground(theme.surface)
            Section {
                Link("Read the privacy policy", destination: AppLinks.privacyPolicy)
            }
            .listRowBackground(theme.surface)
        }
        .paperFinchList()
        .navigationTitle("Privacy & data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FAQView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        List {
            Section("Can I open Word files?") {
                Text("Yes, .docx and .doc files are converted to PDF on your device. Fonts and layout can change and some content can be left out, so compare the preview with your original. Linked online images are not loaded.")
            }
            .listRowBackground(theme.surface)
            Section("Does signing change my original?") {
                Text("No. SignOrScan keeps the original and saves a separate signed copy. You can view and share either version.")
            }
            .listRowBackground(theme.surface)
            Section("Can someone edit my signature?") {
                Text("Signatures and text are saved as editable PDF annotations. A compatible PDF app may be able to change or remove them.")
            }
            .listRowBackground(theme.surface)
            Section("Is this a certificate-based digital signature?") {
                Text("No. SignOrScan adds a visual signature; it does not verify identity or create a certificate-based digital signature.")
            }
            .listRowBackground(theme.surface)
            Section("Why was a blank missed?") {
                Text("Field detection is approximate and can miss or misidentify blanks. You can add a signature, date, name, initials, or text by tapping elsewhere on the page.")
            }
            .listRowBackground(theme.surface)
            Section("How do I remove a saved signature?") {
                Text("Open Settings, choose Saved details, and clear the signature. This does not change documents you already signed.")
            }
            .listRowBackground(theme.surface)
            Section {
                Link("Contact support", destination: AppLinks.support)
            }
            .listRowBackground(theme.surface)
        }
        .paperFinchList()
        .navigationTitle("FAQ")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var theme: PaperFinchTheme { PaperFinchTheme(colorScheme: colorScheme) }

    var body: some View {
        List {
            Section {
                Text("SignOrScan")
                    .font(.headline)
                Text("Scan, fill, and sign documents on your device.")
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(theme.surface)
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Section {
                    LabeledContent("Version", value: version)
                }
                .listRowBackground(theme.surface)
            }
            Section("Typography") {
                Text("Alegreya Sans is licensed under the SIL Open Font License, Version 1.1.")
            }
            .listRowBackground(theme.surface)
        }
        .paperFinchList()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension View {
    func paperFinchList() -> some View {
        modifier(PaperFinchListStyle())
    }
}

private struct PaperFinchListStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let theme = PaperFinchTheme(colorScheme: colorScheme)
        content
            .scrollContentBackground(.hidden)
            .background(theme.background.ignoresSafeArea())
            .tint(theme.tint)
            .toolbarBackground(theme.surface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
