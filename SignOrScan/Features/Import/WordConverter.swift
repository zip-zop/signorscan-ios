import OSLog
import PDFKit
import UIKit
import UniformTypeIdentifiers
import WebKit

enum WordConversionError: LocalizedError, Equatable {
    case tooLarge, passwordProtected, unreadable, tooManyPages, timedOut

    var errorDescription: String? {
        let advice = "Save it as a PDF and import that instead."
        return switch self {
        case .tooLarge: "This Word document is larger than 20 MB. \(advice)"
        case .passwordProtected: "This Word document is password-protected. Remove the password, then import it again."
        case .unreadable: "This Word document couldn't be read. It may be damaged or password-protected. \(advice)"
        case .tooManyPages: "This Word document is longer than 200 pages. \(advice)"
        case .timedOut: "Converting this Word document took too long. \(advice)"
        }
    }
}

/// Converts Word documents to PDF on the device with WebKit. Layout is approximate.
@MainActor
enum WordConverter {
    static let maximumBytes = 20 * 1024 * 1024
    static let maximumPages = 200
    nonisolated static let fileExtensions: Set<String> = ["doc", "docx"]
    static var contentTypes: [UTType] {
        ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc"].compactMap { UTType($0) }
    }

    static func pdf(from data: Data, fileExtension: String,
                    timeout: Duration = .seconds(30)) async throws -> Data {
        guard data.count <= maximumBytes else { throw WordConversionError.tooLarge }
        let format = try format(of: data, fileExtension: fileExtension.lowercased())
        try Task.checkCancellation()

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("word-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { remove(folder) }

        let prepared = format == "docx"
            ? await Task.detached(priority: .userInitiated) { WordLayout.prepare(data) }.value
            : WordLayout.Prepared(data: data)
        let file = folder.appendingPathComponent("document.\(format)")
        try prepared.data.write(to: file, options: [.atomic, .completeFileProtection])

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 612, height: 792),
                                configuration: try await offlineConfiguration())
        // WebKit lays out most reliably inside a window; index 0 keeps it behind the app.
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?
            .insertSubview(webView, at: 0)
        defer {
            webView.stopLoading()
            webView.removeFromSuperview()
        }

