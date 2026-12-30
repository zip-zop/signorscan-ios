import CoreGraphics
import Foundation
import PDFKit
import Vision

/// Finds blanks to fill: signature widgets, form widgets, and ruled lines that have a nearby label.
/// Detection is approximate and on-device.
actor FieldDetector {
    private let document: PDFDocument

    init(data: Data) throws {
        guard let document = PDFDocument(data: data), !document.isLocked else { throw SigningError.invalidDocument }
        self.document = document
    }

    var pageCount: Int { document.pageCount }

    static func detect(in data: Data) async throws -> [FormField] {
        let detector = try FieldDetector(data: data)
        var fields: [FormField] = []
        for index in 0..<(await detector.pageCount) {
            fields += try await detector.fields(onPage: index)
        }
        return fields
    }

    func fields(onPage index: Int) throws -> [FormField] {
        try Task.checkCancellation()
        guard let page = document.page(at: index) else { throw SigningError.invalidDocument }
        let crop = page.bounds(for: .cropBox).standardized
        guard crop.minX.isFinite, crop.minY.isFinite, crop.width.isFinite, crop.height.isFinite,
              crop.width > 0, crop.height > 0 else { throw SigningError.invalidDocument }
        let rotation = ((page.rotation % 360) + 360) % 360

        var fields = widgetFields(on: page, index: index, crop: crop, rotation: rotation)
        // Content normally reads upright after page rotation; fall back to raw page space if it does not.
        for orientation in rotation == 0 ? [0] : [rotation, 0] {
            let found = try lineFields(on: page, index: index, geometry: DisplayGeometry(crop: crop, rotation: orientation))
            if !found.isEmpty {
                fields += found.filter { field in
                    !fields.contains { $0.bounds.intersects(field.bounds) }
                }
                break
            }
        }
        return readingOrder(fields, geometry: DisplayGeometry(crop: crop, rotation: rotation))
    }

    private func readingOrder(_ fields: [FormField], geometry: DisplayGeometry) -> [FormField] {
        let placed = fields.map { (field: $0, frame: geometry.displayRect($0.bounds)) }
            .sorted { $0.frame.minY > $1.frame.minY }
        var rows: [[(field: FormField, frame: CGRect)]] = []
        for entry in placed {
            if let first = rows.last?.first, first.frame.minY - entry.frame.minY < 8 {
                rows[rows.count - 1].append(entry)
            } else {
                rows.append([entry])
            }
        }
        return rows.flatMap { $0.sorted { $0.frame.minX < $1.frame.minX }.map(\.field) }
    }

    private func widgetFields(on page: PDFPage, index: Int, crop: CGRect, rotation: Int) -> [FormField] {
        let geometry = DisplayGeometry(crop: crop, rotation: rotation)
        return page.annotations.compactMap { annotation in
            guard annotation.type == "Widget", annotation.shouldDisplay else { return nil }
            let bounds = annotation.bounds.intersection(crop)
            guard !bounds.isNull, !bounds.isEmpty else { return nil }
            let kind: FieldKind
            let label = annotation.fieldName ?? ""
            switch annotation.widgetFieldType {
            case .signature: kind = .signature
            case .text: kind = FieldKind.classify(label)
            default: return nil
            }
            return FormField(pageIndex: index, bounds: bounds, kind: kind, label: label,
                             right: geometry.right, down: geometry.down)
        }
    }

    private func lineFields(on page: PDFPage, index: Int, geometry: DisplayGeometry) throws -> [FormField] {
        var raster = try PageRaster(page: page, geometry: geometry)
        var (words, dotted) = embeddedWords(on: page, geometry: geometry)
        // Set for scans that are crooked or upside down; everything below then works on a straightened page.
        var tilt: CGFloat = 0
        if words.isEmpty {
            tilt = raster.skew()
            if tilt != 0 { raster = try PageRaster(page: page, geometry: geometry, tilt: tilt) }
            var recognized = try recognizedWords(in: raster.image, size: geometry.size)
            if recognized.upsideDown {
                tilt += .pi
                raster = try PageRaster(page: page, geometry: geometry, tilt: tilt)
                recognized = try recognizedWords(in: raster.image, size: geometry.size)
            }
            words = recognized.words
        }
        let segments = TextSegment.group(words)
        let lines = try raster.horizontalLines() + dotted
        let width = geometry.size.width

        func field(_ area: CGRect, _ segment: TextSegment) -> FormField {
            let label = segment.text.trimmingCharacters(in: CharacterSet(charactersIn: ":*. "))
            return geometry.field(area, tilt: tilt, pageIndex: index, kind: FieldKind.classify(label), label: label)
        }

        var (fields, tableLines) = cellFields(lines: lines, segments: segments, raster: raster, field: field)

        var labels = [Int: (segment: Int, placement: LabelPlacement)]()
        var used = Set<Int>()
        for placement in [LabelPlacement.left, .below, .above, .farLeft] {
            for (lineIndex, line) in lines.enumerated()
            where labels[lineIndex] == nil && !tableLines.contains(lineIndex) {
                let candidates = segments.indices.filter { !used.contains($0) && segments[$0].isLabel }
                    .compactMap { index -> (Int, CGFloat)? in
                        placement.distance(from: segments[index], to: line, among: segments).map { (index, $0) }
                    }
                if let best = candidates.min(by: { $0.1 < $1.1 }) {
                    labels[lineIndex] = (best.0, placement)
                    used.insert(best.0)
                }
            }
        }

        fields += lines.enumerated().compactMap { lineIndex, line -> FormField? in
            guard let match = labels[lineIndex] else { return nil }
            let segment = segments[match.segment]
            let kind = FieldKind.classify(segment.text)
            let isWide = line.maxX - line.minX > width * 0.72
            if isWide && (segment.isUppercase || kind == .text || match.placement == .above) { return nil }

            // The nearest other line above, as on single-spaced forms.
            let lineAbove = lines.filter {
                $0.y > line.y + 3 && $0.minX < line.maxX && $0.maxX > line.minX
            }.map { $0.y - line.y }.min() ?? .greatestFiniteMagnitude
            if match.placement != .above && raster.inkDensity(above: line, upTo: min(12, lineAbove - 3)) > 0.05 {
                return nil
            }

            let ceiling = segments.filter {
                $0.bounds.minY > line.y + 2 && $0.bounds.maxX > line.minX && $0.bounds.minX < line.maxX
            }.map { $0.bounds.minY - line.y - 1 }.min() ?? 30
            let height = max(9, min(max(14, min(30, ceiling)), lineAbove - 1))
            let area = CGRect(x: line.minX, y: line.y + 1, width: line.maxX - line.minX, height: height)
                .intersection(CGRect(origin: .zero, size: geometry.size))
            guard !area.isNull, area.height >= 8 else { return nil }
            return field(area, segment)
        }
        return fields
    }

    /// Fill-in tables: an empty cell to the right of a labeled one. Also returns the lines that are table borders.
    private func cellFields(lines: [RuledLine], segments: [TextSegment], raster: PageRaster,
                            field: (CGRect, TextSegment) -> FormField) -> ([FormField], Set<Int>) {
        var fields: [FormField] = []
        var borders = Set<Int>()
        let ordered = lines.indices.sorted { lines[$0].y > lines[$1].y }
        for (position, top) in ordered.enumerated() {
            let upper = lines[top]
            guard let bottom = ordered.dropFirst(position + 1).first(where: {
                abs(lines[$0].minX - upper.minX) < 5 && abs(lines[$0].maxX - upper.maxX) < 5
                    && upper.y - lines[$0].y > 4
            }) else { continue }
            let lower = lines[bottom]
            guard (9...80).contains(upper.y - lower.y) else { continue }
            let edges = raster.verticalEdges(from: upper.minX - 3, to: upper.maxX + 3,
                                             between: lower.y + 2, and: upper.y - 2)
            guard edges.count >= 3, let first = edges.first, let last = edges.last,
                  first < upper.minX + 4, last > upper.maxX - 4 else { continue }
            borders.formUnion([top, bottom])
            var label: TextSegment?
            for (left, right) in zip(edges, edges.dropFirst()) {
                let cell = CGRect(x: left + 1, y: lower.y + 1, width: right - left - 2, height: upper.y - lower.y - 2)
                let inside = segments.filter { cell.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) }
                if !inside.isEmpty {
                    label = inside.count == 1 && inside[0].isLabel ? inside[0] : nil
                } else if let caption = label, cell.width >= 36, raster.inkDensity(in: cell.insetBy(dx: 2, dy: 2)) < 0.02 {
                    fields.append(field(CGRect(x: cell.minX, y: cell.minY, width: cell.width,
                                               height: min(cell.height, 30)), caption))
                    label = nil
                }
            }
        }
        return (fields, borders)
    }

    /// Words in the page's own text, plus blanks drawn as rows of dots.
    private func embeddedWords(on page: PDFPage, geometry: DisplayGeometry) -> ([TextWord], [RuledLine]) {
        guard let text = page.string,
              let dots = try? NSRegularExpression(pattern: #"\.{5,}|…{2,}"#),
              let pattern = try? NSRegularExpression(pattern: #"[^\s_]+"#) else { return ([], []) }
        func bounds(_ range: NSRange) -> CGRect? {
            guard let selection = page.selection(for: range) else { return nil }
            let bounds = selection.bounds(for: page)
            return bounds.isEmpty || bounds.isNull ? nil : geometry.displayRect(bounds)
        }
        var remaining = text as NSString
        var lines: [RuledLine] = []
        for match in dots.matches(in: text, range: NSRange(location: 0, length: remaining.length)) {
            remaining = remaining.replacingCharacters(
                in: match.range, with: String(repeating: " ", count: match.range.length)) as NSString
            if let dotted = bounds(match.range), dotted.width >= 40 {
                lines.append(RuledLine(minX: dotted.minX, maxX: dotted.maxX, y: dotted.minY + 1))
            }
        }
        let words = pattern.matches(in: remaining as String, range: NSRange(location: 0, length: remaining.length))
            .compactMap { match -> TextWord? in
                bounds(match.range).map { TextWord(text: remaining.substring(with: match.range), bounds: $0) }
            }
        return (words, lines)
    }

    private func recognizedWords(in image: CGImage, size: CGSize) throws -> (words: [TextWord], upsideDown: Bool) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        try Task.checkCancellation()
        var words: [TextWord] = []
        var reversed = 0
        let observations = request.results ?? []
        for observation in observations {
            if observation.topRight.x < observation.topLeft.x { reversed += 1 }
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            var start = text.startIndex
            for part in text.split(whereSeparator: { $0 == " " || $0 == "_" }) {
                guard let range = text.range(of: part, range: start..<text.endIndex) else { continue }
                start = range.upperBound
                guard let box = try candidate.boundingBox(for: range)?.boundingBox else { continue }
                words.append(TextWord(text: String(part),
                                      bounds: CGRect(x: box.minX * size.width, y: box.minY * size.height,
                                                     width: box.width * size.width, height: box.height * size.height)))
            }
        }
        return (words, reversed * 2 > observations.count)
    }
}

