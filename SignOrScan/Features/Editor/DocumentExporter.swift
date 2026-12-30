import CoreText
import Foundation
import PDFKit
import UIKit

enum DocumentExporter {
    static func annotation(for item: PlacedItem, page: PDFPage) throws -> PDFAnnotation {
        let weight = item.weight ?? .regular, opacity = item.opacity ?? 1
        switch item.content {
        case .ink(let signature):
            let geometry = try SignatureGeometry(signature: signature, placement: item.placement,
                                                 cropBox: page.bounds(for: .cropBox), width: item.width,
                                                 weight: weight)
            return try inkAnnotation(geometry, opacity: opacity)
        case .text(let value):
            guard !value.isEmpty else { throw SigningError.invalidPlacement }
            let frame = try ItemFrame(placement: item.placement, width: item.width,
                                      aspectRatio: item.aspectRatio, cropBox: page.bounds(for: .cropBox))
            return TextStampAnnotation(text: value, face: item.face, weight: weight, opacity: opacity,
                                       frame: frame, placement: item.placement)
        }
    }

    private static func inkAnnotation(_ geometry: SignatureGeometry, opacity: Double) throws -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: geometry.bounds, forType: .ink, withProperties: nil)
        annotation.color = UIColor.black.withAlphaComponent(opacity)
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        let border = PDFBorder()
        border.lineWidth = geometry.lineWidth
        annotation.border = border
        for points in geometry.paths {
            guard let first = points.first else { throw SigningError.emptySignature }
            let path = UIBezierPath()
            path.move(to: first)
            if points.count == 1 {
                path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y + 0.01))
            } else {
                for point in points.dropFirst() { path.addLine(to: point) }
            }
            annotation.add(path)
        }
        return annotation
    }

    /// Builds a new PDF from the untouched original bytes plus the placed items.
    static func export(original: Data, items: [PlacedItem]) throws -> Data {
        try Task.checkCancellation()
        guard let document = PDFDocument(data: original), !document.isLocked,
              document.pageCount > 0 else { throw SigningError.invalidDocument }
        guard document.allowsCommenting else { throw SigningError.protectedDocument }
        guard !items.isEmpty else { throw SigningError.invalidPlacement }

        var expected: [Int: [(type: String, bounds: CGRect)]] = [:]
        var previousCounts: [Int: Int] = [:]
        for item in items {
            try Task.checkCancellation()
            let index = item.placement.pageIndex
            guard index >= 0, index < document.pageCount, let page = document.page(at: index) else {
                throw SigningError.invalidPlacement
            }
            if previousCounts[index] == nil { previousCounts[index] = page.annotations.count }
            let annotation = try annotation(for: item, page: page)
            expected[index, default: []].append((annotation is TextStampAnnotation ? "Stamp" : "Ink", annotation.bounds))
            page.addAnnotation(annotation)
        }
        try Task.checkCancellation()
        guard let data = document.dataRepresentation(),
              let reopened = PDFDocument(data: data), reopened.pageCount == document.pageCount
        else { throw SigningError.exportFailed }
        for (index, annotations) in expected {
            guard let page = reopened.page(at: index),
                  page.annotations.count == (previousCounts[index] ?? 0) + annotations.count,
                  annotations.allSatisfy({ wanted in
                      page.annotations.contains {
                          $0.type == wanted.type && abs($0.bounds.minX - wanted.bounds.minX) < 0.1
                              && abs($0.bounds.minY - wanted.bounds.minY) < 0.1
                              && abs($0.bounds.width - wanted.bounds.width) < 0.1
                              && abs($0.bounds.height - wanted.bounds.height) < 0.1
                      }
                  })
            else { throw SigningError.exportFailed }
        }
        try Task.checkCancellation()
        return data
    }
}

/// Draws typed values as vector text; PDFKit stores this drawing as the annotation's appearance.
final class TextStampAnnotation: PDFAnnotation {
    private let text: String
    private let face: TextFace
    private let weight: InkWeight
    private let opacity: Double
    private let textCenter: CGPoint
    private let textSize: CGSize
    private let right: CGVector
    private let down: CGVector

    init(text: String, face: TextFace, weight: InkWeight, opacity: Double,
         frame: ItemFrame, placement: SignaturePlacement) {
        self.text = text
        self.face = face
        self.weight = weight
        self.opacity = opacity
        textCenter = frame.center
        textSize = CGSize(width: frame.width, height: frame.height)
        right = placement.right
        down = placement.down
        super.init(bounds: frame.bounds, forType: .stamp, withProperties: nil)
        shouldDisplay = true
        shouldPrint = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(CGAffineTransform(a: right.dx, b: right.dy, c: -down.dx, d: -down.dy,
                                              tx: textCenter.x, ty: textCenter.y))
        let fontSize = 100 * textSize.height / max(1, TextMetrics(text, face: face).height)
        let metrics = TextMetrics(text, face: face, fontSize: fontSize)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -textSize.width / 2 + metrics.inset,
                                       y: -textSize.height / 2 + metrics.descent)
        metrics.draw(in: context, weight: weight, opacity: opacity)
    }
}
