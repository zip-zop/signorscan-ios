import PDFKit
import Testing
import UIKit
@testable import SignOrScan

/// A 400x400 form with a heading, a captioned signature line and a second line captioned by `label`.
@MainActor
private func formPDF(label: String = "Signature", includeLine: Bool = true, scanned: Bool = false,
                     rotation: Int = 0) throws -> Data {
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    func drawForm() {
        UIColor.white.setFill()
        UIRectFill(bounds)
        ("SIGNATURE" as NSString).draw(at: CGPoint(x: 40, y: 210),
                                       withAttributes: [.font: UIFont.boldSystemFont(ofSize: 14)])
        (label as NSString).draw(at: CGPoint(x: 40, y: 275),
                                 withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        if includeLine {
            let line = UIBezierPath()
            line.move(to: CGPoint(x: 40, y: 190))
            line.addLine(to: CGPoint(x: 360, y: 190))
            line.move(to: CGPoint(x: 40, y: 265))
            line.addLine(to: CGPoint(x: 205, y: 265))
            line.move(to: CGPoint(x: 240, y: 265))
            line.addLine(to: CGPoint(x: 350, y: 265))
            line.lineWidth = 1
            UIColor.lightGray.setStroke()
            line.stroke()
        }
    }
    let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        context.beginPage()
        if scanned {
            UIGraphicsImageRenderer(size: bounds.size).image { _ in drawForm() }.draw(in: bounds)
        } else {
            drawForm()
        }
    }
    let document = try #require(PDFDocument(data: data))
    let page = try #require(document.page(at: 0))
    page.setBounds(CGRect(x: 20, y: 30, width: 350, height: 350), for: .cropBox)
    page.rotation = rotation
    return try #require(document.dataRepresentation())
}

/// The layout used by the sample forms: captions under lines, plus an inline "Label: ____" blank.
@MainActor
private func multiFieldPDF(skew: CGFloat = 0) throws -> Data {
    let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
    return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        context.beginPage()
        let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10)]
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat) {
            (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: small)
        }
        func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + width, y: y + skew * width))
            path.lineWidth = 0.8
            UIColor.black.setStroke()
            path.stroke()
        }
        text("One clear signature line on a portrait page.", 48, 110)
        line(48, 133, 516)
        text("Please review this fictional example, then add a signature below.", 48, 150)
        line(48, 270, 280); text("Printed name", 48, 274)
        line(48, 380, 300); text("Signature", 48, 384)
        line(410, 380, 130); text("Initials", 410, 384)
        line(48, 480, 300); text("Signature", 48, 484)
        line(410, 480, 130); text("Date", 410, 484)
        text("Email address:", 48, 540); line(130, 552, 250)
        text("Date of birth", 48, 624); line(48, 620, 200)
    }
}

@Test @MainActor func findsSignatureLineWithoutHighlightingDateOrHeading() async throws {
    for rotation in [0, 90, 180, 270] {
        let results = try await FieldDetector.detect(in: formPDF(rotation: rotation))
        #expect(results.count == 1)
        let field = try #require(results.first)
        #expect(field.kind == .signature)
        #expect(abs(field.bounds.minX - 40) < 3)
        #expect(abs(field.bounds.minY - 137) < 4)
        #expect(abs(field.bounds.width - 165) < 4)
        #expect(field.bounds.height >= 28)
    }
}

@Test @MainActor func ignoresUnlabelledOrMissingLines() async throws {
    #expect(try await FieldDetector.detect(in: formPDF(includeLine: false)).isEmpty)
    let dated = try await FieldDetector.detect(in: formPDF(label: "Date"))
    #expect(dated.map(\.kind) == [.date])
}

@Test @MainActor func classifiesEachBlankAndSkipsSentences() async throws {
    for skew in [0, 0.012] {
        let fields = try await FieldDetector.detect(in: multiFieldPDF(skew: skew))
        #expect(fields.map(\.kind) == [.name, .signature, .initials, .signature, .date, .text, .text])
        #expect(fields.map(\.label) == ["Printed name", "Signature", "Initials", "Signature", "Date",
                                        "Email address", "Date of birth"])
    }
}

@Test @MainActor func findsSignatureOnScannedForm() async throws {
    let data = try formPDF(scanned: true)
    #expect(try #require(PDFDocument(data: data)).page(at: 0)?.string?.isEmpty != false)
    let results = try await FieldDetector.detect(in: data)
    let field = try #require(results.first)
    #expect(results.count == 1)
    #expect(field.kind == .signature)
    #expect(abs(field.bounds.minX - 40) < 5)
    #expect(abs(field.bounds.minY - 137) < 6)
}