/// Maps between unrotated page coordinates and the upright, origin-based space the reader sees.
struct DisplayGeometry: Sendable {
    let crop: CGRect
    let rotation: Int

    var size: CGSize {
        rotation == 90 || rotation == 270 ? CGSize(width: crop.height, height: crop.width) : crop.size
    }

    var transform: CGAffineTransform {
        let base = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
        let turn: CGAffineTransform = switch rotation {
        case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: crop.width)
        case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: crop.width, ty: crop.height)
        case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: crop.height, ty: 0)
        default: .identity
        }
        return base.concatenating(turn)
    }

    var right: CGVector {
        let inverse = transform.inverted()
        return CGVector(dx: inverse.a, dy: inverse.b)
    }

    var down: CGVector {
        let inverse = transform.inverted()
        return CGVector(dx: -inverse.c, dy: -inverse.d)
    }

    func displayRect(_ rect: CGRect) -> CGRect { rect.applying(transform) }
    func pageRect(_ rect: CGRect) -> CGRect { rect.applying(transform.inverted()) }

    /// A field found at `area` on a page straightened by `tilt`, moved back to where the blank really is.
    func field(_ area: CGRect, tilt: CGFloat, pageIndex: Int, kind: FieldKind, label: String) -> FormField {
        var placed = area
        var (across, below) = (right, down)
        if tilt != 0 {
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let turn = CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: tilt)
                .translatedBy(x: -middle.x, y: -middle.y)
            let center = CGPoint(x: area.midX, y: area.midY).applying(turn)
            placed.origin = CGPoint(x: center.x - area.width / 2, y: center.y - area.height / 2)
            var toPage = transform.inverted()
            (toPage.tx, toPage.ty) = (0, 0)
            let direction = CGPoint(x: cos(tilt), y: sin(tilt)).applying(toPage)
            let downward = CGPoint(x: sin(tilt), y: -cos(tilt)).applying(toPage)
            across = CGVector(dx: direction.x, dy: direction.y)
            below = CGVector(dx: downward.x, dy: downward.y)
        }
        return FormField(pageIndex: pageIndex, bounds: pageRect(placed), kind: kind, label: label,
                         right: across, down: below)
    }
}

