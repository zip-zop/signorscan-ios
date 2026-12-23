import Foundation

/// Signature, initials and name the user explicitly chose to remember on this device.
struct SavedProfile: Sendable, Equatable, Codable {
    var signature: CapturedSignature?
    var initials: CapturedSignature?
    var name: String?

    var isEmpty: Bool { signature == nil && initials == nil && name == nil }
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
