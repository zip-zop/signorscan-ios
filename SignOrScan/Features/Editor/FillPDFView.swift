import PDFKit
import SwiftUI
import UIKit

/// The fillable page view. Placed items are drawn as views over the pages; the stored PDF is never touched.
struct FillPDFView: UIViewRepresentable {
    let model: EditorModel
    let document: PDFDocument
    let items: [PlacedItem]
    let selection: UUID?
    let openFields: [FormField]
    let highlightColor: UIColor?
    let scrollTarget: ScrollTarget?

    func makeUIView(context: Context) -> LayoutReportingPDFView {
        let view = LayoutReportingPDFView()
        view.autoScales = true
        view.displayBox = .cropBox
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = document
        context.coordinator.configure(view)
        return view
    }

    func updateUIView(_ view: LayoutReportingPDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.refresh()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    static func dismantleUIView(_ view: LayoutReportingPDFView, coordinator: Coordinator) {
        coordinator.parent.model.visibleSpot = { nil }
        // The display document outlives this view, so highlights must not be left behind.
        coordinator.removeHighlights()
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, @preconcurrency UIEditMenuInteractionDelegate {
        var parent: FillPDFView
        private weak var view: LayoutReportingPDFView?
        private var itemViews: [UUID: ItemView] = [:]
        private var highlights: [PDFAnnotation] = []
        private var renderedFields: [FormField] = []
        private var renderedColor: UIColor?
        private var scrolledTarget: UUID?
        private var scrollViewsWithPriority = Set<ObjectIdentifier>()
        private var hasBackSwipePriority = false
        private var drag: Drag?
        private var menuSpot: PageSpot?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        private var menu: UIEditMenuInteraction?

        private struct Drag {
            let id: UUID
            let page: PDFPage
            let startCenter: CGPoint
            let startWidth: CGFloat
            let anchor: CGPoint?
            let corner: CGPoint
        }

        init(parent: FillPDFView) {
            self.parent = parent
        }

        func configure(_ view: LayoutReportingPDFView) {
            self.view = view
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            view.addGestureRecognizer(tap)
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            let menu = UIEditMenuInteraction(delegate: self)
            view.addInteraction(menu)
            self.menu = menu
            view.onLayout = { [weak self] in self?.layoutItems() }
            NotificationCenter.default.addObserver(self, selector: #selector(scaleChanged),
                                                   name: .PDFViewScaleChanged, object: view)
            parent.model.visibleSpot = { [weak self] in self?.visibleSpot() }
        }

        @objc private func scaleChanged() { layoutItems() }

        func refresh() {
            guard let view else { return }
            if view.document !== parent.document {
                view.document = parent.document
                renderedFields = []
                highlights = []
            }
            updateHighlights()
            layoutItems()
            configureScrollPriority(in: view)
            if let target = parent.scrollTarget, target.id != scrolledTarget,
               let page = parent.document.page(at: target.pageIndex) {
                scrolledTarget = target.id
                view.go(to: target.rect.insetBy(dx: 0, dy: -80), on: page)
                DispatchQueue.main.async { [weak self] in self?.layoutItems() }
            }
        }

        func removeHighlights() {
            for highlight in highlights { highlight.page?.removeAnnotation(highlight) }
            highlights = []
            renderedFields = []
        }

        private func updateHighlights() {
            let fields = parent.highlightColor == nil ? [] : parent.openFields
            guard fields != renderedFields || parent.highlightColor != renderedColor else { return }
            removeHighlights()
            renderedFields = fields
            renderedColor = parent.highlightColor
            guard let color = parent.highlightColor else { return }
            for field in fields {
                guard let page = parent.document.page(at: field.pageIndex) else { continue }
                let highlight = PDFAnnotation(bounds: field.bounds, forType: .square, withProperties: nil)
                highlight.color = .clear
                highlight.interiorColor = color.withAlphaComponent(0.32)
                highlight.shouldPrint = false
                page.addAnnotation(highlight)
                highlights.append(highlight)
            }
        }

        // MARK: Layout

        func layoutItems() {
            configureBackSwipePriority()
            guard let view, let container = view.documentView else { return }
            let ids = Set(parent.items.map(\.id))
            for (id, itemView) in itemViews where !ids.contains(id) {
                itemView.removeFromSuperview()
                itemViews[id] = nil
            }
            let unit = container.convert(CGPoint(x: 1, y: 0), to: view)
            let zero = container.convert(CGPoint.zero, to: view)
            let zoom = max(0.01, hypot(unit.x - zero.x, unit.y - zero.y))
            for item in parent.items {
                guard let page = parent.document.page(at: item.placement.pageIndex),
                      let frame = try? ItemFrame(placement: item.placement, width: item.width,
                                                 aspectRatio: item.content.aspectRatio,
                                                 cropBox: page.bounds(for: .cropBox)) else { continue }
                func point(_ vector: CGVector, _ distance: CGFloat) -> CGPoint {
                    let pagePoint = CGPoint(x: frame.center.x + vector.dx * distance,
                                            y: frame.center.y + vector.dy * distance)
                    return view.convert(view.convert(pagePoint, from: page), to: container)
                }
                let center = point(item.placement.right, 0)
                let right = point(item.placement.right, frame.width / 2)
                let down = point(item.placement.down, frame.height / 2)
                let size = CGSize(width: 2 * hypot(right.x - center.x, right.y - center.y),
                                  height: 2 * hypot(down.x - center.x, down.y - center.y))
                let itemView = itemViews[item.id] ?? ItemView()
                if itemView.superview !== container {
                    container.addSubview(itemView)
                    itemViews[item.id] = itemView
                    itemView.layer.zPosition = 1_000
                }
                itemView.configure(item: item, size: size, zoom: zoom, selected: parent.selection == item.id)
                itemView.center = center
                itemView.transform = CGAffineTransform(rotationAngle: atan2(right.y - center.y, right.x - center.x))
                itemView.accessibilityCustomActions = accessibilityActions(for: item)
            }
        }

        private func accessibilityActions(for item: PlacedItem) -> [UIAccessibilityCustomAction] {
            let model = parent.model
            return [
                UIAccessibilityCustomAction(name: "Delete") { _ in model.delete(item.id); return true },
                UIAccessibilityCustomAction(name: "Larger") { _ in model.scale(item.id, by: 1.15); return true },
                UIAccessibilityCustomAction(name: "Smaller") { _ in model.scale(item.id, by: 0.87); return true },
                UIAccessibilityCustomAction(name: item.kind.usesInk ? "Redraw" : "Edit") { _ in
                    model.edit(item.id)
                    return true
                }
            ]
        }

        private func configureScrollPriority(in view: UIView) {
            if let scroll = view as? UIScrollView,
               scrollViewsWithPriority.insert(ObjectIdentifier(scroll)).inserted {
                scroll.panGestureRecognizer.require(toFail: pan)
            }
            for child in view.subviews { configureScrollPriority(in: child) }
        }

        /// Without this, dragging an item rightwards triggers the navigation swipe-back.
        private func configureBackSwipePriority() {
            guard !hasBackSwipePriority, let view else { return }
            var responder: UIResponder? = view
            while let next = responder?.next, (next as? UIViewController)?.navigationController == nil {
                responder = next
            }
            guard let navigation = (responder?.next as? UIViewController)?.navigationController else { return }
            navigation.interactivePopGestureRecognizer?.require(toFail: pan)
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                navigation.interactiveContentPopGestureRecognizer?.require(toFail: pan)
            }
            #endif
            hasBackSwipePriority = true
        }

        // MARK: Hit testing

        private func item(at point: CGPoint) -> PlacedItem? {
            guard let view else { return nil }
            let ordered = parent.items.sorted { first, _ in first.id == parent.selection }
            return ordered.first { item in
                guard let itemView = itemViews[item.id] else { return false }
                return itemView.hitArea.contains(itemView.convert(point, from: view))
            }
        }

        private func handle(at point: CGPoint) -> ItemView.Handle? {
            guard let view, let id = parent.selection, let itemView = itemViews[id] else { return nil }
            return itemView.handle(at: itemView.convert(point, from: view))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan, let view else { return true }
            let location = pan.location(in: view)
            return handle(at: location) != nil || item(at: location) != nil
        }

        // MARK: Gestures

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let location = gesture.location(in: view)
            let model = parent.model
            if handle(at: location) == .delete, let id = parent.selection {
                model.delete(id)
                return
            }
            if let item = item(at: location) {
                if model.selection == item.id {
                    model.edit(item.id)
                } else {
                    model.selection = item.id
                }
                return
            }
            guard let page = view.page(for: location, nearest: false) else {
                model.selection = nil
                return
            }
            let point = view.convert(location, to: page)
            let index = parent.document.index(for: page)
            if let field = parent.openFields.first(where: {
                $0.pageIndex == index && $0.bounds.insetBy(dx: -6, dy: -6).contains(point)
            }) {
                model.fill(field.kind, target: .field(field), label: field.label)
            } else if model.selection != nil {
                model.selection = nil
            } else if let spot = spot(at: location, on: page) {
                menuSpot = spot
                menu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: location))
            }
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view else { return }
            let location = gesture.location(in: view)
            switch gesture.state {
            case .began:
                drag = startDrag(at: CGPoint(x: location.x - gesture.translation(in: view).x,
                                             y: location.y - gesture.translation(in: view).y))
            case .changed:
                guard let drag else { return }
                let translation = gesture.translation(in: view)
                if let anchor = drag.anchor {
                    resize(drag, anchor: anchor, to: CGPoint(x: drag.corner.x + translation.x,
                                                             y: drag.corner.y + translation.y))
                } else {
                    move(drag, to: CGPoint(x: drag.startCenter.x + translation.x,
                                           y: drag.startCenter.y + translation.y))
                }
            case .ended, .cancelled, .failed:
                drag = nil
            default:
                break
            }
        }

        private func startDrag(at location: CGPoint) -> Drag? {
            guard let view else { return nil }
            var corner = handle(at: location)
            let dragged = corner != nil ? parent.items.first { $0.id == parent.selection } : item(at: location)
            guard let item = dragged, let itemView = itemViews[item.id],
                  let page = parent.document.page(at: item.placement.pageIndex) else { return nil }
            if corner == .delete { corner = nil }
            parent.model.selection = item.id
            let center = view.convert(item.placement.center, from: page)
            return Drag(id: item.id, page: page, startCenter: center, startWidth: item.width,
                        anchor: corner.map { view.convert(itemView.contentCorner($0.opposite), from: itemView) },
                        corner: corner.map { view.convert(itemView.cornerPoint($0), from: itemView) } ?? center)
        }

        private func move(_ drag: Drag, to center: CGPoint) {
            guard let view, let item = parent.items.first(where: { $0.id == drag.id }),
                  let page = view.page(for: center, nearest: true) else { return }
            let index = parent.document.index(for: page)
            var placement = item.placement
            if index != placement.pageIndex, let spot = spot(at: center, on: page) {
                placement = SignaturePlacement(pageIndex: index, center: spot.point,
                                               right: spot.right, down: spot.down)
            } else {
                placement.center = view.convert(center, to: page)
            }
            parent.model.update(drag.id, placement: placement, width: item.width)
        }

        /// Scales uniformly while the opposite corner stays put.
        private func resize(_ drag: Drag, anchor: CGPoint, to point: CGPoint) {
            guard let view, var placement = parent.items.first(where: { $0.id == drag.id })?.placement else { return }
            let diagonal = CGVector(dx: drag.corner.x - anchor.x, dy: drag.corner.y - anchor.y)
            let length = diagonal.dx * diagonal.dx + diagonal.dy * diagonal.dy
            guard length > 1 else { return }
            let projected = ((point.x - anchor.x) * diagonal.dx + (point.y - anchor.y) * diagonal.dy) / length
            let factor = max(10 / max(10, drag.startWidth), projected)
            let center = CGPoint(x: anchor.x + (drag.startCenter.x - anchor.x) * factor,
                                 y: anchor.y + (drag.startCenter.y - anchor.y) * factor)
            placement.center = view.convert(center, to: drag.page)
            parent.model.update(drag.id, placement: placement, width: drag.startWidth * factor)
        }

        // MARK: Spots

        private func spot(at point: CGPoint, on page: PDFPage) -> PageSpot? {
            guard let view else { return nil }
            let index = parent.document.index(for: page)
            let center = view.convert(point, to: page)
            let x = view.convert(CGPoint(x: point.x + 1, y: point.y), to: page)
            let y = view.convert(CGPoint(x: point.x, y: point.y + 1), to: page)
            let rightLength = hypot(x.x - center.x, x.y - center.y)
            let downLength = hypot(y.x - center.x, y.y - center.y)
            guard index >= 0, index < parent.document.pageCount, rightLength > 0, downLength > 0,
                  rightLength.isFinite, downLength.isFinite else { return nil }
            return PageSpot(pageIndex: index, point: center,
                            right: CGVector(dx: (x.x - center.x) / rightLength, dy: (x.y - center.y) / rightLength),
                            down: CGVector(dx: (y.x - center.x) / downLength, dy: (y.y - center.y) / downLength))
        }

        private func visibleSpot() -> PageSpot? {
            guard let view else { return nil }
            let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            guard let page = view.page(for: middle, nearest: true) else { return nil }
            let onPage = view.convert(page.bounds(for: .cropBox), from: page).intersection(view.bounds)
            return spot(at: onPage.isNull ? middle : CGPoint(x: onPage.midX, y: onPage.midY), on: page)
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let spot = menuSpot else { return nil }
            let model = parent.model
            return UIMenu(children: FieldKind.allCases.map { kind in
                UIAction(title: kind.title) { _ in model.fill(kind, target: .spot(spot)) }
            })
        }
    }
}