@Test @MainActor func formWidgetsBecomeFields() async throws {
    let original = try formPDF(label: "Date", includeLine: false)
    let document = try #require(PDFDocument(data: original))
    let page = try #require(document.page(at: 0))
    let widget = PDFAnnotation(bounds: CGRect(x: 50, y: 100, width: 160, height: 40), forType: .widget,
                               withProperties: nil)
    widget.widgetFieldType = .signature
    page.addAnnotation(widget)
    let results = try await FieldDetector.detect(in: #require(document.dataRepresentation()))
    #expect(results.map(\.kind) == [.signature])
    #expect(results.first?.bounds == widget.bounds)
}

@Test func onlySignerLabelsAreAutoFilled() {
    #expect(FieldKind.classify("Today's date:") == .date)
    #expect(FieldKind.classify("Date of birth") == .text)
    #expect(FieldKind.classify("Expiration date") == .text)
    #expect(FieldKind.classify("Full Name") == .name)
    #expect(FieldKind.classify("Child's name") == .text)
    #expect(FieldKind.classify("Signature of applicant") == .signature)
    #expect(FieldKind.classify("Parent initials") == .initials)
}

@Test @MainActor func detectionHonorsCancellation() async throws {
    let data = try formPDF()
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await FieldDetector.detect(in: data)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@MainActor
private func letterPDF(_ draw: (CGContext) -> Void) -> Data {
    UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
        context.beginPage()
        draw(context.cgContext)
    }
}

@MainActor
private func write(_ value: String, _ x: CGFloat, _ y: CGFloat) {
    (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
}

@Test @MainActor func findsBlanksWithDistantLabelsSingleSpacingAndDots() async throws {
    let data = letterPDF { context in
        write("Signature:", 60, 100)
        context.fill(CGRect(x: 230, y: 112, width: 200, height: 1))
        for (row, label) in ["Printed name:", "Date:", "Initials:"].enumerated() {
            let y = 200 + CGFloat(row) * 12
            write(label, 60, y)
            context.fill(CGRect(x: 135, y: y + 11, width: 160, height: 0.7))
        }
        write("Signature .............................................", 60, 320)
    }
    let results = try await FieldDetector.detect(in: data)
    #expect(results.map(\.kind) == [.signature, .name, .date, .initials, .signature])
}

@Test @MainActor func findsEmptyTableCellsAndIgnoresUnderlinedHeadings() async throws {
    let data = letterPDF { context in
        write("Underlined Heading", 60, 80)
        context.fill(CGRect(x: 60, y: 94, width: 101, height: 0.8))
        for (row, label) in ["Name", "Address", "Signature"].enumerated() {
            let y = 200 + CGFloat(row) * 30
            context.stroke(CGRect(x: 60, y: y, width: 140, height: 30))
            context.stroke(CGRect(x: 200, y: y, width: 340, height: 30))
            write(label, 68, y + 8)
        }
    }
    let results = try await FieldDetector.detect(in: data)
    #expect(results.map(\.label) == ["Name", "Address", "Signature"])
    #expect(results.allSatisfy { $0.bounds.minX > 195 })
}

@Test(arguments: [6.0, 180.0]) @MainActor
func findsBlanksOnCrookedAndUpsideDownScans(degrees: Double) async throws {
    let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    let photo = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
        UIColor.white.setFill()
        context.fill(bounds)
        context.cgContext.translateBy(x: 306, y: 396)
        context.cgContext.rotate(by: degrees * .pi / 180)
        context.cgContext.translateBy(x: -306, y: -396)
        UIColor.black.setFill()
        for (row, label) in ["Signature:", "Printed name:", "Date:"].enumerated() {
            let y = 300 + CGFloat(row) * 60
            (label as NSString).draw(at: CGPoint(x: 80, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            context.fill(CGRect(x: 180, y: y + 15, width: 240, height: 1))
        }
    }
    let data = letterPDF { _ in photo.draw(in: bounds) }
    let results = try await FieldDetector.detect(in: data)
    #expect(Set(results.map(\.kind)) == [.signature, .name, .date])
    // Values follow the writing direction of the page as it was scanned.
    let right = try #require(results.first).right
    let expected = -degrees * .pi / 180
    #expect(abs(right.dx - cos(expected)) < 0.04 && abs(right.dy - sin(expected)) < 0.04)
}
