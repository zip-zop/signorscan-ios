import Foundation

/// The single signed version of a document, kept beside (never over) its original.
/// The PDF and the values that produced it are swapped together so they cannot disagree.
struct SignedCopy: Sendable {
    let data: Data
    let items: [PlacedItem]
}

enum SignedCopyStore {
    private static let pdfName = "Signed.pdf"
    private static let itemsName = "items.json"

    static func directory(for id: UUID, in root: URL? = nil) throws -> URL {
        try (root ?? DocumentStore.root()).appendingPathComponent("\(id.uuidString).signed", isDirectory: true)
    }

    static func load(_ id: UUID, in root: URL? = nil) throws -> SignedCopy? {
        let folder = try directory(for: id, in: root)
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let data = try Data(contentsOf: folder.appendingPathComponent(pdfName))
        let items = try JSONDecoder().decode([PlacedItem].self,
                                             from: Data(contentsOf: folder.appendingPathComponent(itemsName)))
        return SignedCopy(data: data, items: items)
    }

    static func save(_ copy: SignedCopy, for id: UUID, in root: URL? = nil) throws {
        try Task.checkCancellation()
        let folder = try directory(for: id, in: root)
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent(".\(id.uuidString).staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do {
            try copy.data.write(to: staging.appendingPathComponent(pdfName), options: [.completeFileProtection])
            try JSONEncoder().encode(copy.items)
                .write(to: staging.appendingPathComponent(itemsName), options: [.completeFileProtection])
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: folder.path) {
                _ = try FileManager.default.replaceItemAt(folder, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: folder)
            }
        } catch {
            if FileManager.default.fileExists(atPath: staging.path) {
                try DocumentStore.cleanupAfterFailedSave(at: staging, underlying: error)
            }
            throw error
        }
    }

    static func remove(_ id: UUID, in root: URL? = nil) throws {
        let folder = try directory(for: id, in: root)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }
}