/// Reports layout so overlays can follow PDFView's page arrangement.
final class LayoutReportingPDFView: PDFView {
    var onLayout: () -> Void = {}

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout()
    }
}

/// Draws one placed item, with resize and delete handles when selected.
final class ItemView: UIView {
    enum Handle: CaseIterable {
        case topLeft, bottomLeft, bottomRight, delete

        var opposite: Handle {
            switch self {
            case .topLeft: .bottomRight
            case .bottomLeft: .delete
            case .bottomRight: .topLeft
            case .delete: .bottomLeft
            }
        }
    }

    private var item: PlacedItem?
    private var selected = false
    private var zoom: CGFloat = 1
    private var contentSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    private var content: CGRect {
        CGRect(x: bounds.midX - contentSize.width / 2, y: bounds.midY - contentSize.height / 2,
               width: contentSize.width, height: contentSize.height)
    }

    /// The handle box has a minimum on-screen size so handles never cover small values.
    private var selectionBox: CGRect {
        content.insetBy(dx: -max(4, (48 - contentSize.width * zoom) / 2) / zoom,
                        dy: -max(4, (34 - contentSize.height * zoom) / 2) / zoom)
    }

    var hitArea: CGRect { selectionBox.insetBy(dx: -6 / zoom, dy: -6 / zoom) }

