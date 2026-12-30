import Foundation
import Network
import PDFKit
import Testing
import WebKit
@testable import SignOrScan

private func paragraph(_ text: String, properties: String = "") -> String {
    "<w:p><w:pPr>\(properties)</w:pPr><w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r></w:p>"
}

private func docx(_ body: String, height: Int = 15_840, footnotes: String? = nil) -> Data {
    let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    var files = [
        ("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" \
        ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" \
        ContentType="application/xml"/><Override PartName="/word/document.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """),
        ("_rels/.rels", """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="\(relationships)/officeDocument" Target="word/document.xml"/></Relationships>
        """),
        ("word/document.xml", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)\
        <w:sectPr><w:pgSz w:w="12240" w:h="\(height)"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" \
        w:left="1440"/></w:sectPr></w:body></w:document>
        """),
    ]
    if let footnotes { files.append(("word/footnotes.xml", footnotes)) }
    return ZipArchive(files: files.map { (name: $0.0, data: Data($0.1.utf8)) }).serialized()
}

private func text(of page: PDFPage?) -> String { page?.string ?? "" }

@MainActor
@Test func wordConversionKeepsFootnotesBorderLinesCheckboxesAndPaperSize() async throws {
    let body = "<w:p><w:r><w:t>Clause</w:t></w:r><w:r><w:footnoteReference w:id=\"1\"/></w:r></w:p>"
        + "<w:p><w:r><w:sym w:font=\"Wingdings\" w:char=\"F0FE\"/></w:r><w:r><w:t> Agreed</w:t></w:r></w:p>"
        + paragraph("Signature", properties: "<w:pBdr><w:top w:val=\"single\" w:sz=\"6\"/></w:pBdr>")
    let footnotes = "<w:footnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">"
        + "<w:footnote w:id=\"1\">\(paragraph("Kept footnote text"))</w:footnote></w:footnotes>"

    let data = try await WordConverter.pdf(from: docx(body, height: 20_160, footnotes: footnotes),
                                           fileExtension: "docx")
    let page = try #require(PDFDocument(data: data)?.page(at: 0))

    #expect(page.bounds(for: .mediaBox).size == CGSize(width: 612, height: 1008))
    #expect(text(of: page).contains("[1] Kept footnote text"))
    #expect(text(of: page).contains("☒"))
    #expect(try await FieldDetector.detect(in: data).map(\.kind) == [.signature])
}

@MainActor
@Test func wordDocumentKeepsPageBreaksAndSignatureLines() async throws {
    let underlinedTab = "<w:p><w:r><w:t xml:space=\"preserve\">Signature: </w:t></w:r>"
        + "<w:r><w:rPr><w:u w:val=\"single\"/></w:rPr><w:tab/></w:r></w:p>"
    let body = paragraph("Terms of the agreement")
        + "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"
        + paragraph("Acceptance") + paragraph(" ") + underlinedTab
        + paragraph("Appendix", properties: "<w:pageBreakBefore/>")

    let data = try await WordConverter.pdf(from: docx(body), fileExtension: "docx")
    let pdf = try #require(PDFDocument(data: data))

    #expect(pdf.pageCount == 3)
    #expect(text(of: pdf.page(at: 0)).contains("Terms"))
    #expect(text(of: pdf.page(at: 1)).contains("Acceptance"))
    #expect(text(of: pdf.page(at: 2)).contains("Appendix"))
    #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792))
    // Word's one-inch margin survives only if the page is printed at full size.
    let left = try #require(pdf.page(at: 0)?.characterBounds(at: 0).minX)
    #expect(abs(left - 72) < 3)
    let fields = try await FieldDetector.detect(in: data)
    #expect(fields.contains { $0.kind == .signature && $0.pageIndex == 1 })
}

@MainActor
@Test func wordDocumentRejectsDamagedProtectedAndOversizedFiles() async throws {
    let cases: [(Data, WordConversionError)] = [
        (Data("not a Word file".utf8), .unreadable),
        (Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]), .unreadable),
        (Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), .passwordProtected),
        (Data(count: WordConverter.maximumBytes + 1), .tooLarge),
    ]
    for (data, expected) in cases {
        await #expect(throws: expected) { try await WordConverter.pdf(from: data, fileExtension: "docx") }
    }
}

@MainActor
@Test func cancellingWordConversionThrowsAndRemovesTemporaryFiles() async throws {
    func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("word-") }
    }
    let task = Task { try await WordConverter.pdf(from: docx(paragraph("Cancel me")), fileExtension: "docx") }
    while try leftovers().isEmpty { await Task.yield() }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try leftovers().isEmpty)
}

private final class ConnectionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}

@MainActor
@Test func wordConverterWebViewMakesNoNetworkConnections() async throws {
    let connections = ConnectionCounter()
    let listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { connection in
        connections.increment()
        connection.cancel()
    }
    listener.start(queue: .global())
    defer { listener.cancel() }
    while (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
    let port = try #require(listener.port?.rawValue)

    let webView = WKWebView(frame: .zero, configuration: try await WordConverter.offlineConfiguration())
    webView.loadHTMLString("<img src=\"http://127.0.0.1:\(port)/tracker.png\">", baseURL: nil)
    try await Task.sleep(for: .seconds(2))

    #expect(connections.count == 0)
}
