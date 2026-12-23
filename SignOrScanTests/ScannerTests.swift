import CoreImage
import PDFKit
import Testing
import UIKit
import Vision
@testable import SignOrScan

private func quad(_ offset: CGFloat = 0) -> Quad {
    Quad(topLeft: CGPoint(x: 0.1 + offset, y: 0.1), topRight: CGPoint(x: 0.8 + offset, y: 0.12),
         bottomRight: CGPoint(x: 0.82 + offset, y: 0.9), bottomLeft: CGPoint(x: 0.08 + offset, y: 0.88))
}

/// A photo with a red top-left quadrant on the paper, and a dark desk around it.
private func deskPhoto() -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1000), format: format)
        .jpegData(withCompressionQuality: 0.95) { context in
            UIColor(white: 0.15, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 1000))
            UIColor.white.setFill()
            context.fill(CGRect(x: 100, y: 100, width: 600, height: 800))
            UIColor.red.setFill()
            context.fill(CGRect(x: 100, y: 100, width: 300, height: 400))
        }
}

private func color(_ image: CGImage, x: CGFloat, y: CGFloat) -> (red: Int, green: Int) {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.translateBy(x: -x * CGFloat(image.width), y: -(1 - y) * CGFloat(image.height))
    context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (Int(pixel[0]), Int(pixel[1]))
}

private func isRed(_ value: (red: Int, green: Int)) -> Bool { value.red > 150 && value.green < 100 }

@Test func quadRejectsCrossedOrTinyShapes() {
    #expect(Quad.full.isUsable)
    #expect(quad().isUsable)
    var crossed = quad()
    crossed.topLeft = CGPoint(x: 0.9, y: 0.95)
    #expect(!crossed.isUsable)
    var clamped = Quad.full
    clamped[0] = CGPoint(x: -1, y: 2)
    #expect(clamped.topLeft == CGPoint(x: 0, y: 1))
}

@Test func autoCaptureCountsDownThenWaitsForANewPage() {
    var tracker = AutoCaptureTracker()
    var time = 0.0
    func step(_ value: Quad?, after delta: Double = 0.1) -> AutoCaptureTracker.Status {
        time += delta
        return tracker.update(value, at: time)
    }
    #expect(step(quad()) == .holdStill(3))
    #expect(step(quad(0.005), after: 0.65) == .holdStill(2))
    #expect(step(quad(), after: 0.6) == .holdStill(1))
    #expect(step(quad(), after: 0.7) == .capture)
    // The same sheet left in place, even with a momentary dropout, is not scanned twice.
    for _ in 0..<30 { #expect(step(quad(0.01)) == .waitingForNextPage) }
    #expect(step(nil) == .waitingForNextPage)
    #expect(step(quad()) == .waitingForNextPage)
    // Removing the page re-arms capture.
    #expect(step(nil) == .waitingForNextPage)
    #expect(step(nil, after: 0.5) == .searching)
    #expect(step(quad()) == .holdStill(3))
}

@Test func resumingTheCameraDoesNotRecaptureTheSamePage() {
    var tracker = AutoCaptureTracker()
    tracker.didCapture(quad())
    tracker.resume()
    #expect(tracker.update(quad(), at: 100) == .waitingForNextPage)
}

@Test func movingThePageRestartsTheCountdown() {
    var tracker = AutoCaptureTracker()
    #expect(tracker.update(quad(), at: 0) == .holdStill(3))
    #expect(tracker.update(quad(), at: 1.3) == .holdStill(1))
    #expect(tracker.update(quad(0.1), at: 1.9) == .holdStill(3))
}

@Test func cropMapsTopLeftCoordinatesAndRotates() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SignOrScan-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("photo.jpg")
    _ = try ScanImageProcessor.store(deskPhoto(), at: source)
    let paper = Quad(topLeft: CGPoint(x: 0.125, y: 0.1), topRight: CGPoint(x: 0.875, y: 0.1),
                     bottomRight: CGPoint(x: 0.875, y: 0.9), bottomLeft: CGPoint(x: 0.125, y: 0.9))

    let cropped = try ScanImageProcessor.render(source, edits: PageEdits(quad: paper, filter: .original))
    #expect(abs(cropped.width - 600) <= 2 && abs(cropped.height - 800) <= 2)
    #expect(isRed(color(cropped, x: 0.25, y: 0.25)))
    #expect(!isRed(color(cropped, x: 0.75, y: 0.75)))

    let turned = try ScanImageProcessor.render(source, edits: PageEdits(quad: paper, quarterTurns: 1,
                                                                        filter: .original))
    #expect(abs(turned.width - 800) <= 2 && abs(turned.height - 600) <= 2)
    #expect(isRed(color(turned, x: 0.75, y: 0.25)))
}

@Test func visionCornersMapToTopLeftCoordinates() throws {
    let observation = VNRectangleObservation(requestRevision: 1, topLeft: CGPoint(x: 0.1, y: 0.9),
                                             topRight: CGPoint(x: 0.8, y: 0.85),
                                             bottomRight: CGPoint(x: 0.85, y: 0.2),
                                             bottomLeft: CGPoint(x: 0.15, y: 0.15))
    let mapped = try #require(ScanImageProcessor.quad(from: observation))
    let expected = Quad(topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.8, y: 0.15),
                        bottomRight: CGPoint(x: 0.85, y: 0.8), bottomLeft: CGPoint(x: 0.15, y: 0.85))
    #expect(mapped.distance(to: expected) < 0.001)
    #expect(ScanImageProcessor.quad(from: nil) == nil)
}

@Test @MainActor func sessionPagesBecomeAPDFAndCleanUp() async throws {
    let scan = try ScanSession()
    let folder = scan.directory
    try await scan.add(photo: deskPhoto())
    try await scan.add(photo: deskPhoto())
    let first = try #require(scan.pages.first)
    #expect(first.edits.quad == first.detected)
    var edits = first.edits
    edits.quad = .full
    edits.quarterTurns = 1
    try await scan.update(first.id, edits: edits)

    let file = try await ScanPDFRenderer.render(pageCount: scan.pages.count) { index in
        try await scan.renderedPage(index)
    } progress: { _, _ in }
    let document = try #require(PDFDocument(url: file.url))
    #expect(document.pageCount == 2)
    let landscape = try #require(document.page(at: 0)).bounds(for: .mediaBox)
    #expect(landscape.width > landscape.height)
    try file.remove()

    try scan.delete(first.id)
    #expect(scan.pages.count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    try scan.discard()
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@Test @MainActor func cancelledCaptureAddsNoPage() async throws {
    let scan = try ScanSession()
    defer { try? scan.discard() }
    let photo = deskPhoto()
    let task = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        try await scan.add(photo: photo)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(scan.pages.isEmpty)
    #expect(!scan.isProcessing)
}

@Test @MainActor func unreadablePhotoIsReported() async throws {
    let scan = try ScanSession()
    defer { try? scan.discard() }
    await #expect(throws: ScanError.self) { try await scan.add(photo: Data("not an image".utf8)) }
    #expect(scan.pages.isEmpty)
}