        let load = WebLoad()
        try await load.load(file, in: webView, timeout: timeout)
        let layout = try await adjustLayout(in: webView, paper: prepared.paper)
        try Task.checkCancellation()
        return try render(webView, layout: layout)
    }

    /// Word files can point at online content, so every remote request is blocked.
    static func offlineConfiguration() async throws -> WKWebViewConfiguration {
        let rules = ["^https?:", "^wss?:", "^ftp:"]
            .map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
            .joined(separator: ",")
        guard let list = try await WKContentRuleListStore.default()?
            .compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: "[\(rules)]")
        else { throw WordConversionError.unreadable }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.add(list)
        return configuration
    }

    private static func format(of data: Data, fileExtension: String) throws -> String {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return "docx" }
        guard data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) else {
            throw WordConversionError.unreadable
        }
        // An encrypted .docx is stored in the older .doc container.
        if fileExtension == "docx" { throw WordConversionError.passwordProtected }
        return "doc"
    }

    private struct PageLayout {
        let width: CGFloat
        let height: CGFloat
        let top: CGFloat
        let bottom: CGFloat
    }

    /// Used for `.doc` files, whose paper size isn't known.
    private static func height(forWidth width: CGFloat) -> CGFloat {
        switch Int(width) {
        case 612: 792
        case 595: 842
        case 792: 612
        case 842: 595
        default: (width * 11 / 8.5).rounded()
        }
    }

    /// The converter describes one endless page. This restores paper margins, column widths,
    /// and page breaks, shrinks tables that would be cut off, and reports the paper size.
    private static func adjustLayout(in webView: WKWebView, paper: CGSize?) async throws -> PageLayout {
        let script = #"""
        (() => {
          const page = document.body.querySelector(':scope > div');
          const viewport = document.querySelector('meta[name=viewport]');
          const width = /width=(\d+)/.exec(viewport ? viewport.content : '');
          const style = page ? getComputedStyle(page) : null;
          const result = [width ? Number(width[1]) : 612,
                          style ? parseFloat(style.paddingTop) : 36,
                          style ? parseFloat(style.paddingBottom) : 72];
          if (page) {
            for (const name of ['min-height', 'padding-top', 'padding-bottom']) page.style.setProperty(name, '0');
          }
          document.querySelectorAll('td > div').forEach(cell => {
            if (cell.style.maxWidth) cell.style.width = cell.style.maxWidth;
          });
          document.querySelectorAll('table').forEach(table => {
            const available = table.parentElement.clientWidth
              - parseFloat(getComputedStyle(table.parentElement).paddingLeft)
              - parseFloat(getComputedStyle(table.parentElement).paddingRight);
            if (table.offsetWidth > available + 1) table.style.zoom = available / table.offsetWidth;
          });
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          const breaks = [];
          while (walker.nextNode()) if (walker.currentNode.data.includes('\f')) breaks.push(walker.currentNode);
          for (const node of breaks) {
            const rest = node.splitText(node.data.indexOf('\f'));
            rest.data = rest.data.replace(/\f/g, '');
            const marker = document.createElement('div');
            marker.style.pageBreakAfter = 'always';
            rest.parentNode.insertBefore(marker, rest);
          }
          // WebKit prints at 80% to leave room; zooming back keeps Word's text size and margins.
          document.body.style.zoom = '1.25';
          return result.join();
        })()
        """#
        guard let result = try await webView.evaluateJavaScript(script) as? String else {
            throw WordConversionError.unreadable
        }
        let values = result.split(separator: ",").compactMap { Double($0) }
        guard values.count == 3, values.allSatisfy(\.isFinite) else { throw WordConversionError.unreadable }
        let width = min(max(values[0], 200), 1600)
        // The section's own paper size wins when it matches what the converter laid out.
        let known = paper.flatMap { abs($0.width - width) < 2 ? $0.height : nil }
        let layout = PageLayout(width: width, height: known ?? height(forWidth: width),
                                top: min(max(values[1], 18), 96), bottom: min(max(values[2], 18), 96))
        webView.frame.size = CGSize(width: layout.width, height: layout.height)
        return layout
    }

    private static func render(_ webView: WKWebView, layout: PageLayout) throws -> Data {
        let paper = CGRect(x: 0, y: 0, width: layout.width, height: layout.height)
        let renderer = PageRenderer(paper: paper, printable: CGRect(
            x: 0, y: layout.top, width: paper.width, height: paper.height - layout.top - layout.bottom))
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        let count = renderer.numberOfPages
        guard count > 0 else { throw WordConversionError.unreadable }
        guard count <= maximumPages else { throw WordConversionError.tooManyPages }
        let data = UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
            for index in 0..<count {
                context.beginPage()
                renderer.drawPage(at: index, in: paper)
            }
        }
        guard PDFDocument(data: data)?.pageCount == count else { throw WordConversionError.unreadable }
        return data
    }

    private static func remove(_ folder: URL) {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Logger(subsystem: "com.zipzop.signorscan", category: "import")
                .error("Couldn't remove a temporary conversion folder")
        }
    }
}

private final class PageRenderer: UIPrintPageRenderer {
    private let paper: CGRect
    private let printable: CGRect

    init(paper: CGRect, printable: CGRect) {
        self.paper = paper
        self.printable = printable
        super.init()
    }

    override var paperRect: CGRect { paper }
    override var printableRect: CGRect { printable }
}

/// Waits for one local file to load, with a time limit and cancellation.
@MainActor
private final class WebLoad: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(_ file: URL, in webView: WKWebView, timeout: Duration) async throws {
        try Task.checkCancellation()
        webView.navigationDelegate = self
        let timer = Task {
            try await Task.sleep(for: timeout)
            finish(.failure(WordConversionError.timedOut))
        }
        defer { timer.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                webView.loadFileURL(file, allowingReadAccessTo: file)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
        -> WKNavigationActionPolicy {
        switch navigationAction.request.url?.scheme {
        case "file", "about": .allow
        default: .cancel
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(WordConversionError.unreadable))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(.failure(WordConversionError.unreadable))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(WordConversionError.unreadable))
    }
}
