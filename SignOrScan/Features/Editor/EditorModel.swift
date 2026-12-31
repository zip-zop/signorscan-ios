import Foundation
import Observation
import OSLog
import PDFKit

/// A location on a page plus the page-space reading directions there.
struct PageSpot: Equatable, Sendable {
    let pageIndex: Int
    let point: CGPoint
    var right = CGVector(dx: 1, dy: 0)
    var down = CGVector(dx: 0, dy: -1)
}

enum FillTarget: Equatable {
    case field(FormField)
    case spot(PageSpot)
    case replace(UUID)
}

/// Something the user still has to draw or type before it can be placed.
struct ValueRequest: Identifiable {
    let id = UUID()
    let kind: FieldKind
    let target: FillTarget
    var label = ""
    var currentText = ""
}

struct ScrollTarget: Equatable {
    let id = UUID()
    let pageIndex: Int
    let rect: CGRect
}

@Observable @MainActor
final class EditorModel {
    enum Phase { case loading, failed, editing, viewing }
    enum Version: Hashable { case signed, original }

    private(set) var phase = Phase.loading
    var version = Version.signed
    private(set) var original: Data?
    private(set) var signedData: Data?
    private(set) var document: PDFDocument?
    private(set) var fields: [FormField] = []
    private(set) var isDetecting = false
    private(set) var items: [PlacedItem] = []
    private(set) var profile = SavedProfile()
    private(set) var isSaving = false
    var selection: UUID?
    var request: ValueRequest?
    var scrollTarget: ScrollTarget?
    var error: String?

    let id: UUID
    @ObservationIgnored var visibleSpot: () -> PageSpot? = { nil }
    @ObservationIgnored private var savedItems: [PlacedItem] = []
    @ObservationIgnored private var session = SavedProfile()
    @ObservationIgnored private var detectionFinished = false
    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let profileStore: ProfileStore
    @ObservationIgnored private let today: () -> String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let analytics: Analytics
    @ObservationIgnored private let logger = Logger(subsystem: "com.zipzop.signorscan", category: "Editor")
    private static let handwritingKey = "handwrittenText"
    private static let fontKey = "handFont"
    private static let weightKey = "inkWeight"
    private static let opacityKey = "inkOpacity"
    private var prefersHandwriting: Bool { defaults.bool(forKey: Self.handwritingKey) }
    private var preferredFont: HandFont { defaults.string(forKey: Self.fontKey).flatMap(HandFont.init) ?? .casual }
    private var preferredWeight: InkWeight? { defaults.string(forKey: Self.weightKey).flatMap(InkWeight.init) }
    private var preferredOpacity: Double? { defaults.object(forKey: Self.opacityKey) as? Double }

    init(id: UUID, root: URL? = nil, profileStore: ProfileStore = ProfileStore(), defaults: UserDefaults = .standard,
         analytics: Analytics = .shared,
         today: @escaping () -> String = { Date().formatted(date: .numeric, time: .omitted) }) {
        self.id = id
        self.root = root
        self.profileStore = profileStore
        self.defaults = defaults
        self.analytics = analytics
        self.today = today
    }

    var hasSignedCopy: Bool { signedData != nil }
    var hasUnsavedChanges: Bool { items != savedItems }
    var selectedItem: PlacedItem? { items.first { $0.id == selection } }

    func load() async {
        guard phase == .loading else { return }
        do {
            let url = try DocumentStore.url(for: id, in: root)
            let id = id, root = root
            let (bytes, signed) = try await Task.detached(priority: .userInitiated) {
                (try Data(contentsOf: url), try SignedCopyStore.load(id, in: root))
            }.value
            try Task.checkCancellation()
            guard let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.pageCount > 0 else {
                throw SigningError.invalidDocument
            }
            pdf.lockFormWidgets()
            original = bytes
            document = pdf
            signedData = signed?.data
            items = signed?.items ?? []
            savedItems = items
            phase = signed == nil ? .editing : .viewing
        } catch is CancellationError {
            return
        } catch {
            report(error)
            phase = .failed
            return
        }
        do { profile = try profileStore.load() } catch { report(error) }
    }

    /// Scans pages one at a time so highlights appear as soon as each page is read.
    func detectFields() async {
        guard !detectionFinished, let original else { return }
        isDetecting = true
        defer { isDetecting = false }
        do {
            let detector = try FieldDetector(data: original)
            var found: [FormField] = []
            for index in 0..<(await detector.pageCount) {
                found += try await detector.fields(onPage: index)
                try Task.checkCancellation()
                fields = found
            }
            detectionFinished = true
            if phase == .editing && !hasSignedCopy { analytics.record(.fieldsDetected(found: !found.isEmpty)) }
        } catch is CancellationError {
        } catch {
            report(error)
        }
    }

    // MARK: Filling

