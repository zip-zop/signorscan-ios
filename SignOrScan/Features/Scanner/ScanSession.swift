import CoreImage
import Foundation
import Observation
import UIKit

/// The pages of one scanning session. Photos live in a protected temporary folder, not in memory,
/// so there is no page limit.
@Observable @MainActor
final class ScanSession {
    struct Page: Identifiable {
        let id = UUID()
        let source: URL
        let detected: Quad
        var edits: PageEdits
        var preview: UIImage
    }

    private(set) var pages: [Page] = []
    private(set) var isProcessing = false
    @ObservationIgnored let directory: URL

    init(root: URL = FileManager.default.temporaryDirectory) throws {
        directory = root.appendingPathComponent("SignOrScan-capture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
    }

    func add(photo data: Data) async throws {
        try await add { try ScanImageProcessor.store(data, at: $0) }
    }

    /// Pages that are already cropped, such as ones from Apple's scanner.
    func add(cropped image: CGImage, orientation: CGImagePropertyOrientation) async throws {
        try await add { url in
            _ = try ScanImageProcessor.store(CIImage(cgImage: image).oriented(orientation), at: url)
            return .full
        }
    }

    private func add(_ store: @escaping @Sendable (URL) throws -> Quad) async throws {
        isProcessing = true
        defer { isProcessing = false }
        let source = directory.appendingPathComponent("\(UUID().uuidString).jpg")
        let worker = Task.detached(priority: .userInitiated) { () throws -> (Quad, CGImage) in
            let quad = try store(source)
            return (quad, try ScanImageProcessor.render(source, edits: PageEdits(quad: quad), maximumSide: 1400))
        }
        let (quad, preview) = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        pages.append(Page(source: source, detected: quad, edits: PageEdits(quad: quad),
                          preview: UIImage(cgImage: preview)))
    }

    func update(_ id: UUID, edits: PageEdits) async throws {
        guard let page = pages.first(where: { $0.id == id }) else { return }
        let source = page.source
        let preview = try await Task.detached(priority: .userInitiated) {
            try ScanImageProcessor.render(source, edits: edits, maximumSide: 1400)
        }.value
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[index].edits = edits
        pages[index].preview = UIImage(cgImage: preview)
    }

    func delete(_ id: UUID) throws {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        try FileManager.default.removeItem(at: pages[index].source)
        pages.remove(at: index)
    }

    /// Full-resolution output for one page, rendered only when the PDF is being written.
    func renderedPage(_ index: Int) async throws -> ScanPage {
        guard pages.indices.contains(index) else { throw ScanError.unreadablePage }
        let page = pages[index]
        let source = page.source, edits = page.edits
        let worker = Task.detached(priority: .userInitiated) {
            ScanPage(image: try ScanImageProcessor.render(source, edits: edits))
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    func discard() throws {
        pages = []
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}
