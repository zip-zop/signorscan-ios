import CoreGraphics
import Foundation

/// Four page corners, normalized to 0...1 with a top-left origin.
struct Quad: Equatable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    static let full = Quad(topLeft: .zero, topRight: CGPoint(x: 1, y: 0),
                           bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    subscript(index: Int) -> CGPoint {
        get { corners[index] }
        set {
            let point = CGPoint(x: min(max(newValue.x, 0), 1), y: min(max(newValue.y, 0), 1))
            switch index {
            case 0: topLeft = point
            case 1: topRight = point
            case 2: bottomRight = point
            default: bottomLeft = point
            }
        }
    }

    /// Largest movement of any corner, used to judge whether the page is holding still.
    func distance(to other: Quad) -> CGFloat {
        zip(corners, other.corners).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
    }

    var area: CGFloat {
        let points = corners
        return abs(points.indices.reduce(0) { sum, index in
            let next = points[(index + 1) % 4]
            return sum + points[index].x * next.y - next.x * points[index].y
        }) / 2
    }

    /// Perspective correction needs a simple, convex shape with its corners in order.
    var isUsable: Bool {
        let points = corners
        let turns = points.indices.map { index -> CGFloat in
            let a = points[index], b = points[(index + 1) % 4], c = points[(index + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        }
        return turns.allSatisfy { $0 > 0.0001 } && area > 0.02
    }
}

/// Decides when a steadily held page should be captured, and waits for a new page afterwards so the
/// same sheet is not scanned twice.
struct AutoCaptureTracker {
    enum Status: Equatable {
        case searching
        case holdStill(Int)
        case capture
        case waitingForNextPage
    }

    static let countdown = 3
    var tickDuration: TimeInterval = 0.6
    private var reference: Quad?
    private var stableSince: TimeInterval = 0
    private var captured: Quad?
    private var missingSince: TimeInterval?

    /// Restarts the countdown after the camera pauses, still remembering the page already captured.
    mutating func resume() {
        reference = nil
        missingSince = nil
    }

    mutating func update(_ quad: Quad?, at time: TimeInterval) -> Status {
        if let quad {
            missingSince = nil
            if let captured {
                guard quad.distance(to: captured) > 0.12 else { return .waitingForNextPage }
                self.captured = nil
            }
            if reference.map({ quad.distance(to: $0) > 0.04 }) ?? true {
                reference = quad
                stableSince = time
            }
            let remaining = Self.countdown - Int((time - stableSince) / tickDuration)
            if remaining <= 0 {
                didCapture(quad)
                return .capture
            }
            return .holdStill(remaining)
        }
        // Ignore brief detection dropouts; a longer gap means the page was removed or turned.
        let since = missingSince ?? time
        missingSince = since
        if time - since > 0.4 {
            captured = nil
            reference = nil
        }
        return captured == nil ? .searching : .waitingForNextPage
    }

    mutating func didCapture(_ quad: Quad?) {
        captured = quad
        reference = nil
        missingSince = nil
    }
}