struct TextWord {
    let text: String
    let bounds: CGRect
}

struct TextSegment {
    var text: String
    var bounds: CGRect

    var isUppercase: Bool { text == text.uppercased() && text != text.lowercased() }

    /// Captions are short; sentences that merely mention "signature" or "date" are not fields.
    var isLabel: Bool {
        text.count <= 45 && text.split(separator: " ").count <= 6
            && !text.hasSuffix(".") && !text.hasSuffix("?")
    }

    static func group(_ words: [TextWord]) -> [TextSegment] {
        var rows: [[TextWord]] = []
        for word in words.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            if let last = rows.last?.first,
               abs(last.bounds.midY - word.bounds.midY) < max(last.bounds.height, word.bounds.height) * 0.5 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        return rows.flatMap { row -> [TextSegment] in
            var segments: [TextSegment] = []
            for word in row.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                if let last = segments.last,
                   word.bounds.minX - last.bounds.maxX < max(6, word.bounds.height * 0.9) {
                    segments[segments.count - 1].text += " " + word.text
                    segments[segments.count - 1].bounds = last.bounds.union(word.bounds)
                } else {
                    segments.append(TextSegment(text: word.text, bounds: word.bounds))
                }
            }
            return segments
        }
    }
}

struct RuledLine {
    let minX: CGFloat
    let maxX: CGFloat
    let y: CGFloat
}

