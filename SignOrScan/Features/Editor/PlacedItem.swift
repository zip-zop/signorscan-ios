import CoreGraphics
import CoreText
import Foundation
import PencilKit

struct CapturedSignature: Sendable, Equatable, Codable {
    let strokes: [[CGPoint]]
    let aspectRatio: CGFloat
    let relativeLineWidth: CGFloat

    @MainActor
    init(drawing: PKDrawing) throws {
        let bounds = drawing.bounds
        guard !drawing.strokes.isEmpty, bounds.width > 0, bounds.height > 0 else {
            throw SigningError.emptySignature
        }
        var paths: [[CGPoint]] = []
        var widths: [CGFloat] = []
        for stroke in drawing.strokes {
            let points = stroke.path.interpolatedPoints(by: .distance(1)).map { point in
                let position = point.location.applying(stroke.transform)
                return CGPoint(x: min(max((position.x - bounds.minX) / bounds.width, 0), 1),
                               y: min(max((position.y - bounds.minY) / bounds.height, 0), 1))
            }
            if !points.isEmpty {
                paths.append(points)
                widths.append(stroke.path[0].size.width)
            }
        }
        guard !paths.isEmpty else { throw SigningError.emptySignature }
        self.strokes = paths
        self.aspectRatio = bounds.width / bounds.height
        self.relativeLineWidth = (widths.reduce(0, +) / CGFloat(widths.count)) / bounds.width
    }

    init(strokes: [[CGPoint]], aspectRatio: CGFloat, relativeLineWidth: CGFloat) {
        self.strokes = strokes
        self.aspectRatio = aspectRatio
        self.relativeLineWidth = relativeLineWidth
    }
}

struct SignaturePlacement: Sendable, Equatable, Codable {
    let pageIndex: Int
    var center: CGPoint
    let right: CGVector
    let down: CGVector
}

/// One filled value on the page. `width` is measured in page points along the reading direction.
struct PlacedItem: Identifiable, Sendable, Equatable, Codable {
    enum Content: Sendable, Equatable, Codable {
        case ink(CapturedSignature)
        case text(String)

        var aspectRatio: CGFloat {
            switch self {
            case .ink(let signature): signature.aspectRatio
            case .text(let value): TextMetrics(value).aspectRatio
            }
        }
    }

    var id = UUID()
    let kind: FieldKind
    var content: Content
    var placement: SignaturePlacement
    var width: CGFloat

    var height: CGFloat { width / content.aspectRatio }

    /// Sizes and positions content to suit the field so no manual resizing is needed.
    static func fitted(_ content: Content, kind: FieldKind, in field: FormField) -> PlacedItem {
        let bounds = field.bounds
        let fieldWidth = abs(field.right.dx) * bounds.width + abs(field.right.dy) * bounds.height
        let fieldHeight = abs(field.down.dx) * bounds.width + abs(field.down.dy) * bounds.height
        var center = CGPoint(x: bounds.midX, y: bounds.midY)
        let width: CGFloat
        switch content {
        case .ink(let signature):
            width = max(8, min(fieldWidth * 0.9, fieldHeight * 1.1 * signature.aspectRatio, 220))
        case .text:
            let aspect = content.aspectRatio
            let textHeight = min(max(fieldHeight * 0.55, 9), 17)
            width = max(8, min(textHeight * aspect, fieldWidth - 6))
            // Typed values start at the left of the blank and rest on the line.
            let across = -fieldWidth / 2 + 3 + width / 2
            let downward = fieldHeight / 2 - 1 - width / aspect / 2
            center.x += field.right.dx * across + field.down.dx * downward
            center.y += field.right.dy * across + field.down.dy * downward
        }
        return PlacedItem(kind: kind, content: content,
                          placement: SignaturePlacement(pageIndex: field.pageIndex, center: center,
                                                        right: field.right, down: field.down),
                          width: width)
    }

    /// Default size for a value placed away from any detected field.
    static func free(_ content: Content, kind: FieldKind, at placement: SignaturePlacement) -> PlacedItem {
        let width: CGFloat = switch content {
        case .ink(let signature): min(kind == .initials ? 60 : 150, 50 * signature.aspectRatio)
        case .text: 15 * content.aspectRatio
        }
        return PlacedItem(kind: kind, content: content, placement: placement, width: max(8, width))
    }
}