    func isFilled(_ field: FormField) -> Bool {
        items.contains { nearestField(to: $0, considering: field) == field }
    }

    /// Slack around a blank reaches its neighbors on tightly spaced lines, so a value counts only for the nearest.
    private func nearestField(to item: PlacedItem, considering field: FormField) -> FormField? {
        let center = item.placement.center
        func distance(_ other: FormField) -> (CGFloat, CGFloat) {
            (hypot(max(other.bounds.minX - center.x, 0, center.x - other.bounds.maxX),
                   max(other.bounds.minY - center.y, 0, center.y - other.bounds.maxY)),
             hypot(other.bounds.midX - center.x, other.bounds.midY - center.y))
        }
        return (fields + [field]).filter {
            $0.pageIndex == item.placement.pageIndex
                && $0.bounds.insetBy(dx: -4, dy: -max(4, item.height / 2)).contains(center)
        }
        .min { distance($0) < distance($1) }
    }

    func addFromToolbar(_ kind: FieldKind) {
        let visible = visibleSpot()
        let open = fields.filter { $0.kind == kind && !isFilled($0) }
        if let field = open.first(where: { $0.pageIndex == visible?.pageIndex }) ?? open.first {
            scrollTarget = ScrollTarget(pageIndex: field.pageIndex, rect: field.bounds)
            fill(kind, target: .field(field), label: field.label)
        } else if let visible {
            fill(kind, target: .spot(visible))
        }
    }

    func fill(_ kind: FieldKind, target: FillTarget, label: String = "") {
        guard document?.allowsCommenting == true else {
            report(SigningError.protectedDocument)
            return
        }
        if let value = storedValue(kind) {
            place(value.content, font: value.font, kind: kind, target: target)
        } else {
            request = ValueRequest(kind: kind, target: target, label: label)
        }
    }

    func edit(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        var current = ""
        if case .text(let value) = item.content { current = value }
        request = ValueRequest(kind: item.kind, target: .replace(id), currentText: current)
    }

    /// What can be placed without asking. `font` is set for a typed signature or initials.
    func storedValue(_ kind: FieldKind) -> (content: PlacedItem.Content, font: HandFont?)? {
        func signature(_ drawn: CapturedSignature?, _ typed: TypedSignature?) -> (PlacedItem.Content, HandFont?)? {
            if let drawn { return (.ink(drawn), nil) }
            return typed.map { (.text($0.text), $0.font) }
        }
        return switch kind {
        case .signature:
            signature(session.signature, session.typedSignature)
                ?? signature(profile.signature, profile.typedSignature)
        case .initials:
            signature(session.initials, session.typedInitials) ?? signature(profile.initials, profile.typedInitials)
        case .name: (session.name ?? profile.name).map { (.text($0), nil) }
        case .date: (.text(today()), nil)
        case .text: nil
        }
    }

    func isRemembered(_ kind: FieldKind) -> Bool {
        switch kind {
        case .signature: profile.signature != nil || profile.typedSignature != nil
        case .initials: profile.initials != nil || profile.typedInitials != nil
        case .name: profile.name != nil
        case .date, .text: false
        }
    }

    /// Saved text offered when something has to be typed.
    func suggestions(for kind: FieldKind) -> [String] {
        guard kind == .name || kind == .text else { return [] }
        let name = [session.name ?? profile.name].compactMap { $0 }
        return name + profile.savedTexts.filter { !name.contains($0) }
    }

    /// Places a saved value without changing what is remembered.
    func reuse(_ text: String, for request: ValueRequest) {
        if request.kind == .name { session.name = text }
        place(.text(text), font: nil, kind: request.kind, target: request.target)
    }

    /// Completes a request. `remember` mirrors the on-screen switch: off also forgets a saved value,
    /// except for free text, which is only removed under Saved details.
    func provide(_ content: PlacedItem.Content, font: HandFont? = nil, remember: Bool, for request: ValueRequest) {
        var updated = profile
        var drawn: CapturedSignature?, typed: TypedSignature?
        switch content {
        case .ink(let value): drawn = value
        case .text(let value): typed = TypedSignature(text: value, font: font ?? .casual)
        }
        switch request.kind {
        case .signature:
            (session.signature, session.typedSignature) = (drawn, typed)
            (updated.signature, updated.typedSignature) = remember ? (drawn, typed) : (nil, nil)
        case .initials:
            (session.initials, session.typedInitials) = (drawn, typed)
            (updated.initials, updated.typedInitials) = remember ? (drawn, typed) : (nil, nil)
        case .name:
            session.name = typed?.text
            updated.name = remember ? typed?.text : nil
        case .text:
            if remember, let text = typed?.text { updated.remember(text: text) }
        case .date:
            break
        }
        if updated != profile {
            do {
                try profileStore.save(updated)
                profile = updated
            } catch {
                report(error)
            }
        }
        place(content, font: font, kind: request.kind, target: request.target)
    }