private enum LabelPlacement {
    case left, below, above, farLeft

    func distance(from segment: TextSegment, to line: RuledLine, among segments: [TextSegment]) -> CGFloat? {
        let label = segment.bounds
        switch self {
        case .left:
            let gap = line.minX - label.maxX
            guard gap > -8, gap <= 36, label.minY >= line.y - 8, label.minY <= line.y + 10 else { return nil }
            return gap
        case .below:
            let gap = line.y - label.maxY
            guard gap > -4, gap <= 16, label.minX >= line.minX - 14, label.midX <= line.maxX,
                  label.minX <= line.minX + (line.maxX - line.minX) * 0.6 else { return nil }
            return max(0, gap) + (label.minX - line.minX) * 0.05
        case .above:
            let gap = label.minY - line.y
            guard gap >= -2, gap <= 24, abs(label.minX - line.minX) <= 14 else { return nil }
            // A line hugging text and no longer than it is an underline, not a blank.
            if gap <= 6 && line.maxX - line.minX <= label.width + 12 { return nil }
            return gap
        case .farLeft:
            // Aligned columns put labels far from their lines, with nothing in between.
            let gap = line.minX - label.maxX
            guard gap > 36, gap <= 240, label.minY >= line.y - 6, label.minY <= line.y + 8,
                  segment.text.hasSuffix(":") || FieldKind.classify(segment.text) != .text,
                  !segments.contains(where: {
                      $0.bounds.minX >= label.maxX && $0.bounds.minX < line.minX
                          && $0.bounds.minY < label.maxY && $0.bounds.maxY > label.minY
                  }) else { return nil }
            return gap
        }
    }
}

