import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import SignOrScan

@Test func launchScreenEnablesFullDeviceSize() {
    #expect(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") is [String: Any])
}

@MainActor
@Test func brandAssetsAreIncludedInApp() throws {
    #expect(UIImage(named: "BrandMark") != nil)
    let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
    let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
    #expect(primary["CFBundleIconName"] as? String == "AppIcon")
    #expect(UIFont(name: "AlegreyaSans-Bold", size: 20) != nil)
    #expect(Bundle.main.url(forResource: "OFL", withExtension: "txt") != nil)
}

@MainActor
@Test(arguments: [ColorScheme.light, .dark])
func paperFinchTextHasReadableContrast(colorScheme: ColorScheme) throws {
    let theme = PaperFinchTheme(colorScheme: colorScheme)
    #expect(try contrastRatio(theme.ink, theme.background) >= 4.5)
    #expect(try contrastRatio(theme.secondary, theme.background) >= 4.5)
    #expect(try contrastRatio(theme.ink, theme.surface) >= 4.5)
    #expect(try contrastRatio(theme.tint, theme.surface) >= 4.5)
    #expect(try contrastRatio(PaperFinchTheme.rust, .white) >= 4.5)
}

@MainActor
@Test func paperFinchIllustrationHasFilledBodyAndWing() throws {
    let theme = PaperFinchTheme(colorScheme: .light)
    let renderer = ImageRenderer(content: PaperFinchIllustration(ink: theme.ink).frame(width: 120, height: 100))
    renderer.scale = 1
    let image = try #require(renderer.uiImage?.cgImage)
    var pixels = [UInt8](repeating: 0, count: 120 * 100 * 4)
    let rendered = pixels.withUnsafeMutableBytes { bytes in
        guard let context = CGContext(data: bytes.baseAddress, width: 120, height: 100,
                                      bitsPerComponent: 8, bytesPerRow: 120 * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                        CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 120, height: 100))
        return true
    }
    try #require(rendered)
    let opaque: [(red: Int, green: Int)] = stride(from: 0, to: pixels.count, by: 4)
        .filter { pixels[$0 + 3] > 240 }
        .map { (red: Int(pixels[$0]), green: Int(pixels[$0 + 1])) }
    let bodyPixels = opaque.filter { $0.red < $0.green }.count
    let wingPixels = opaque.filter { $0.red > $0.green * 3 / 2 }.count
    #expect(bodyPixels > 1_900)
    #expect(wingPixels > 500)
}

@MainActor
private func contrastRatio(_ first: Color, _ second: Color) throws -> Double {
    func luminance(_ color: Color) throws -> Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        try #require(UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    let values = try [luminance(first), luminance(second)].sorted()
    return (values[1] + 0.05) / (values[0] + 0.05)
}

@Test(arguments: [320.0, 346.0, 440.0, 620.0, 768.0])
func libraryMeasurementsFollowMockupWidth(width: CGFloat) {
    let layout = LibraryLayout(width: width)
    let referenceWidth = min(width, 620)
    #expect(abs(layout.size(21) / referenceWidth - 21.0 / 346.0) < 0.0001)
    #expect(abs(layout.size(48) / referenceWidth - 48.0 / 346.0) < 0.0001)
    #expect(abs(layout.size(28) / referenceWidth - 28.0 / 346.0) < 0.0001)
}

@MainActor
@Test(arguments: [DynamicTypeSize.large, .accessibility3])
func emptyLibraryAdaptsToTextSize(textSize: DynamicTypeSize) async throws {
    let container = try ModelContainer(
        for: DocumentRecord.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let host = UIHostingController(rootView: LibraryView().modelContainer(container).environment(\.dynamicTypeSize, textSize))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 440))
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }

    try await Task.sleep(for: .seconds(1))
    window.layoutIfNeeded()

    func scrollViews(in view: UIView) -> [UIScrollView] {
        let current = (view as? UIScrollView).map { [$0] } ?? []
        return current + view.subviews.flatMap { scrollViews(in: $0) }
    }

    let scroll = try #require(scrollViews(in: window).max { $0.bounds.height < $1.bounds.height })
    #expect(scroll.bounds.height > 0 && scroll.bounds.height <= 440)
    #expect(scroll.contentSize.height > 300)
    #expect(scroll.contentSize.width <= scroll.bounds.width + 1)
    if textSize == .large {
        #expect(scroll.contentSize.height <= scroll.bounds.height)
    } else {
        #expect(scroll.contentSize.height > scroll.bounds.height)
    }
}