    func configure(item: PlacedItem, size: CGSize, zoom: CGFloat, selected: Bool) {
        let changed = item != self.item || selected != self.selected || zoom != self.zoom || size != contentSize
        self.item = item
        self.selected = selected
        self.zoom = zoom
        contentSize = size
        let scale = min(8, max(1, traitCollection.displayScale * zoom))
        if contentScaleFactor != scale { contentScaleFactor = scale }
        if changed {
            let box = selectionBox.size
            bounds = CGRect(x: 0, y: 0, width: box.width + 28 / zoom, height: box.height + 28 / zoom)
            setNeedsDisplay()
        }
        if case .text(let value) = item.content {
            accessibilityLabel = "\(item.kind.title): \(value)"
        } else {
            accessibilityLabel = item.kind.title
        }
    }

    func cornerPoint(_ handle: Handle) -> CGPoint {
        point(handle, of: selectionBox)
    }

    /// The corner of the value itself, which stays fixed while the opposite handle is dragged.
    func contentCorner(_ handle: Handle) -> CGPoint {
        point(handle, of: content)
    }

    private func point(_ handle: Handle, of rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .delete: CGPoint(x: rect.maxX, y: rect.minY)
        }
    }

    func handle(at point: CGPoint) -> Handle? {
        let reach = 20 / zoom
        return Handle.allCases
            .map { ($0, hypot(cornerPoint($0).x - point.x, cornerPoint($0).y - point.y)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }?.0
    }

    override func draw(_ rect: CGRect) {
        guard let item, let context = UIGraphicsGetCurrentContext() else { return }
        let area = content
        switch item.content {
        case .ink(let signature):
            let unit = area.width / max(1, item.width)
            let lineWidth = min(max(0.5, item.width * signature.relativeLineWidth),
                                min(item.width, item.height) / 2) * unit
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for stroke in signature.strokes {
                let points = stroke.map {
                    CGPoint(x: area.minX + $0.x * area.width, y: area.minY + $0.y * area.height)
                }
                guard let first = points.first else { continue }
                context.move(to: first)
                if points.count == 1 { context.addLine(to: CGPoint(x: first.x + 0.01, y: first.y + 0.01)) }
                for point in points.dropFirst() { context.addLine(to: point) }
                context.strokePath()
            }
        case .text(let value):
            let metrics = TextMetrics(value, fontSize: 100 * area.height / max(1, TextMetrics(value).height))
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: area.minX, y: area.maxY - metrics.descent)
            CTLineDraw(metrics.line, context)
            context.restoreGState()
        }
        guard selected else { return }
        let accent = UIColor.systemBlue
        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(1.5 / zoom)
        context.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
        context.stroke(selectionBox)
        context.setLineDash(phase: 0, lengths: [])
        for handle in Handle.allCases {
            let center = cornerPoint(handle)
            let radius = (handle == .delete ? 10 : 6) / zoom
            let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.setFillColor((handle == .delete ? UIColor.systemRed : UIColor.white).cgColor)
            context.fillEllipse(in: circle)
            context.setStrokeColor((handle == .delete ? UIColor.white : accent).cgColor)
            context.setLineWidth(1.5 / zoom)
            if handle == .delete {
                let cross = circle.insetBy(dx: radius * 0.62, dy: radius * 0.62)
                context.move(to: CGPoint(x: cross.minX, y: cross.minY))
                context.addLine(to: CGPoint(x: cross.maxX, y: cross.maxY))
                context.move(to: CGPoint(x: cross.maxX, y: cross.minY))
                context.addLine(to: CGPoint(x: cross.minX, y: cross.maxY))
                context.strokePath()
            } else {
                context.strokeEllipse(in: circle)
            }
        }
    }
}
