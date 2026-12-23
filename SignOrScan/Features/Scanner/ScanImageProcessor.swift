import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Vision

enum ScanFilter: String, CaseIterable, Identifiable, Sendable {
    case enhanced, original, blackAndWhite

    var id: String { rawValue }
    var title: String {
        switch self {
        case .enhanced: "Enhanced"
        case .original: "Original"
        case .blackAndWhite: "B&W"
        }
    }
}

/// How one captured photo becomes a page. The photo itself is never rewritten.
struct PageEdits: Equatable, Sendable {
    var quad = Quad.full
    var quarterTurns = 0
    var filter = ScanFilter.enhanced
}

enum ScanImageProcessor {
    static let maximumSide: CGFloat = 3000
    private static let context = CIContext()

    /// Writes an upright, size-capped JPEG of the photo and reports the detected page corners.
    static func store(_ data: Data, at url: URL) throws -> Quad {
        try Task.checkCancellation()
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            throw ScanError.unreadablePage
        }
        return try store(image, at: url)
    }

    static func store(_ image: CIImage, at url: URL) throws -> Quad {
        let extent = image.extent.standardized
        guard extent.width.isFinite, extent.height.isFinite, extent.width >= 1, extent.height >= 1 else {
            throw ScanError.unreadablePage
        }
        let scale = min(1, maximumSide / max(extent.width, extent.height))
        let upright = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: (extent.width * scale).rounded(.down),
                            height: (extent.height * scale).rounded(.down))
        guard let rendered = context.createCGImage(upright, from: bounds),
              let jpeg = context.jpegRepresentation(of: CIImage(cgImage: rendered),
                                                    colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                    options: [kCGImageDestinationLossyCompressionQuality
                                                        as CIImageRepresentationOption: 0.92])
        else { throw ScanError.renderFailed }
        try Task.checkCancellation()
        try jpeg.write(to: url, options: [.atomic, .completeFileProtection])
        return try detectPage(in: rendered) ?? .full
    }

    static func detectPage(in image: CGImage) throws -> Quad? {
        #if targetEnvironment(simulator)
        // The Simulator's document model returns unrelated shapes, so use plain rectangle detection there.
        let request = VNDetectRectanglesRequest()
        request.minimumSize = 0.3
        request.minimumAspectRatio = 0.3
        #else
        let request = VNDetectDocumentSegmentationRequest()
        #endif
        try VNImageRequestHandler(cgImage: image).perform([request])
        return quad(from: request.results?.first)
    }

    static func quad(from observation: VNRectangleObservation?) -> Quad? {
        guard let observation, observation.confidence > 0.6 else { return nil }
        func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 1 - point.y) }
        let quad = Quad(topLeft: flipped(observation.topLeft), topRight: flipped(observation.topRight),
                        bottomRight: flipped(observation.bottomRight), bottomLeft: flipped(observation.bottomLeft))
        return quad.isUsable && quad.area > 0.12 ? quad : nil
    }

    /// Applies crop and perspective, then the look, then rotation.
    static func render(_ source: URL, edits: PageEdits, maximumSide limit: CGFloat = maximumSide) throws -> CGImage {
        try Task.checkCancellation()
        guard var image = CIImage(contentsOf: source) else { throw ScanError.unreadablePage }
        let size = image.extent.size
        if edits.quad != .full {
            guard edits.quad.isUsable else { throw ScanError.renderFailed }
            func pixel(_ point: CGPoint) -> CGPoint {
                CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
            }
            let correction = CIFilter.perspectiveCorrection()
            correction.inputImage = image
            correction.topLeft = pixel(edits.quad.topLeft)
            correction.topRight = pixel(edits.quad.topRight)
            correction.bottomRight = pixel(edits.quad.bottomRight)
            correction.bottomLeft = pixel(edits.quad.bottomLeft)
            guard let output = correction.outputImage else { throw ScanError.renderFailed }
            image = output
        }
        switch edits.filter {
        case .original:
            break
        case .enhanced, .blackAndWhite:
            let enhancer = CIFilter.documentEnhancer()
            enhancer.inputImage = image
            enhancer.amount = 1
            if let output = enhancer.outputImage { image = output }
            if edits.filter == .blackAndWhite {
                let controls = CIFilter.colorControls()
                controls.inputImage = image
                controls.saturation = 0
                controls.contrast = 1.25
                if let output = controls.outputImage { image = output }
            }
        }
        let orientation: CGImagePropertyOrientation = switch ((edits.quarterTurns % 4) + 4) % 4 {
        case 1: .right
        case 2: .down
        case 3: .left
        default: .up
        }
        image = image.oriented(orientation)
        let extent = image.extent
        let scale = min(1, limit / max(extent.width, extent.height))
        image = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: max(1, (extent.width * scale).rounded(.down)),
                            height: max(1, (extent.height * scale).rounded(.down)))
        guard let result = context.createCGImage(image, from: bounds) else { throw ScanError.renderFailed }
        try Task.checkCancellation()
        return result
    }
}
