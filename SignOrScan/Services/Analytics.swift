import Foundation
import Observation
import PDFKit

/// Everything the app can report. Cases carry only fixed categories, so document contents,
/// file names and typed values can't be sent.
enum UsageEvent: Sendable {
    enum Source: String, Sendable { case pdf, word, scan }

    enum ImportFailure: String, Sendable {
        case passwordProtected, unreadable, tooLarge, tooManyPages, timedOut, other

        init(_ error: Error) {
            self = switch error {
            case DocumentStore.Failure.passwordProtected, WordConversionError.passwordProtected: .passwordProtected
            case DocumentStore.Failure.invalidPDF, WordConversionError.unreadable: .unreadable
            case WordConversionError.tooLarge: .tooLarge
            case WordConversionError.tooManyPages: .tooManyPages
            case WordConversionError.timedOut: .timedOut
            default: .other
            }
        }
    }

    case documentAdded(Source)
    case importFailed(Source, ImportFailure)
    case wordPreviewCancelled
    case fieldsDetected(found: Bool)
    case documentSigned
    case documentShared(signed: Bool)

    var name: String {
        switch self {
        case .documentAdded: "Document.added"
        case .importFailed: "Import.failed"
        case .wordPreviewCancelled: "Word.previewCancelled"
        case .fieldsDetected: "Fields.detected"
        case .documentSigned: "Document.signed"
        case .documentShared: "Document.shared"
        }
    }

    var parameters: [String: String] {
        switch self {
        case .documentAdded(let source): ["Document.source": source.rawValue]
        case .importFailed(let source, let reason): ["Import.source": source.rawValue, "Import.reason": reason.rawValue]
        case .fieldsDetected(let found): ["Fields.found": found ? "some" : "none"]
        case .documentShared(let signed): ["Document.version": signed ? "signed" : "original"]
        case .wordPreviewCancelled, .documentSigned: [:]
        }
    }
}

/// Opt-in, anonymous usage counts sent to TelemetryDeck. Nothing is sent, and no identifier exists,
/// unless the user says yes. Events are not queued or retried.
@Observable @MainActor
final class Analytics {
    enum Consent: String { case undecided, allowed, declined }

    struct Configuration: Sendable {
        let appID: String
        let namespace: String

        /// Nil until both values are set in project.yml.
        static func fromBundle(_ bundle: Bundle = .main) -> Configuration? {
            func value(_ key: String) -> String? {
                let text = bundle.object(forInfoDictionaryKey: key) as? String
                return text?.isEmpty == false ? text : nil
            }
            guard let appID = value("TelemetryAppID"), let namespace = value("TelemetryNamespace") else { return nil }
            return Configuration(appID: appID, namespace: namespace)
        }
    }

    typealias Send = @Sendable (URLRequest) async -> Void

    static let shared = Analytics()

    private static let consentKey = "usageConsent"
    private static let clientKey = "usageClientID"

    private(set) var consent: Consent
    @ObservationIgnored private let configuration: Configuration?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let send: Send
    @ObservationIgnored private let sessionID = UUID().uuidString

    var isAvailable: Bool { configuration != nil }
    var needsConsent: Bool { isAvailable && consent == .undecided }

    init(configuration: Configuration? = .fromBundle(), defaults: UserDefaults = .standard,
         send: @escaping Send = Analytics.post) {
        self.configuration = configuration
        self.defaults = defaults
        self.send = send
        consent = defaults.string(forKey: Self.consentKey).flatMap(Consent.init) ?? .undecided
    }

    func setAllowed(_ allowed: Bool) {
        consent = allowed ? .allowed : .declined
        defaults.set(consent.rawValue, forKey: Self.consentKey)
        if !allowed { defaults.removeObject(forKey: Self.clientKey) }
    }

    @discardableResult
    func record(_ event: UsageEvent) -> Task<Void, Never>? {
        guard consent == .allowed, let configuration, let request = request(for: event, configuration) else {
            return nil
        }
        return Task { [send] in await send(request) }
    }

    private func request(for event: UsageEvent, _ configuration: Configuration) -> URLRequest? {
        guard let url = URL(string: "https://nom.telemetrydeck.com/v3/")?
            .appendingPathComponent(configuration.namespace, isDirectory: true) else { return nil }
        let clientID = defaults.string(forKey: Self.clientKey) ?? UUID().uuidString
        defaults.set(clientID, forKey: Self.clientKey)

        #if DEBUG || targetEnvironment(simulator)
        let isTest = "true"
        #else
        let isTest = "false"
        #endif
        var body = event.parameters
        body["appID"] = configuration.appID
        body["clientUser"] = clientID
        body["sessionID"] = sessionID
        body["receivedAt"] = Date().ISO8601Format()
        body["type"] = event.name
        body["isTestMode"] = isTest
        body["App.version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        body["App.systemMajorVersion"] = String(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [body])
        return request.httpBody == nil ? nil : request
    }

    /// Ephemeral, so no cookies or caches are kept.
    private static let session = URLSession(configuration: .ephemeral)

    nonisolated static let post: Send = { request in
        // A lost count isn't worth telling the user about or retrying.
        _ = try? await Analytics.session.data(for: request)
    }
}
