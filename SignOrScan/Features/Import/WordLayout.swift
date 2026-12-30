import CoreGraphics
import Foundation

/// Rewrites the parts of a `.docx` that Apple's converter would otherwise drop.
/// Best effort: anything unexpected leaves the document as it was.
enum WordLayout {
    struct Prepared: Sendable {
        let data: Data
        /// Paper size in points, which the converter doesn't report.
        var paper: CGSize?
    }

    private static let part = "word/document.xml"
    private static let line = String(repeating: "_", count: 24)
    private static let limit = 30 * 1024 * 1024

    static func prepare(_ data: Data) -> Prepared {
        guard var archive = ZipArchive(data: data),
              let xml = text(part, in: archive) else { return Prepared(data: data) }
        let paper = paperSize(xml)
        var rewritten = underlinedTabsAsLines(breaksBeforeParagraphs(xml))
        rewritten = symbolsAsText(borderLinesAsText(rewritten, textWidth: textWidth(xml)))
        rewritten = notesAtEnd(rewritten, footnotes: text("word/footnotes.xml", in: archive),
                               endnotes: text("word/endnotes.xml", in: archive))
        guard rewritten != xml else { return Prepared(data: data, paper: paper) }
        archive.replace(part, with: Data(rewritten.utf8))
        return Prepared(data: archive.serialized(), paper: paper)
    }

    private static func text(_ name: String, in archive: ZipArchive) -> String? {
        archive.contents(of: name, limit: limit).flatMap { String(data: $0, encoding: .utf8) }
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
        replacing(#"(?s)<w:r(?:\s[^>]*)?(?<!/)>.*?</w:r>"#, in: xml) { match in
            var run = match[0]
            let underline = #"<w:u\s+w:val="(?!none")[^"]*"[^>]*/>"#
            guard run.contains("<w:tab/>"),
                  run.range(of: underline, options: .regularExpression) != nil,
                  let tab = run.range(of: "<w:tab/>") else { return nil }
            run.replaceSubrange(tab, with: "<w:t>\(line)</w:t>")
            return run.replacingOccurrences(of: "<w:tab/>", with: "<w:t>______</w:t>")
                .replacingOccurrences(of: underline, with: "", options: .regularExpression)
        }
    }

