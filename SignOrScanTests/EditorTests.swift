import PDFKit
import Testing
import UIKit
@testable import SignOrScan

private let ink = CapturedSignature(strokes: [[CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0)]],
                                    aspectRatio: 3, relativeLineWidth: 0.02)

private func scratchFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("SignOrScan-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func blankPDF(rotation: Int = 0) throws -> Data {
    let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500)).pdfData { $0.beginPage() }
    let document = try #require(PDFDocument(data: data))
    document.page(at: 0)?.rotation = rotation
    return try #require(document.dataRepresentation())
}

/// Returns the bounding box of dark pixels as the page is displayed, in points from the bottom left.
private func inkBox(_ page: PDFPage) -> CGRect {
    let box = page.bounds(for: .cropBox)
    let turned = page.rotation % 180 != 0
    let width = Int(turned ? box.height : box.width), height = Int(turned ? box.width : box.height)
    let image = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
    var pixels = [UInt8](repeating: 255, count: width * height)
    pixels.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        context?.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var result = CGRect.null
    for y in 0..<height {
        for x in 0..<width where pixels[y * width + x] < 128 {
            result = result.union(CGRect(x: x, y: height - y - 1, width: 1, height: 1))
        }
    }
    return result
}

@Test func signatureAutoSizesToTheFieldAndTextRestsOnTheLine() {
    let field = FormField(pageIndex: 0, bounds: CGRect(x: 100, y: 100, width: 200, height: 30),
                          kind: .signature, label: "Signature")
    let signature = PlacedItem.fitted(.ink(ink), kind: .signature, in: field)
    #expect(signature.placement.center == CGPoint(x: 200, y: 115))
    #expect(abs(signature.height - 33) < 0.01)
    #expect(signature.width <= field.bounds.width)

    let date = PlacedItem.fitted(.text("12/23/2026"), kind: .date, in: field)
    #expect(date.height > 9 && date.height <= 17.01)
    #expect(abs(date.placement.center.x - date.width / 2 - 103) < 0.01)
    #expect(abs(date.placement.center.y - date.height / 2 - 101) < 0.01)

    let long = PlacedItem.fitted(.text(String(repeating: "Long name ", count: 12)), kind: .name, in: field)
    #expect(long.width <= field.bounds.width - 6 + 0.01)
}

@Test func typedTextIsSavedUprightAndReadableOnRotatedPages() throws {
    for (rotation, handwritten) in [0, 90, 180, 270].flatMap({ [($0, false), ($0, true)] }) {
        let original = try blankPDF(rotation: rotation)
        let geometry = DisplayGeometry(crop: CGRect(x: 0, y: 0, width: 400, height: 500), rotation: rotation)
        let field = FormField(pageIndex: 0, bounds: geometry.pageRect(CGRect(x: 60, y: 100, width: 220, height: 30)),
                              kind: .name, label: "Name", right: geometry.right, down: geometry.down)
        let item = PlacedItem.fitted(.text("Ada Lovelace"), kind: .name, in: field, handwritten: handwritten)
        let output = try DocumentExporter.export(original: original, items: [item])
        let page = try #require(PDFDocument(data: output)?.page(at: 0))
        let drawn = inkBox(page)
        #expect(drawn.width > drawn.height * 4, "rotation \(rotation) \(handwritten): \(drawn)")
        #expect(CGRect(x: 58, y: 96, width: 224, height: 38).contains(drawn),
                "rotation \(rotation) \(handwritten): \(drawn)")
        #expect((String(data: output, encoding: .isoLatin1)?.contains("Noteworthy") == true) == handwritten)
    }
}

@Test func switchingToHandwrittenKeepsTheLeftEdgeAndBaseline() throws {
    let field = FormField(pageIndex: 0, bounds: CGRect(x: 100, y: 100, width: 200, height: 30),
                          kind: .date, label: "Date")
    let typed = PlacedItem.fitted(.text("12/23/2026"), kind: .date, in: field)
    let written = typed.styled(handwritten: true)
    func left(_ item: PlacedItem) -> CGFloat { item.placement.center.x - item.width / 2 }
    func baseline(_ item: PlacedItem) -> CGFloat {
        guard case .text(let value) = item.content else { return 0 }
        let metrics = TextMetrics(value, face: item.face)
        return item.placement.center.y - item.height / 2 + metrics.descent * item.height / metrics.height
    }
    #expect(written.face == .handwritten(.casual))
    #expect(abs(left(written) - left(typed)) < 0.01)
    #expect(abs(baseline(written) - baseline(typed)) < 0.01)
    let back = written.styled(handwritten: false)
    #expect(abs(back.width - typed.width) < 0.01)
    #expect(abs(back.placement.center.y - typed.placement.center.y) < 0.01)
    let signature = PlacedItem.fitted(.ink(ink), kind: .signature, in: field)
    #expect(signature.styled(handwritten: true) == signature)
}