    private func place(_ content: PlacedItem.Content, font: HandFont?, kind: FieldKind, target: FillTarget) {
        let font = font ?? preferredFont
        var item: PlacedItem
        switch target {
        case .field(let field):
            item = .fitted(content, kind: kind, in: field, handwritten: prefersHandwriting, font: font)
        case .spot(let spot):
            let placement = SignaturePlacement(pageIndex: spot.pageIndex, center: spot.point,
                                               right: spot.right, down: spot.down)
            item = .free(content, kind: kind, at: placement, handwritten: prefersHandwriting, font: font)
        case .replace(let id):
            guard let changed = items.first(where: { $0.id == id }) else { return }
            // Redrawing a signature or initials updates every copy of it on the document.
            for index in items.indices where items[index].id == id || (kind.usesInk && items[index].kind == kind) {
                let height = items[index].height
                items[index].content = content
                if kind.usesInk {
                    if case .text = content {
                        (items[index].handwritten, items[index].font) = (true, font)
                    } else {
                        (items[index].handwritten, items[index].font) = (nil, nil)
                    }
                }
                items[index].width = max(8, height * items[index].aspectRatio)
            }
            selection = changed.id
            return
        }
        item.weight = preferredWeight
        item.opacity = preferredOpacity
        append(item)
    }

    private func append(_ item: PlacedItem) {
        items.append(item)
        selection = item.id
    }

    // MARK: Adjusting

    /// Changes the font of one value; nil means typed. The choice is used for the next one too.
    func setFont(_ font: HandFont?, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let styled = items[index].styled(handwritten: font != nil, font: font ?? .casual)
        items[index].handwritten = styled.handwritten
        items[index].font = styled.font
        update(id, placement: styled.placement, width: styled.width)
        if !items[index].isTypedSignature { defaults.set(font != nil, forKey: Self.handwritingKey) }
        if let font { defaults.set(font.rawValue, forKey: Self.fontKey) }
    }

    func setWeight(_ weight: InkWeight, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].weight = weight
        defaults.set(weight.rawValue, forKey: Self.weightKey)
    }

    func setOpacity(_ opacity: Double, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].opacity = min(max(opacity, 0.2), 1)
        defaults.set(items[index].opacity, forKey: Self.opacityKey)
    }

    func update(_ id: UUID, placement: SignaturePlacement, width: CGFloat) {
        guard let index = items.firstIndex(where: { $0.id == id }), width.isFinite, width > 0,
              let page = document?.page(at: placement.pageIndex) else { return }
        do {
            let frame = try ItemFrame(placement: placement, width: max(8, width),
                                      aspectRatio: items[index].aspectRatio,
                                      cropBox: page.bounds(for: .cropBox))
            items[index].placement = placement
            items[index].placement.center = frame.center
            items[index].width = frame.width
        } catch {
            report(error)
        }
    }

    func scale(_ id: UUID, by factor: CGFloat) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        update(id, placement: item.placement, width: item.width * factor)
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        if selection == id { selection = nil }
    }

    // MARK: Saving

    func beginEditing() {
        selection = nil
        phase = .editing
    }

    func discardChanges() {
        items = savedItems
        selection = nil
        if hasSignedCopy { phase = .viewing }
    }

    /// Writes the signed copy beside the original, or removes it when everything was deleted.
    @discardableResult
    func save() async -> Bool {
        guard let original, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        selection = nil
        let items = items, id = id, root = root
        let worker = Task.detached(priority: .userInitiated) { () throws -> Data? in
            guard !items.isEmpty else {
                try SignedCopyStore.remove(id, in: root)
                return nil
            }
            let data = try DocumentExporter.export(original: original, items: items)
            try SignedCopyStore.save(SignedCopy(data: data, items: items), for: id, in: root)
            return data
        }
        do {
            let data = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            signedData = data
            savedItems = items
            if data != nil {
                version = .signed
                phase = .viewing
                analytics.record(.documentSigned)
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            report(error)
            return false
        }
    }

    /// A protected temporary copy of the version on screen, for the share sheet.
    func shareFile(documentName: String) -> TemporarySignedPDF? {
        let signed = version == .signed && signedData != nil
        guard let data = signed ? signedData : original else { return nil }
        do {
            return try TemporarySignedPDF.create(data: data, fileName: TemporarySignedPDF.fileName(for: documentName,
                                                                                                  signed: signed))
        } catch {
            report(error)
            return nil
        }
    }

    /// Called once the share sheet reports that the file was actually sent or saved.
    func didShare() {
        analytics.record(.documentShared(signed: version == .signed && hasSignedCopy))
    }

    func report(_ error: Error) {
        logger.error("Editor operation failed: \(error.localizedDescription, privacy: .private)")
        self.error = error.localizedDescription
    }
}
