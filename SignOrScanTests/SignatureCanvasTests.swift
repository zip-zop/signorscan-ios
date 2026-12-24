import PencilKit
import SwiftUI
import Testing
import UIKit
@testable import SignOrScan

/// PencilKit flips black ink to white in dark mode, which hid signatures on the white pad.
@Test @MainActor func drawnInkStaysVisibleInDarkMode() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let canvas = PKCanvasView()
    let host = UIHostingController(rootView: SignatureCanvas(canvas: canvas, hasSignature: .constant(false))
        .frame(width: 300, height: 200))
    let window = UIWindow(windowScene: scene)
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }

    let points = (0...20).map { index in
        PKStrokePoint(location: CGPoint(x: 40 + index * 10, y: 100), timeOffset: Double(index) / 50,
                      size: CGSize(width: 8, height: 8), opacity: 1, force: 1, azimuth: 0, altitude: 1)
    }
    canvas.drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black),
                                                  path: PKStrokePath(controlPoints: points, creationDate: Date()))])
    try await Task.sleep(for: .seconds(1.5))

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(bounds: canvas.bounds, format: format).image { _ in
        canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
    }
    let cgImage = try #require(image.cgImage)
    var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height)
    let context = CGContext(data: &pixels, width: cgImage.width, height: cgImage.height, bitsPerComponent: 8,
                            bytesPerRow: cgImage.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    let dark = pixels.filter { $0 < 80 }.count
    #expect(dark > 300, "dark pixels: \(dark)")
}
