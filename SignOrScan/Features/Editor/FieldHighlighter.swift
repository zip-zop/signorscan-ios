import PDFKit
import UIKit

/// Marks fillable blanks on a document shown on screen. The marks are never saved or shared.
@MainActor
struct FieldHighlighter {
    private var annotations: [PDFAnnotation] = []
    private var fields: [FormField] = []
    private var color: UIColor?

    /// A nil color turns highlighting off.
    mutating func update(_ newFields: [FormField], color newColor: UIColor?, in document: PDFDocument) {
        let shown = newColor == nil ? [] : newFields
        guard shown != fields || newColor != color else { return }
        remove()
        fields = shown
        color = newColor
        guard let newColor else { return }
        for field in shown {
            guard let page = document.page(at: field.pageIndex) else { continue }
            let annotation = PDFAnnotation(bounds: field.bounds, forType: .square, withProperties: nil)
            annotation.color = .clear
            annotation.interiorColor = newColor.withAlphaComponent(0.32)
            annotation.shouldPrint = false
            page.addAnnotation(annotation)
            annotations.append(annotation)
        }
    }

    mutating func remove() {
        for annotation in annotations { annotation.page?.removeAnnotation(annotation) }
        annotations = []
        fields = []
        color = nil
    }
}
