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
    }

    var id = UUID()
    let kind: FieldKind
    var content: Content
    var placement: SignaturePlacement
    var width: CGFloat
    /// These are optional so signed copies saved before each option existed still open.
    var handwritten: Bool?
    var font: HandFont?
    var weight: InkWeight?
    var opacity: Double?

    var face: TextFace { handwritten == true ? .handwritten(font ?? .casual) : .typed }
    /// A signature or initials typed in a handwriting font rather than drawn.
    var isTypedSignature: Bool {
        if case .text = content { kind.usesInk } else { false }
    }

    var aspectRatio: CGFloat {
        switch content {
        case .ink(let signature): signature.aspectRatio
        case .text(let value): TextMetrics(value, face: face).aspectRatio
        }
    }

    var height: CGFloat { width / aspectRatio }

    /// Sizes and positions content to suit the field so no manual resizing is needed.
    static func fitted(_ content: Content, kind: FieldKind, in field: FormField,
                       handwritten: Bool = false, font: HandFont = .casual) -> PlacedItem {
        let bounds = field.bounds
        // By the dominant axis, so a slightly tilted blank keeps its true size.
        let turned = abs(field.right.dy) > abs(field.right.dx)
        let fieldWidth = turned ? bounds.height : bounds.width
        let fieldHeight = turned ? bounds.width : bounds.height
        var item = PlacedItem(kind: kind, content: content,
                              placement: SignaturePlacement(pageIndex: field.pageIndex,
                                                            center: CGPoint(x: bounds.midX, y: bounds.midY),
                                                            right: field.right, down: field.down),
                              width: 8)
        if kind.usesInk {
            if case .text = content { (item.handwritten, item.font) = (true, font) }
            item.width = max(8, min(fieldWidth * 0.9, fieldHeight * 1.1 * item.aspectRatio, 220))
            return item
        }
        let aspect = item.aspectRatio
        let textHeight = min(max(fieldHeight * 0.55, 9), 17)
        item.width = max(8, min(textHeight * aspect, fieldWidth - 6))
        // Typed values start at the left of the blank and rest on the line.
        item.move(across: -fieldWidth / 2 + 3 + item.width / 2,
                  downward: fieldHeight / 2 - 1 - item.width / aspect / 2)
        return handwritten ? item.styled(handwritten: true, font: font, maxWidth: max(8, fieldWidth - 6)) : item
    }

    /// Default size for a value placed away from any detected field.
    static func free(_ content: Content, kind: FieldKind, at placement: SignaturePlacement,
                     handwritten: Bool = false, font: HandFont = .casual) -> PlacedItem {
        var item = PlacedItem(kind: kind, content: content, placement: placement, width: 8)
        if kind.usesInk {
            if case .text = content { (item.handwritten, item.font) = (true, font) }
            item.width = max(8, min(kind == .initials ? 60 : 150, 50 * item.aspectRatio))
            return item
        }
        item.width = max(8, 15 * item.aspectRatio)
        return handwritten ? item.styled(handwritten: true, font: font) : item
    }

    /// Switches between typed text and the handwriting fonts, keeping the left edge, baseline and apparent size.
    func styled(handwritten: Bool, font: HandFont = .casual,
                maxWidth: CGFloat = .greatestFiniteMagnitude) -> PlacedItem {
        guard case .text(let value) = content else { return self }
        var result = self
        result.handwritten = handwritten
        result.font = handwritten ? font : nil
        guard result.face != face else { return result }
        // A typed signature stays centered on its blank; other text stays on its line.
        if isTypedSignature {
            result.width = max(8, min(height * result.aspectRatio, maxWidth))
            return result
        }
        let old = TextMetrics(value, face: face)
        let oldSize = 100 * height / old.height
        let new = TextMetrics(value, face: result.face, fontSize: oldSize * result.face.sizeRatio / face.sizeRatio)
        result.width = max(8, min(new.width, maxWidth))
        let oldBaseline = height / 2 - old.descent * oldSize / 100
        let newBaseline = result.height / 2 - new.descent * result.width / new.width
        result.move(across: (result.width - width) / 2, downward: oldBaseline - newBaseline)
        return result
    }

    private mutating func move(across: CGFloat, downward: CGFloat) {
        placement.center.x += placement.right.dx * across + placement.down.dx * downward
        placement.center.y += placement.right.dy * across + placement.down.dy * downward
    }
}

