import SwiftUI
import SwiftData

@main
struct SignOrScanApp: App {
    var body: some Scene {
        WindowGroup { LibraryView() }
            .modelContainer(for: DocumentRecord.self)
    }
}
