import Foundation

struct TypedSignature: Sendable, Equatable, Codable {
    var text: String
    var font: HandFont
}

/// What the user explicitly chose to remember on this device.
struct SavedProfile: Sendable, Equatable, Codable {
    var signature: CapturedSignature?
    var initials: CapturedSignature?
    var name: String?
    var typedSignature: TypedSignature?
    var typedInitials: TypedSignature?
    /// Anything else kept for reuse, newest first. Optional so earlier profiles still open.
    var texts: [String]?

    var savedTexts: [String] { texts ?? [] }

    var isEmpty: Bool {
        signature == nil && initials == nil && name == nil && typedSignature == nil && typedInitials == nil
            && savedTexts.isEmpty
    }

    mutating func remember(text: String) {
        texts = Array(([text] + savedTexts.filter { $0 != text }).prefix(30))
    }

    mutating func forget(text: String) {
        let remaining = savedTexts.filter { $0 != text }
        texts = remaining.isEmpty ? nil : remaining
    }
}

struct ProfileStore: Sendable {
    var directory: URL?

    private func fileURL() throws -> URL {
        let folder = try directory ?? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Profile", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("profile.json")
    }

    func load() throws -> SavedProfile {
        let url = try fileURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedProfile() }
        return try JSONDecoder().decode(SavedProfile.self, from: Data(contentsOf: url))
    }

    func save(_ profile: SavedProfile) throws {
        var url = try fileURL()
        if profile.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try JSONEncoder().encode(profile).write(to: url, options: [.atomic, .completeFileProtection])
        // A reusable signature should not leave the device through backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
