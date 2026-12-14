import Foundation
import WebKit
import Flutter

// site-pdf-ios-wkdownload-v1
// No URLSession refetch, cookie export, or page-script modification.

extension InAppWebView {
    func ocrPdfActionPolicy(
        _ policy: WKNavigationActionPolicy,
        action: WKNavigationAction
    ) -> WKNavigationActionPolicy {
        if #available(iOS 14.5, *),
           policy == .allow,
           action.shouldPerformDownload,
           let receiver = ocrSitePdfReceiveStorage as? OCRSitePdfReceiver,
           receiver.isArmed,
           receiver.sourceMatches(),
           receiver.allowsTarget(action.request.url) {
            return .download
        }

        return policy
    }

    func ocrHandlePdfCall(
        _ call: FlutterMethodCall,
        result: @escaping FlutterResult
    ) -> Bool {
        let methods = [
            "ocrSitePdfArm",
            "ocrSitePdfSnapshot",
            "ocrSitePdfCancel"
        ]

        guard methods.contains(call.method) else {
            return false
        }

        guard #available(iOS 14.5, *) else {
            result(FlutterError(
                code: "unsupported",
                message: "iOS 14.5 or later is required",
                details: nil
            ))
            return true
        }

        let receiver: OCRSitePdfReceiver

        if let existing = ocrSitePdfReceiveStorage as? OCRSitePdfReceiver {
            receiver = existing
        } else {
            receiver = OCRSitePdfReceiver(webView: self)
            ocrSitePdfReceiveStorage = receiver
        }

        switch call.method {
        case "ocrSitePdfArm":
            guard let arguments = call.arguments as? [String: Any],
                  let directory = arguments["directory"] as? String else {
                result(FlutterError(
                    code: "file",
                    message: "Invalid destination",
                    details: nil
                ))
                return true
            }

            if let code = receiver.arm(directory: directory) {
                result(FlutterError(
                    code: code,
                    message: "PDF receipt could not start",
                    details: nil
                ))
            } else {
                result(nil)
            }

        case "ocrSitePdfSnapshot":
            result(receiver.snapshot())

        case "ocrSitePdfCancel":
            receiver.cancel()
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }

        return true
    }
}

@available(iOS 14.5, *)
final class OCRSitePdfReceiver: NSObject, WKDownloadDelegate {
    private static let limit: Int64 = 256 * 1024 * 1024

    private weak var webView: InAppWebView?
    private var activeDownload: WKDownload?
    private var timer: Timer?
    private var directory: URL?
    private var temporaryFile: URL?
    private var sourceKey: String?

    private var state = "idle"
    private var code = ""
    private var received: Int64 = 0
    private var total: Int64 = -1
    private var deadline = Date.distantFuture

    var isArmed: Bool {
        return state == "armed"
    }

    init(webView: InAppWebView) {
        self.webView = webView
        super.init()
    }

    private func secure(_ url: URL) -> Bool {
        return url.scheme?.lowercased() == "https"
            && url.user == nil
            && url.password == nil
            && (url.port == nil || url.port == 443)
    }

    private func viewerKey(_ url: URL?) -> String? {
        guard let url = url,
              secure(url),
              url.host?.lowercased() == "pdftoshokan.com",
              url.path.range(
                of: #"^/pdf/view[0-9]+/web/viewer[.]html$"#,
                options: .regularExpression
              ) != nil,
              var components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
              ) else {
            return nil
        }

