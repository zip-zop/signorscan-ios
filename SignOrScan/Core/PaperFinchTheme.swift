import SwiftUI

struct PaperFinchTheme {
    let colorScheme: ColorScheme

    var background: Color { color(light: 0xF4EFE5, dark: 0x163233) }
    var surface: Color { color(light: 0xFFFDF8, dark: 0x204345) }
    var ink: Color { color(light: 0x155C60, dark: 0xF4EFE5) }
    var secondary: Color { color(light: 0x4E716E, dark: 0xADC5C3) }
    var tint: Color { color(light: 0xBB563E, dark: 0xF7AE98) }
    var pdfBackground: Color { color(light: 0xDBE4DC, dark: 0x102829) }

    static let rust = Color(red: 187 / 255, green: 86 / 255, blue: 62 / 255)

    private func color(light: UInt32, dark: UInt32) -> Color {
        let value = colorScheme == .dark ? dark : light
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

struct PaperFinchIllustration: View {
    let ink: Color

    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * size.width / 120, y: y * size.height / 100)
            }

            var body = Path()
            body.addLines([point(13, 55), point(55, 19), point(96, 43), point(68, 59),
                           point(62, 91), point(44, 67)])
            body.closeSubpath()
            context.fill(body, with: .color(ink))
            context.stroke(body, with: .color(ink),
                           style: StrokeStyle(lineWidth: 2 * size.width / 120, lineJoin: .round))

            var wing = Path()
            wing.addLines([point(68, 59), point(106, 82), point(62, 91)])
            wing.closeSubpath()
            context.fill(wing, with: .color(PaperFinchTheme.rust))
            context.stroke(wing, with: .color(PaperFinchTheme.rust),
                           style: StrokeStyle(lineWidth: 2 * size.width / 120, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
