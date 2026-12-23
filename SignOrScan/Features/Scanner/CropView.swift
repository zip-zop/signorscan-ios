import SwiftUI
import UIKit

/// Drag the corners or edges of the page over the original photo, with a magnifier for precision.
struct CropView: View {
    @Environment(\.dismiss) private var dismiss
    let page: ScanSession.Page
    let onDone: (Quad) -> Void

    @State private var quad: Quad
    @State private var image: UIImage?
    @State private var dragStart: Quad?
    @State private var active: CGPoint?

    init(page: ScanSession.Page, onDone: @escaping (Quad) -> Void) {
        self.page = page
        self.onDone = onDone
        _quad = State(initialValue: page.edits.quad)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                if let image {
                    let frame = fittedFrame(image.size, in: geometry.size)
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                        outline(in: frame)
                        ForEach(0..<4, id: \.self) { index in
                            handle(at: place(quad[index], in: frame), size: 26, label: cornerName(index)) {
                                drag([index], translation: $0, frame: frame)
                            }
                            handle(at: place(midpoint(index), in: frame), size: 18, label: "Edge \(index + 1)") {
                                drag([index, (index + 1) % 4], translation: $0, frame: frame)
                            }
                        }
                        if let active { magnifier(image, at: active, frame: frame, in: geometry.size) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(16)
            .background(Color.black)
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(quad)
                        dismiss()
                    }
                    .disabled(quad != .full && !quad.isUsable)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Auto") { quad = page.detected }
                    Spacer()
                    Button("Whole photo") { quad = .full }
                }
            }
            .task {
                image = await UIImage(contentsOfFile: page.source.path)?.byPreparingForDisplay()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func fittedFrame(_ image: CGSize, in container: CGSize) -> CGRect {
        let scale = min(container.width / image.width, container.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private func place(_ point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
    }

    private func midpoint(_ index: Int) -> CGPoint {
        let a = quad[index], b = quad[(index + 1) % 4]
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    private func cornerName(_ index: Int) -> String {
        ["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"][index]
    }

    private func outline(in frame: CGRect) -> some View {
        Path { path in
            path.addLines(quad.corners.map { place($0, in: frame) })
            path.closeSubpath()
        }
        .stroke(quad == .full || quad.isUsable ? Color.blue : Color.red, lineWidth: 2)
    }

    private func handle(at point: CGPoint, size: CGFloat, label: String,
                        onDrag: @escaping (CGSize) -> Void) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().stroke(.blue, lineWidth: 3))
            .frame(width: size, height: size)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .position(point)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { onDrag($0.translation) }
                .onEnded { _ in
                    dragStart = nil
                    active = nil
                })
            .accessibilityLabel(label)
    }

    private func drag(_ corners: [Int], translation: CGSize, frame: CGRect) {
        let start = dragStart ?? quad
        dragStart = start
        var updated = start
        for index in corners {
            updated[index] = CGPoint(x: start[index].x + translation.width / frame.width,
                                     y: start[index].y + translation.height / frame.height)
        }
        quad = updated
        let points = corners.map { updated[$0] }
        active = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                         y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
    }

    private func magnifier(_ image: UIImage, at point: CGPoint, frame: CGRect, in container: CGSize) -> some View {
        let diameter: CGFloat = 110
        let zoom: CGFloat = 2.5
        let onLeft = place(point, in: frame).x > container.width / 2
        return Image(uiImage: image)
            .resizable()
            .frame(width: frame.width * zoom, height: frame.height * zoom)
            .offset(x: diameter / 2 - point.x * frame.width * zoom,
                    y: diameter / 2 - point.y * frame.height * zoom)
            .frame(width: diameter, height: diameter, alignment: .topLeading)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .overlay {
                Image(systemName: "plus").foregroundStyle(.blue)
            }
            .position(x: onLeft ? diameter / 2 : container.width - diameter / 2, y: diameter / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