struct TextMetrics {
    let line: CTLine
    let descent: CGFloat
    let height: CGFloat
    let width: CGFloat

    init(_ text: String, fontSize: CGFloat = 100) {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        self.descent = descent
        height = ascent + descent
    }

    var aspectRatio: CGFloat { max(0.1, width / max(1, height)) }
}

/// The on-page frame of an item, kept inside the crop box.
struct ItemFrame {
    let center: CGPoint
    let width: CGFloat
    let height: CGFloat
    let bounds: CGRect

    init(placement: SignaturePlacement, width requested: CGFloat, aspectRatio: CGFloat, cropBox: CGRect) throws {
        let crop = cropBox.standardized
        let numbers = [crop.minX, crop.minY, crop.width, crop.height, placement.center.x, placement.center.y,
                       placement.right.dx, placement.right.dy, placement.down.dx, placement.down.dy,
                       aspectRatio, requested]
        guard numbers.allSatisfy(\.isFinite), crop.width > 0, crop.height > 0, aspectRatio > 0, requested > 0,
              abs(hypot(placement.right.dx, placement.right.dy) - 1) < 0.001,
              abs(hypot(placement.down.dx, placement.down.dy) - 1) < 0.001,
              abs(placement.right.dx * placement.down.dx + placement.right.dy * placement.down.dy) < 0.001
        else { throw SigningError.invalidPlacement }

        let visualWidth = abs(placement.right.dx) * crop.width + abs(placement.right.dy) * crop.height
        let visualHeight = abs(placement.down.dx) * crop.width + abs(placement.down.dy) * crop.height
        let width = min(requested, visualWidth, visualHeight * aspectRatio)
        let height = width / aspectRatio
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw SigningError.invalidPlacement }
        let halfWidth = (abs(placement.right.dx) * width + abs(placement.down.dx) * height) / 2
        let halfHeight = (abs(placement.right.dy) * width + abs(placement.down.dy) * height) / 2
        let center = CGPoint(x: min(max(placement.center.x, crop.minX + halfWidth), crop.maxX - halfWidth),
                             y: min(max(placement.center.y, crop.minY + halfHeight), crop.maxY - halfHeight))
        self.center = center
        self.width = width
        self.height = height
        bounds = CGRect(x: center.x - halfWidth, y: center.y - halfHeight,
                        width: halfWidth * 2, height: halfHeight * 2)
    }
}

struct SignatureGeometry {
    let bounds: CGRect
    let paths: [[CGPoint]]
    let lineWidth: CGFloat

    init(signature: CapturedSignature, placement: SignaturePlacement, cropBox: CGRect, width requested: CGFloat) throws {
        guard signature.relativeLineWidth.isFinite, signature.relativeLineWidth > 0,
              !signature.strokes.isEmpty,
              signature.strokes.allSatisfy({ !$0.isEmpty && $0.allSatisfy {
                  $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)
              } }) else { throw SigningError.invalidPlacement }
        let frame = try ItemFrame(placement: placement, width: requested,
                                  aspectRatio: signature.aspectRatio, cropBox: cropBox)
        let width = frame.width, height = frame.height, center = frame.center, rect = frame.bounds
        bounds = rect
        lineWidth = min(max(0.5, width * signature.relativeLineWidth), min(width, height) / 2)
        paths = signature.strokes.map { stroke in
            stroke.map { point in
                let x = (point.x - 0.5) * width
                let y = (point.y - 0.5) * height
                return CGPoint(x: center.x + placement.right.dx * x + placement.down.dx * y - rect.minX,
                               y: center.y + placement.right.dy * x + placement.down.dy * y - rect.minY)
            }
        }
    }
}

enum SigningError: LocalizedError {
    case emptySignature, invalidPlacement, invalidDocument, protectedDocument, exportFailed

    var errorDescription: String? {
        switch self {
        case .emptySignature: "Draw a signature before continuing."
        case .invalidPlacement: "That couldn't be placed on this page."
        case .invalidDocument: "The PDF could not be opened."
        case .protectedDocument: "This PDF does not allow annotations."
        case .exportFailed: "The signed PDF could not be created."
        }
    }
}