        // PDF.js may update its fragment while scrolling.
        components.fragment = nil
        return components.url?.absoluteString
    }

    func sourceMatches() -> Bool {
        guard let original = sourceKey,
              let current = viewerKey(webView?.url) else {
            return false
        }

        return original == current
    }

    func allowsTarget(_ url: URL?) -> Bool {
        guard let url = url,
              url.absoluteString.utf8.count <= 16384 else {
            return false
        }

        if url.scheme?.lowercased() == "blob" {
            let text = url.absoluteString

            guard text.hasPrefix("blob:"),
                  let inner = URL(string: String(text.dropFirst(5))),
                  secure(inner),
                  inner.host?.lowercased() == "pdftoshokan.com",
                  inner.query == nil,
                  inner.fragment == nil,
                  inner.path.range(
                    of: #"^/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#,
                    options: .regularExpression
                  ) != nil else {
                return false
            }

            return true
        }

        return secure(url)
            && url.host?.lowercased() == "n3.pdftoshokan.com"
            && url.path.lowercased().hasSuffix(".pdf")
    }

    func arm(directory path: String) -> String? {
        if state == "armed" || state == "downloading" {
            return "busy"
        }

        guard let key = viewerKey(webView?.url) else {
            return "source"
        }

        let manager = FileManager.default

        guard let support = manager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return "file"
        }

        let expected = support
            .appendingPathComponent("native-webview-pdf-v1", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        let requested = URL(fileURLWithPath: path, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        guard requested.path == expected.path else {
            return "file"
        }

        var isDirectory: ObjCBool = false

        guard manager.fileExists(
            atPath: requested.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            return "file"
        }

        cancel()

        directory = requested
        temporaryFile = nil
        sourceKey = key
        state = "armed"
        code = ""
        received = 0
        total = -1
        deadline = Date().addingTimeInterval(120)

        let newTimer = Timer(
            timeInterval: 0.25,
            repeats: true
        ) { [weak self] _ in
            self?.tick()
        }

        timer = newTimer
        RunLoop.main.add(newTimer, forMode: .common)

        return nil
    }

    func wantsResponse(_ response: URLResponse) -> Bool {
        guard isArmed,
              sourceMatches(),
              allowsTarget(response.url) else {
            return false
        }

        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            return false
        }

        let mime = response.mimeType?.lowercased() ?? ""

        return mime == "application/pdf"
            || mime == "application/x-pdf"
            || (
                mime == "application/octet-stream"
                && response.suggestedFilename?.lowercased().hasSuffix(".pdf") == true
            )
    }

    @discardableResult
    func attach(_ download: WKDownload) -> Bool {
        guard state == "armed" else {
            return false
        }

        guard sourceMatches() else {
            fail("source")
            download.cancel(nil)
            return true
        }

        if let request = download.originalRequest,
           !allowsTarget(request.url) {
            fail("target")
            download.cancel(nil)
            return true
        }

        activeDownload = download
        download.delegate = self
        state = "downloading"
        deadline = Date().addingTimeInterval(600)

        return true
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        guard activeDownload === download,
              state == "downloading",
              sourceMatches() else {
            completionHandler(nil)
            fail("source")
            return
        }

        guard allowsTarget(response.url) else {
            completionHandler(nil)
            fail("target")
            return
        }

        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            completionHandler(nil)
            fail("interrupted")
            return
        }

        let mime = response.mimeType?.lowercased() ?? ""
        let pdfMime = mime == "application/pdf"
            || mime == "application/x-pdf"
        let binaryPdf = mime == "application/octet-stream"
            && suggestedFilename.lowercased().hasSuffix(".pdf")

        guard pdfMime || binaryPdf else {
            completionHandler(nil)
            fail("mime")
            return
        }

        total = response.expectedContentLength

        guard total <= Self.limit else {
            completionHandler(nil)
            fail("too-large")
            return
        }

        guard let root = directory else {
            completionHandler(nil)
            fail("file")
            return
        }

        // WKDownload requires a destination that does not already exist.
        // The server-supplied filename is never used as a local path.
        let destination = root.appendingPathComponent(
            "ocr-ios-\(UUID().uuidString).tmp",
            isDirectory: false
        )

        guard !FileManager.default.fileExists(atPath: destination.path) else {
            completionHandler(nil)
            fail("file")
            return
        }

        temporaryFile = destination
        completionHandler(destination)
    }

    func download(
        _ download: WKDownload,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        decisionHandler: @escaping (WKDownload.RedirectPolicy) -> Void
    ) {
        guard activeDownload === download,
              state == "downloading",
              sourceMatches(),
              allowsTarget(request.url) else {
            decisionHandler(.cancel)
            fail("target")
            return
        }

        decisionHandler(.allow)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard activeDownload === download,
              state == "downloading" else {
            return
        }

        guard sourceMatches() else {
            fail("source")
            return
        }

        guard let file = temporaryFile,
              let attributes = try? FileManager.default.attributesOfItem(
                atPath: file.path
              ),
              let size = attributes[.size] as? NSNumber else {
            fail("file")
            return
        }

        received = size.int64Value

        guard received >= 8, received <= Self.limit else {
            fail(received > Self.limit ? "too-large" : "file")
            return
        }

        total = received
        state = "completed"
        code = ""
        timer?.invalidate()
        timer = nil
        download.delegate = nil
        activeDownload = nil

        // Dart validates the PDF header and SHA-256, then moves this
        // temporary file into completed/. No success is assumed here.
    }

    func download(
        _ download: WKDownload,
        didFailWithError error: Error,
        resumeData: Data?
    ) {
        guard activeDownload === download,
              state == "downloading" else {
            return
        }

        // Do not persist error text, request URLs, or resumeData.
        fail("interrupted")
    }

    private func tick() {
        guard state == "armed" || state == "downloading" else {
            return
        }

        guard sourceMatches() else {
            fail("source")
            return
        }

        if Date() >= deadline {
            fail("timeout")
            return
        }

        if let download = activeDownload {
            received = max(received, download.progress.completedUnitCount)
        }

        if let file = temporaryFile,
           let attributes = try? FileManager.default.attributesOfItem(
             atPath: file.path
           ),
           let size = attributes[.size] as? NSNumber {
            received = max(received, size.int64Value)
        }

        if received > Self.limit || total > Self.limit {
            fail("too-large")
        }
    }

    func snapshot() -> [String: Any] {
        tick()

        var value: [String: Any] = [
            "state": state,
            "code": code,
            "received": received,
            "total": total
        ]

        if state == "completed", let path = temporaryFile?.path {
            value["path"] = path
        }

        return value
    }

    private func stopAndRemoveTemporary() {
        timer?.invalidate()
        timer = nil

        let file = temporaryFile
        let download = activeDownload
        activeDownload = nil
        download?.delegate = nil

        if let download = download {
            download.cancel { _ in
                if let file = file {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        } else if let file = file {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func fail(_ reason: String) {
        guard state == "armed" || state == "downloading" else {
            return
        }

        state = "failed"
        code = reason
        stopAndRemoveTemporary()
    }

    func cancel() {
        if state == "armed" || state == "downloading" {
            state = "cancelled"
            code = ""
        }

        // Only the unique .tmp file of this receiver can be removed.
        // Files already moved into completed/ are not touched.
        stopAndRemoveTemporary()
    }
}