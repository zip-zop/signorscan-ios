import Foundation
import SwiftData

@Model final class DocumentRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var originalHash: String
    var signedAt: Date?
    init(id: UUID, name: String, originalHash: String) {
        self.id = id
        self.name = name
        self.originalHash = originalHash
        self.createdAt = Date()
    }
}
