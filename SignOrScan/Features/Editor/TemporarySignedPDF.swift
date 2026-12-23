import Foundation

struct TemporarySignedPDF: Identifiable, Sendable {
    let id: UUID
    let directory: URL
    let url: URL

    static func create(data: Data, fileName: String = "Signed document.pdf",
                       in root: URL = FileManager.default.temporaryDirectory) throws -> TemporarySignedPDF {
        let id = UUID()
        let directory = root.appendingPathComponent("SignOrScan-\(id.uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return TemporarySignedPDF(id: id, directory: directory, url: url)
        } catch {
            do {
                try FileManager.default.removeItem(at: directory)
            } catch let cleanupError {
                throw CleanupFailure(underlying: error, cleanup: cleanupError)
            }
            throw error
        }
    }

    func remove() throws {
        try FileManager.default.removeItem(at: directory)
    }

    static func fileName(for documentName: String, signed: Bool) -> String {
        var base = documentName
        if base.lowercased().hasSuffix(".pdf") { base.removeLast(4) }
        base = base.components(separatedBy: CharacterSet(charactersIn: "/\\:\0").union(.newlines))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        base = String(base.prefix(80))
        if base.isEmpty || base.hasPrefix(".") { base = "Document" }
        return signed ? "\(base) (signed).pdf" : "\(base).pdf"
    }
}

struct CleanupFailure: LocalizedError {
    let underlying: Error
    let cleanup: Error

    var errorDescription: String? {
        "\(underlying.localizedDescription) Temporary-file cleanup also failed: \(cleanup.localizedDescription)"
    }
}