@Test func valuesSavedBeforeHandwritingStillOpen() throws {
    let item = PlacedItem(kind: .date, content: .text("1/2/2026"),
                          placement: SignaturePlacement(pageIndex: 0, center: .zero,
                                                        right: CGVector(dx: 1, dy: 0), down: CGVector(dx: 0, dy: -1)),
                          width: 50)
    var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode([item])) as? [[String: Any]])
    #expect(json[0].removeValue(forKey: "handwritten") == nil)
    let decoded = try JSONDecoder().decode([PlacedItem].self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded == [item])
    #expect(decoded[0].face == .typed)
}

@Test @MainActor func highlightsDoNotStackAndCanBeRemoved() throws {
    let document = try #require(PDFDocument(data: blankPDF()))
    let page = try #require(document.page(at: 0))
    let field = FormField(pageIndex: 0, bounds: CGRect(x: 40, y: 40, width: 100, height: 20),
                          kind: .signature, label: "Signature")
    var highlighter = FieldHighlighter()
    highlighter.update([field], color: .yellow, in: document)
    highlighter.update([field], color: .yellow, in: document)
    highlighter.update([field], color: .blue, in: document)
    #expect(page.annotations.count == 1)
    #expect(page.annotations.first?.shouldPrint == false)
    highlighter.update([field], color: nil, in: document)
    #expect(page.annotations.isEmpty)
}

@Test @MainActor func handwritingChoiceAppliesToTheNextValue() async throws {
    let folder = try scratchFolder()
    let suite = "SignOrScan-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }
    let id = UUID()
    try blankPDF().write(to: DocumentStore.url(for: id, in: folder))
    let model = EditorModel(id: id, root: folder, profileStore: ProfileStore(directory: folder),
                            defaults: defaults, today: { "1/2/2026" })
    await model.load()
    let spot = PageSpot(pageIndex: 0, point: CGPoint(x: 200, y: 200))
    model.fill(.date, target: .spot(spot))
    let first = try #require(model.items.first)
    #expect(first.face == .typed)
    model.setFont(.casual, for: first.id)
    #expect(model.items.first?.face == .handwritten(.casual))
    model.fill(.date, target: .spot(spot))
    #expect(model.items.last?.face == .handwritten(.casual))
}

