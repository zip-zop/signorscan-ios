import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift generate-signorscan-icon.swift <output.png>")
}

let size = 1024
guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    fatalError("Could not create sRGB color space")
}
guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    fatalError("Could not create icon drawing context")
}

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
    guard let color = CGColor(colorSpace: colorSpace, components: [red / 255, green / 255, blue / 255, 1]) else {
        fatalError("Could not create icon color")
    }
    return color
}

context.setFillColor(color(21, 92, 96))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)
context.translateBy(x: CGFloat(size) * 0.17, y: CGFloat(size) * 0.17)
let scale = CGFloat(size) * 0.66 / 72
context.scaleBy(x: scale, y: scale)
context.setLineCap(.round)
context.setLineJoin(.round)
context.setLineWidth(3.2)
context.setFillColor(color(244, 239, 229))
context.setStrokeColor(color(244, 239, 229))
context.move(to: CGPoint(x: 12, y: 38))
context.addLines(between: [CGPoint(x: 12, y: 38), CGPoint(x: 36, y: 18), CGPoint(x: 59, y: 31),
                           CGPoint(x: 43, y: 40), CGPoint(x: 40, y: 59), CGPoint(x: 30, y: 45)])
context.closePath()
context.drawPath(using: .fillStroke)

context.setLineWidth(4)
context.setFillColor(color(187, 86, 62))
context.setStrokeColor(color(187, 86, 62))
context.move(to: CGPoint(x: 43, y: 40))
context.addLines(between: [CGPoint(x: 43, y: 40), CGPoint(x: 63, y: 53), CGPoint(x: 40, y: 59)])
context.closePath()
context.drawPath(using: .fillStroke)

guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
      ) else {
    fatalError("Could not create icon image")
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fatalError("Could not write icon image")
}