/// An upright grayscale rendering of a page with a locally thresholded ink mask.
private struct PageRaster {
    let image: CGImage
    private let dark: [Bool]
    private let width: Int
    private let height: Int
    private let scale: CGFloat
    private let size: CGSize

    init(page: PDFPage, geometry: DisplayGeometry, tilt: CGFloat = 0) throws {
        guard let pdfPage = page.pageRef else { throw DetectionError.renderFailed }
        let size = geometry.size
        let scale = min(2, 1600 / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        var bytes = [UInt8](repeating: 255, count: width * height)
        let rendered: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: -tilt)
            context.translateBy(x: -size.width / 2, y: -size.height / 2)
            context.concatenate(geometry.transform)
            context.drawPDFPage(pdfPage)
            return context.makeImage()
        }
        guard let rendered else { throw DetectionError.renderFailed }
        try Task.checkCancellation()
        image = rendered
        self.width = width
        self.height = height
        self.scale = scale
        self.size = size
        dark = Self.threshold(bytes, width: width, height: height)
    }

    /// Compares each pixel with its neighborhood so shadows and uneven scan lighting do not hide lines.
    private static func threshold(_ bytes: [UInt8], width: Int, height: Int) -> [Bool] {
        let stride = width + 1
        var sums = [Int](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            var row = 0
            for x in 0..<width {
                row += Int(bytes[y * width + x])
                sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row
            }
        }
        var dark = [Bool](repeating: false, count: width * height)
        let radius = 10
        for y in 0..<height {
            let top = max(0, y - radius), bottom = min(height, y + radius + 1)
            for x in 0..<width {
                let left = max(0, x - radius), right = min(width, x + radius + 1)
                let total = sums[bottom * stride + right] - sums[top * stride + right]
                    - sums[bottom * stride + left] + sums[top * stride + left]
                let mean = total / ((bottom - top) * (right - left))
                dark[y * width + x] = Int(bytes[y * width + x]) < mean - 14
            }
        }
        return dark
    }

    /// Follows thin ink to the right, tolerating the slight skew of scanned pages.
    func horizontalLines() throws -> [RuledLine] {
        var visited = [Bool](repeating: false, count: width * height)
        var lines: [RuledLine] = []
        let minimumLength = Int(40 * scale)
        for y in 0..<height {
            if y.isMultiple(of: 64) { try Task.checkCancellation() }
            for x in 0..<width where dark[y * width + x] && !visited[y * width + x] {
                var row = y, last = x, lastRow = y, column = x, gap = 0
                var rowTotal = 0, samples = 0
                while column < width && gap <= 2 {
                    if let next = [row, row - 1, row + 1].first(where: {
                        $0 >= 0 && $0 < height && dark[$0 * width + column]
                    }) {
                        row = next
                        last = column
                        lastRow = next
                        gap = 0
                        rowTotal += next
                        samples += 1
                        for marked in max(0, next - 2)...min(height - 1, next + 2) {
                            visited[marked * width + column] = true
                        }
                    } else {
                        gap += 1
                    }
                    column += 1
                }
                let length = last - x
                guard length >= minimumLength, abs(lastRow - y) <= max(3, length / 20),
                      isThin(from: x, to: last, startRow: y, endRow: lastRow) else { continue }
                let meanRow = CGFloat(rowTotal) / CGFloat(max(1, samples))
                lines.append(RuledLine(minX: CGFloat(x) / scale, maxX: CGFloat(last + 1) / scale,
                                       y: size.height - (meanRow + 0.5) / scale))
            }
        }
        return lines.sorted { $0.maxX - $0.minX > $1.maxX - $1.minX }.reduce(into: []) { result, line in
            if !result.contains(where: {
                abs($0.y - line.y) < 4 && $0.minX < line.maxX && line.minX < $0.maxX
            }) {
                result.append(line)
            }
        }
    }

    private func isThin(from start: Int, to end: Int, startRow: Int, endRow: Int) -> Bool {
        var thick = 0
        for sample in 1...12 {
            let x = start + (end - start) * sample / 13
            let row = startRow + (endRow - startRow) * sample / 13
            var run = 0
            for y in max(0, row - 8)...min(height - 1, row + 8) {
                run = dark[y * width + x] ? run + 1 : 0
                if run > Int(4 * scale) { thick += 1; break }
            }
        }
        return thick <= 3
    }

    /// Text sits directly on underlined words; a fillable blank has empty space above it.
    func inkDensity(above line: RuledLine, upTo reach: CGFloat) -> CGFloat {
        guard reach > 5 else { return 0 }
        return inkDensity(in: CGRect(x: line.minX, y: line.y + 4, width: line.maxX - line.minX, height: reach - 4))
    }

    /// The share of dark pixels in an area given in upright page points.
    func inkDensity(in area: CGRect) -> CGFloat {
        let rows = max(0, Int((size.height - area.maxY) * scale))..<max(0, min(height, Int((size.height - area.minY) * scale)))
        let columns = max(0, Int(area.minX * scale))..<max(0, min(width, Int(area.maxX * scale)))
        guard !rows.isEmpty, !columns.isEmpty else { return 0 }
        var count = 0
        for y in rows {
            for x in columns where dark[y * width + x] { count += 1 }
        }
        return CGFloat(count) / CGFloat(rows.count * columns.count)
    }

    /// Positions of vertical rules that cross the whole band between two horizontal lines.
    func verticalEdges(from minX: CGFloat, to maxX: CGFloat, between bottom: CGFloat, and top: CGFloat) -> [CGFloat] {
        let rows = max(0, Int((size.height - top) * scale))..<max(0, min(height, Int((size.height - bottom) * scale)))
        let columns = max(0, Int(minX * scale))..<max(0, min(width, Int(maxX * scale)))
        guard rows.count >= 6, !columns.isEmpty else { return [] }
        var edges: [CGFloat] = []
        var previous = -10
        for x in columns where rows.count(where: { dark[$0 * width + x] }) * 10 >= rows.count * 9 {
            if x - previous > 3 { edges.append(CGFloat(x) / scale) }
            previous = x
        }
        return edges
    }

    /// The angle text runs at, counterclockwise, when a scan is crooked by up to 10 degrees.
    func skew() -> CGFloat {
        var points: [(CGFloat, CGFloat)] = []
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) where dark[y * width + x] {
                points.append((CGFloat(x), CGFloat(y)))
            }
        }
        guard points.count > 200 else { return 0 }
        // At the right angle, ink piles into the fewest rows.
        func sharpness(_ degrees: CGFloat) -> Int {
            let slope = tan(degrees * .pi / 180)
            var rows = [Int](repeating: 0, count: height + width)
            for (x, y) in points {
                let row = Int((y + x * slope + CGFloat(width) / 2) / 2)
                if rows.indices.contains(row) { rows[row] += 1 }
            }
            return rows.reduce(0) { $0 + $1 * $1 }
        }
        let best = stride(from: CGFloat(-10), through: 10, by: 0.5).map { ($0, sharpness($0)) }
            .max { $0.1 < $1.1 }
        guard let best, abs(best.0) >= 1, best.1 > sharpness(0) * 11 / 10 else { return 0 }
        return best.0 * .pi / 180
    }
}

private enum DetectionError: LocalizedError {
    case renderFailed

    var errorDescription: String? { "Couldn't inspect this PDF for fields." }
}