@Test @MainActor func freeTextIsSavedOnlyWhenAskedAndReusedWithoutRetyping() async throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    try blankPDF().write(to: DocumentStore.url(for: id, in: folder))
    let store = ProfileStore(directory: folder.appendingPathComponent("profile"))
    let model = EditorModel(id: id, root: folder, profileStore: store)
    await model.load()
    let spot = FillTarget.spot(PageSpot(pageIndex: 0, point: CGPoint(x: 200, y: 200)))

    model.fill(.text, target: spot)
    model.provide(.text("Just once"), remember: false, for: try #require(model.request))
    #expect(try store.load().savedTexts.isEmpty)

    model.fill(.text, target: spot)
    model.provide(.text("12 Alder Street"), remember: true, for: try #require(model.request))
    model.fill(.text, target: spot)
    let request = try #require(model.request)
    #expect(model.suggestions(for: .text) == ["12 Alder Street"])
    model.reuse("12 Alder Street", for: request)
    #expect(model.items.count == 3)
    #expect(try store.load().savedTexts == ["12 Alder Street"])
}

@Test @MainActor func typedSignatureIsRememberedAndKeepsItsStyleWhenSigned() async throws {
    let folder = try scratchFolder()
    let suite = "SignOrScan-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }
    let id = UUID()
    try blankPDF().write(to: DocumentStore.url(for: id, in: folder))
    let store = ProfileStore(directory: folder.appendingPathComponent("profile"))
    let model = EditorModel(id: id, root: folder, profileStore: store, defaults: defaults)
    await model.load()
    let field = FormField(pageIndex: 0, bounds: CGRect(x: 40, y: 200, width: 220, height: 30),
                          kind: .signature, label: "Signature")

    model.fill(.signature, target: .field(field))
    model.provide(.text("Jordan Rivera"), font: .script, remember: true, for: try #require(model.request))
    let item = try #require(model.items.first)
    #expect(item.isTypedSignature && item.face == .handwritten(.script))
    #expect(try store.load().typedSignature == TypedSignature(text: "Jordan Rivera", font: .script))
    #expect(model.isFilled(field))

    model.setWeight(.bold, for: item.id)
    model.setOpacity(0.5, for: item.id)
    #expect(await model.save())
    let saved = try #require(try SignedCopyStore.load(id, in: folder))
    #expect(saved.items.first?.weight == .bold && saved.items.first?.opacity == 0.5)
    // Half opacity must survive into the file: nothing on the page is solid black.
    let page = try #require(PDFDocument(data: saved.data)?.page(at: 0))
    #expect((0.35...0.65).contains(darkestGray(page)))
}

@Test @MainActor func drawnSignatureKeepsOpacityInTheSignedFile() throws {
    var item = PlacedItem(kind: .signature, content: .ink(ink),
                          placement: SignaturePlacement(pageIndex: 0, center: CGPoint(x: 200, y: 200),
                                                        right: CGVector(dx: 1, dy: 0), down: CGVector(dx: 0, dy: -1)),
                          width: 150)
    item.weight = .bold
    item.opacity = 0.5
    let signed = try DocumentExporter.export(original: blankPDF(), items: [item])
    let page = try #require(PDFDocument(data: signed)?.page(at: 0))
    #expect((0.35...0.65).contains(darkestGray(page)))
}

/// The darkest pixel on the page: 0 is black and 1 is white.
private func darkestGray(_ page: PDFPage) -> Double {
    let size = page.bounds(for: .cropBox).size
    let image = page.thumbnail(of: size, for: .cropBox)
    var pixels = [UInt8](repeating: 255, count: Int(size.width) * Int(size.height))
    pixels.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: Int(size.width),
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        if let drawing = image.cgImage { context?.draw(drawing, in: CGRect(origin: .zero, size: size)) }
    }
    return Double(pixels.min() ?? 255) / 255
}

@Test func signedCopyIsReplacedTogetherWithItsValuesAndRemoved() throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    let original = try blankPDF()
    let originalURL = try DocumentStore.url(for: id, in: folder)
    try original.write(to: originalURL)
    let placement = SignaturePlacement(pageIndex: 0, center: CGPoint(x: 200, y: 200),
                                       right: CGVector(dx: 1, dy: 0), down: CGVector(dx: 0, dy: -1))
    for value in ["first", "second"] {
        let items = [PlacedItem(kind: .text, content: .text(value), placement: placement, width: 80)]
        let data = try DocumentExporter.export(original: original, items: items)
        try SignedCopyStore.save(SignedCopy(data: data, items: items), for: id, in: folder)
        let loaded = try #require(try SignedCopyStore.load(id, in: folder))
        #expect(loaded.items == items)
        #expect(loaded.data == data)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    #expect(try Data(contentsOf: originalURL) == original)

    try DocumentStore.removeFiles(for: id, in: folder)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    try DocumentStore.removeFiles(for: id, in: folder)
}

@Test func failedSignedSaveReportsAndKeepsThePreviousVersion() throws {
    let folder = try scratchFolder()
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }
    let id = UUID()
    let first = SignedCopy(data: Data("first".utf8), items: [])
    try SignedCopyStore.save(first, for: id, in: folder)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    #expect(throws: (any Error).self) {
        try SignedCopyStore.save(SignedCopy(data: Data("second".utf8), items: []), for: id, in: folder)
    }
    #expect(try SignedCopyStore.load(id, in: folder)?.data == first.data)
}

