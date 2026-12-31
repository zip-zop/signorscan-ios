import Foundation
import PDFKit
import Testing
import UIKit
@testable import SignOrScan

private final class Outbox: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func add(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
    var events: [[String: String]] {
        all.flatMap {
            (try? JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [[String: String]]) ?? []
        }
    }
}

@MainActor
private func analytics(_ defaults: UserDefaults, _ outbox: Outbox, configured: Bool = true) -> Analytics {
    Analytics(configuration: configured ? .init(appID: "APP", namespace: "com.example") : nil,
              defaults: defaults) { outbox.add($0) }
}

private func scratchDefaults() throws -> (UserDefaults, String) {
    let suite = "SignOrScan-test-\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}

@Test @MainActor func nothingIsSentOrIdentifiedWithoutAYes() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let outbox = Outbox()

    let undecided = analytics(defaults, outbox)
    #expect(undecided.needsConsent)
    await undecided.record(.documentSigned)?.value
    undecided.setAllowed(false)
    await undecided.record(.documentSigned)?.value

    let unconfigured = analytics(defaults, outbox, configured: false)
    unconfigured.setAllowed(true)
    await unconfigured.record(.documentSigned)?.value
    #expect(!unconfigured.needsConsent && !unconfigured.isAvailable)

    #expect(outbox.all.isEmpty)
    #expect(defaults.string(forKey: "usageClientID") == nil)
}

@Test @MainActor func allowedEventsCarryOnlyExpectedFieldsAndOptingOutForgetsTheID() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let outbox = Outbox()
    analytics(defaults, outbox).setAllowed(true)

    let reopened = analytics(defaults, outbox)
    #expect(reopened.consent == .allowed && !reopened.needsConsent)
    await reopened.record(.importFailed(.word, .init(WordConversionError.tooLarge)))?.value

    let request = try #require(outbox.all.first)
    #expect(request.url?.absoluteString == "https://nom.telemetrydeck.com/v3/com.example/")
    let event = try #require(outbox.events.first)
    #expect(event["type"] == "Import.failed" && event["Import.reason"] == "tooLarge")
    #expect(Set(event.keys) == ["appID", "clientUser", "sessionID", "receivedAt", "type", "isTestMode",
                                "App.version", "App.systemMajorVersion", "Import.source", "Import.reason"])

    reopened.setAllowed(false)
    #expect(defaults.string(forKey: "usageClientID") == nil)
    await reopened.record(.documentSigned)?.value
    #expect(outbox.all.count == 1)
}

@Test @MainActor func signingReportsCountsButNeverWhatWasTyped() async throws {
    let (defaults, suite) = try scratchDefaults()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }
    let id = UUID()
    let page = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500)).pdfData { $0.beginPage() }
    try page.write(to: DocumentStore.url(for: id, in: folder))
    let outbox = Outbox()
    let usage = analytics(defaults, outbox)
    usage.setAllowed(true)
    let model = EditorModel(id: id, root: folder, profileStore: ProfileStore(directory: folder),
                            defaults: defaults, analytics: usage)

    await model.load()
    await model.detectFields()
    model.fill(.text, target: .spot(PageSpot(pageIndex: 0, point: CGPoint(x: 200, y: 200))), label: "Secret label")
    model.provide(.text("Jordan Secret"), remember: false, for: try #require(model.request))
    #expect(await model.save())
    model.didShare()
    while outbox.all.count < 3 { await Task.yield() }

    #expect(Set(outbox.events.compactMap { $0["type"] }) == ["Fields.detected", "Document.signed", "Document.shared"])
    let sent = outbox.all.compactMap(\.httpBody).map { String(decoding: $0, as: UTF8.self) }.joined()
    #expect(!sent.contains("Secret"))
}
