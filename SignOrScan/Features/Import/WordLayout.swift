import Foundation

/// Rewrites the parts of a `.docx` that Apple's converter would otherwise drop.
/// Best effort: anything unexpected leaves the document as it was.
enum WordLayout {
    private static let part = "word/document.xml"
    private static let line = String(repeating: "_", count: 24)

    static func preserved(_ data: Data) -> Data {
        guard var archive = ZipArchive(data: data),
              let contents = archive.contents(of: part, limit: 30 * 1024 * 1024),
              let xml = String(data: contents, encoding: .utf8) else { return data }
        let rewritten = underlinedTabsAsLines(breaksBeforeParagraphs(xml))
        guard rewritten != xml else { return data }
        archive.replace(part, with: Data(rewritten.utf8))
        return archive.serialized()
    }

    /// The converter keeps explicit page breaks but not the "page break before" paragraph setting.
    static func breaksBeforeParagraphs(_ xml: String) -> String {
        xml.replacingOccurrences(
            of: #"(?s)<w:pageBreakBefore(?:\s+w:val="(?:1|true|on)")?\s*/>((?:(?!<w:pPrChange|</w:pPr>).)*</w:pPr>)"#,
            with: #"$1<w:r><w:br w:type="page"/></w:r>"#,
            options: .regularExpression)
    }

    /// Signature lines are often underlined tabs, which the converter renders as blank space.
    static func underlinedTabsAsLines(_ xml: String) -> String {
        guard let runs = try? NSRegularExpression(pattern: #"(?s)<w:r(?:\s[^>]*)?(?<!/)>.*?</w:r>"#) else { return xml }
        var result = xml
        for match in runs.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var run = String(result[range])
            let underline = #"<w:u\s+w:val="(?!none")[^"]*"[^>]*/>"#
            guard run.contains("<w:tab/>"),
                  run.range(of: underline, options: .regularExpression) != nil,
                  let tab = run.range(of: "<w:tab/>") else { continue }
            run.replaceSubrange(tab, with: "<w:t>\(line)</w:t>")
            run = run.replacingOccurrences(of: "<w:tab/>", with: "<w:t>______</w:t>")
                .replacingOccurrences(of: underline, with: "", options: .regularExpression)
            result.replaceSubrange(range, with: run)
        }
        return result
    }
}