    /// Lines drawn as a paragraph's top or bottom border vanish, so they become typed lines.
    /// Boxes, which also have side borders, are left alone.
    static func borderLinesAsText(_ xml: String, textWidth: CGFloat) -> String {
        replacing(#"(?s)<w:p(?:\s[^>]*)?(?<!/)>.*?</w:p>"#, in: xml) { match in
            let paragraph = match[0]
            guard !paragraph.contains("<w:txbxContent"),
                  let start = paragraph.range(of: "<w:pBdr>"), let end = paragraph.range(of: "</w:pBdr>"),
                  start.upperBound <= end.lowerBound else { return nil }
            let borders = String(paragraph[start.upperBound..<end.lowerBound])
            func has(_ side: String) -> Bool {
                borders.range(of: #"<w:(?:\#(side))\s[^>]*w:val="(?!nil|none)"#, options: .regularExpression) != nil
            }
            let top = has("top"), bottom = has("bottom")
            guard top != bottom, !has("left|start"), !has("right|end") else { return nil }

            let indent = ["left", "right", "start", "end"].reduce(CGFloat(0)) { total, side in
                total + CGFloat(Double(first(#"<w:ind\s[^>]*w:\#(side)="(\d+)""#, in: paragraph) ?? "") ?? 0) / 20
            }
            let count = min(60, max(10, Int((textWidth - indent) / 6)))
            let run = "<w:r><w:t>\(String(repeating: "_", count: count))</w:t></w:r>"
            if !paragraph.contains("<w:t>") && !paragraph.contains("<w:t ") {
                return String(paragraph.dropLast("</w:p>".count)) + run + "</w:p>"
            }
            return top ? "<w:p>\(run)</w:p>" + paragraph : paragraph + "<w:p>\(run)</w:p>"
        }
    }

    /// Symbol-font characters show as unrelated glyphs, which can turn a checked box into an empty one.
    static func symbolsAsText(_ xml: String) -> String {
        let symbols: [String: [String: String]] = [
            "Wingdings": ["6C": "●", "6E": "■", "6F": "☐", "70": "☐", "71": "❑", "72": "❒", "A8": "☐",
                          "FB": "✗", "FC": "✓", "FD": "☒", "FE": "☒"],
            "Wingdings 2": ["4F": "✗", "50": "✓", "51": "☒", "52": "☒", "53": "☒", "54": "☒", "A3": "☐"],
        ]
        return replacing(#"<w:sym\s+w:font="([^"]+)"\s+w:char="(?:F0|00)?([0-9A-Fa-f]{2})"\s*/>"#, in: xml) { match in
            symbols[match[1]]?[match[2].uppercased()].map { "<w:t>\($0)</w:t>" }
        }
    }

    /// Footnotes and endnotes are dropped, so their text is listed at the end of the document.
    static func notesAtEnd(_ xml: String, footnotes: String?, endnotes: String?) -> String {
        var result = xml
        var listed: [String] = []
        for (kind, source) in [("footnote", footnotes), ("endnote", endnotes)] {
            guard let source else { continue }
            var notes: [String: [String]] = [:]
            _ = replacing(#"(?s)<w:\#(kind)\s([^>]*)(?<!/)>(.*?)</w:\#(kind)>"#, in: source) { match in
                guard !match[1].contains("w:type="), let id = first(#"w:id="(-?\d+)""#, in: match[1]) else { return nil }
                notes[id] = match[2].components(separatedBy: "</w:p>").compactMap { paragraph in
                    var words = ""
                    _ = replacing(#"<w:t(?:\s[^>]*)?(?<!/)>([^<]*)</w:t>"#, in: paragraph) {
                        words += $0[1]
                        return nil
                    }
                    return words.trimmingCharacters(in: .whitespaces).isEmpty ? nil : words
                }
                return nil
            }
            // Numbered in the order they are referenced, as Word does.
            var references: [(Range<String.Index>, String)] = []
            guard let pattern = try? NSRegularExpression(pattern: #"<w:\#(kind)Reference\s[^>]*?w:id="(\d+)"[^>]*/>"#)
            else { continue }
            for match in pattern.matches(in: result, range: NSRange(result.startIndex..., in: result)) {
                if let range = Range(match.range, in: result), let id = Range(match.range(at: 1), in: result) {
                    references.append((range, String(result[id])))
                }
            }
            for (number, reference) in references.enumerated().reversed() {
                result.replaceSubrange(reference.0, with: "<w:t>[\(number + 1)]</w:t>")
            }
            for (number, reference) in references.enumerated() {
                for paragraph in notes[reference.1] ?? [] {
                    listed.append("[\(number + 1)] \(paragraph.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        guard !listed.isEmpty, let end = result.range(of: "</w:body>") else { return result }
        let paragraphs = (["Notes"] + listed)
            .map { "<w:p><w:r><w:t xml:space=\"preserve\">\($0)</w:t></w:r></w:p>" }.joined()
        // The body's own section settings must stay last.
        let insertion = result.range(of: "<w:sectPr", options: .backwards, range: result.startIndex..<end.lowerBound)
            .flatMap { result[$0.lowerBound..<end.lowerBound].contains("</w:p>") ? nil : $0.lowerBound }
        result.insert(contentsOf: paragraphs, at: insertion ?? end.lowerBound)
        return result
    }

    static func paperSize(_ xml: String) -> CGSize? {
        guard let tag = xml.range(of: #"<w:pgSz\s[^>]*>"#, options: [.regularExpression, .backwards]) else { return nil }
        let size = String(xml[tag])
        guard let width = first(#"w:w="(\d+)""#, in: size).flatMap(Double.init),
              let height = first(#"w:h="(\d+)""#, in: size).flatMap(Double.init),
              (2000...31_680).contains(width), (2000...31_680).contains(height) else { return nil }
        return CGSize(width: width / 20, height: height / 20)
    }

    private static func textWidth(_ xml: String) -> CGFloat {
        let margins = ["left", "right"].reduce(CGFloat(0)) { total, side in
            total + CGFloat(Double(first(#"<w:pgMar\s[^>]*w:\#(side)="(\d+)""#, in: xml) ?? "") ?? 1440) / 20
        }
        return max(100, (paperSize(xml)?.width ?? 612) - margins)
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// Calls `transform` with each match and its groups; a nil result keeps the match.
    private static func replacing(_ pattern: String, in text: String,
                                  _ transform: ([String]) -> String?) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = ""
        var copied = text.startIndex
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let groups = (0..<match.numberOfRanges).map {
                Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? ""
            }
            guard let replacement = transform(groups) else { continue }
            result += text[copied..<range.lowerBound]
            result += replacement
            copied = range.upperBound
        }
        result += text[copied...]
        return result
    }
}