/// The handwriting fonts built into iOS that the app offers.
enum HandFont: String, Codable, CaseIterable, Sendable, Identifiable {
    case casual, neat, script

    var id: String { rawValue }
    var title: String {
        switch self {
        case .casual: "Casual"
        case .neat: "Neat"
        case .script: "Script"
        }
    }
    var fontName: String {
        switch self {
        case .casual: "Noteworthy-Light"
        case .neat: "BradleyHandITCTT-Bold"
        case .script: "SnellRoundhand"
        }
    }
}

enum InkWeight: String, Codable, CaseIterable, Sendable, Identifiable {
    case light, regular, bold

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Applied to the width of drawn strokes.
    var multiplier: CGFloat {
        switch self {
        case .light: 0.6
        case .regular: 1
        case .bold: 1.8
        }
    }
    /// Extra outline around text, as a share of the font size.
    var outline: CGFloat { self == .bold ? 0.035 : 0 }
}

enum TextFace: Sendable, Equatable {
    case typed, handwritten(HandFont)

    var fontName: String {
        switch self {
        case .typed: "Helvetica"
        case .handwritten(let font): font.fontName
        }
    }
    /// Handwriting fonts have small lowercase letters, so they need more size to read like Helvetica.
    var sizeRatio: CGFloat {
        switch self {
        case .typed: 1
        case .handwritten(.casual): 1.1
        case .handwritten(.neat): 1.05
        case .handwritten(.script): 1.2
        }
    }
    /// Side room, as a share of the font size, so strokes that overhang their advance are not clipped.
    var overhang: CGFloat {
        switch self {
        case .typed: 0
        case .handwritten(.script): 0.2
        case .handwritten: 0.1
        }
    }
}

struct TextMetrics {
    let line: CTLine
    let descent: CGFloat
    let height: CGFloat
    let width: CGFloat
    let inset: CGFloat
    private let fontSize: CGFloat

    init(_ text: String, face: TextFace = .typed, fontSize: CGFloat = 100) {
        let font = CTFontCreateWithName(face.fontName as CFString, fontSize, nil)
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        inset = fontSize * face.overhang
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil)) + inset * 2
        self.descent = descent
        height = ascent + descent
        self.fontSize = fontSize
    }

    var aspectRatio: CGFloat { max(0.1, width / max(1, height)) }

    /// Draws at the context's current text position.
    func draw(in context: CGContext, weight: InkWeight, opacity: Double) {
        context.setAlpha(opacity)
        // As one layer, so the fill and the bold outline don't darken each other.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        if weight.outline > 0 {
            context.setTextDrawingMode(.fillStroke)
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(fontSize * weight.outline)
            context.setLineJoin(.round)
        }
        CTLineDraw(line, context)
    }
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

    init(signature: CapturedSignature, placement: SignaturePlacement, cropBox: CGRect, width requested: CGFloat,
         weight: InkWeight = .regular) throws {
        guard signature.relativeLineWidth.isFinite, signature.relativeLineWidth > 0,
              !signature.strokes.isEmpty,
              signature.strokes.allSatisfy({ !$0.isEmpty && $0.allSatisfy {
                  $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)
              } }) else { throw SigningError.invalidPlacement }
        let frame = try ItemFrame(placement: placement, width: requested,
                                  aspectRatio: signature.aspectRatio, cropBox: cropBox)
        let width = frame.width, height = frame.height, center = frame.center, rect = frame.bounds
        bounds = rect
        lineWidth = min(max(0.5, width * signature.relativeLineWidth * weight.multiplier), min(width, height) / 2)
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