@Test func rememberedProfileRoundTripsAndForgets() throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ProfileStore(directory: folder)
    #expect(try store.load() == SavedProfile())
    let profile = SavedProfile(signature: ink, initials: nil, name: "Ada")
    try store.save(profile)
    #expect(try store.load() == profile)
    try store.save(SavedProfile())
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@Test @MainActor func editorLocksFormWidgetsItCannotSave() async throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    let document = try #require(PDFDocument(data: blankPDF()))
    let checkbox = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 20, height: 20), forType: .widget,
                                 withProperties: nil)
    checkbox.widgetFieldType = .button
    document.page(at: 0)?.addAnnotation(checkbox)
    try #require(document.dataRepresentation()).write(to: DocumentStore.url(for: id, in: folder))
    let model = EditorModel(id: id, root: folder, profileStore: ProfileStore(directory: folder))
    await model.load()
    let widget = try #require(model.document?.page(at: 0)?.annotations.first { $0.type == "Widget" })
    #expect(widget.isReadOnly)
}

@Test @MainActor func valueCountsOnlyForItsOwnBlankOnTightlySpacedLines() async throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    let page = CGRect(x: 0, y: 0, width: 400, height: 500)
    let form = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
        context.beginPage()
        for (row, label) in ["Signature:", "Printed name:", "Date:"].enumerated() {
            let y = 200 + CGFloat(row) * 24
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11)]
            let width = (label as NSString).size(withAttributes: attributes).width
            (label as NSString).draw(at: CGPoint(x: 114 - width, y: y), withAttributes: attributes)
            context.fill(CGRect(x: 120, y: y + 12, width: 200, height: 1))
        }
    }
    try form.write(to: DocumentStore.url(for: id, in: folder))
    let model = EditorModel(id: id, root: folder, profileStore: ProfileStore(directory: folder))
    await model.load()
    await model.detectFields()
    let name = try #require(model.fields.first { $0.kind == .name })

    model.fill(.name, target: .field(name))
    model.provide(.text("Jordan Rivera"), remember: false, for: try #require(model.request))

    #expect(model.isFilled(name))
    #expect(model.fields.filter { !model.isFilled($0) }.map(\.kind) == [.signature, .date])
}

@Test @MainActor func editorFillsFieldsRemembersOnlyWhenAskedAndSaves() async throws {
    let folder = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    let original = try blankPDF()
    try original.write(to: DocumentStore.url(for: id, in: folder))
    let store = ProfileStore(directory: folder.appendingPathComponent("profile"))
    let model = EditorModel(id: id, root: folder, profileStore: store, today: { "1/2/2026" })
    await model.load()
    #expect(model.phase == .editing)

    let field = FormField(pageIndex: 0, bounds: CGRect(x: 40, y: 200, width: 200, height: 30),
                          kind: .signature, label: "Signature")
    model.fill(.signature, target: .field(field))
    let request = try #require(model.request)
    model.provide(.ink(ink), remember: false, for: request)
    #expect(model.isFilled(field))
    #expect(try store.load().isEmpty)

    model.request = nil
    model.fill(.date, target: .spot(PageSpot(pageIndex: 0, point: CGPoint(x: 300, y: 100))))
    #expect(model.request == nil)
    #expect(model.items.last?.content == .text("1/2/2026"))

    model.fill(.name, target: .field(field))
    model.provide(.text("Ada"), remember: true, for: try #require(model.request))
    #expect(try store.load().name == "Ada")

    #expect(model.hasUnsavedChanges)
    #expect(await model.save())
    #expect(model.phase == .viewing)
    #expect(!model.hasUnsavedChanges)
    #expect(try Data(contentsOf: DocumentStore.url(for: id, in: folder)) == original)
    #expect(try SignedCopyStore.load(id, in: folder)?.items.count == 3)

    let share = try #require(model.shareFile(documentName: "Lease.pdf"))
    #expect(share.url.lastPathComponent == "Lease (signed).pdf")
    try share.remove()

    let reopened = EditorModel(id: id, root: folder, profileStore: store)
    await reopened.load()
    #expect(reopened.phase == .viewing)
    reopened.beginEditing()
    for item in reopened.items { reopened.delete(item.id) }
    reopened.discardChanges()
    #expect(reopened.items.count == 3)
    reopened.beginEditing()
    for item in reopened.items { reopened.delete(item.id) }
    #expect(await reopened.save())
    #expect(!reopened.hasSignedCopy)
    #expect(try SignedCopyStore.load(id, in: folder) == nil)
}
