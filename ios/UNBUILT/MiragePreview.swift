import CoreImage
import ImageIO
import WebKit

/// One warm, bundled vision model shared by the photo and RoomPlan viewfinders.
@MainActor
final class MiragePreview: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    static let shared = MiragePreview()
    nonisolated static let preference = "showMiragePreview"
    nonisolated static let revision = "mirage/4.2.2"

    private static let page = URL(string: "unbuilt-mirage://bundle/mirage.html")!
    private static let resources = [
        "mirage.html": "text/html",
        "cactus.js": "text/javascript",
        "preview.js": "text/javascript",
        "cactus.wasm": "application/wasm",
        "mirage.cact": "application/octet-stream"
    ]

    private var browser: WKWebView?
    private var loading: CheckedContinuation<WKWebView, Error>?
    private var isRunning = false

    func detections(_ pixels: CVPixelBuffer, rotation: CameraImageRotation) async throws -> [Detection] {
        guard !isRunning else { throw MotorError("Mirage behandler et andet kamerabillede.") }
        isRunning = true
        defer { isRunning = false }

        let jpeg = try await MirageFrameEncoder.shared.jpeg(pixels, rotation: rotation)
        try Task.checkCancellation()
        let browser = try await browserForInference()
        try Task.checkCancellation()
        let json: String = try await withCheckedThrowingContinuation { continuation in
            browser.callAsyncJavaScript("return await describeFrame(jpeg);", arguments: ["jpeg": jpeg],
                                        in: nil, in: .page) { result in
                switch result {
                case .success(let json as String):
                    continuation.resume(returning: json)
                case .success:
                    continuation.resume(throwing: MotorError("Mirage gav et ukendt resultat."))
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
        return try Self.decode(json)
    }

    private func browserForInference() async throws -> WKWebView {
        if let browser { return browser }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(self, forURLScheme: "unbuilt-mirage")
        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.navigationDelegate = self
        self.browser = browser
        return try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            browser.load(URLRequest(url: Self.page))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url == Self.page && action.targetFrame?.isMainFrame == true ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        browser = webView
        loading?.resume(returning: webView)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        browser = nil
        loading?.resume(throwing: error)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        self.webView(webView, didFail: nil, withError: MotorError("Mirage blev afbrudt."))
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == Self.page.host, url.query == nil,
              let type = Self.resources[url.lastPathComponent], url.path == "/" + url.lastPathComponent,
              let resource = Bundle.main.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "MirageRuntime"),
              let data = try? Data(contentsOf: resource, options: .mappedIfSafe) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": type, "Content-Length": String(data.count)])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private struct Result: Decodable {
        struct Object: Decodable {
            let name: String?
            let bbox: [Double]?
            let score: Double?
        }
        let objects: [Object]
    }

    private static let aliases = [
        "doorknob": "door handle",
        "door knob": "door handle",
        "power outlet": "electrical outlet",
        "wall outlet": "electrical outlet",
        "bookshelf": "shelving unit"
    ]

    static func decode(_ json: String) throws -> [Detection] {
        let response = try JSONDecoder().decode(Result.self, from: Data(json.utf8))
        guard let catalogue = BuildingPartCatalogue.shared else { return [] }
        return response.objects.enumerated().compactMap { index, object -> Detection? in
            guard let name = object.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let box = object.bbox, box.count == 4, box.allSatisfy({ (0...1000).contains($0) }),
                  box[0] < box[2], box[1] < box[3],
                  let score = object.score, (0...1).contains(score) else { return nil }
            let label = aliases[name] ?? name
            guard catalogue.names[label] != nil else { return nil }
            // Mirage IDs may be shared by multiple instances. The negative range is reserved for live Mirage.
            return Detection(index: -(index + 1), label: label, confidence: score,
                             box: CGRect(x: box[0] / 1000, y: box[1] / 1000,
                                         width: (box[2] - box[0]) / 1000, height: (box[3] - box[1]) / 1000),
                             modelRevision: revision)
        }.sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.index > $1.index }
    }
}

private actor MirageFrameEncoder {
    static let shared = MirageFrameEncoder()
    private let context = CIContext(options: [.cacheIntermediates: false])

    func jpeg(_ pixels: CVPixelBuffer, rotation: CameraImageRotation) throws -> String {
        let image = rotation.uprightImage(pixels)
        let longerSide = max(image.extent.width, image.extent.height)
        let scale = min(1, 640 / longerSide)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpeg = context.jpegRepresentation(of: scaled, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    options: [quality: 0.85]) else {
            throw MotorError("Kamerabilledet kunne ikke klargøres til Mirage.")
        }
        return jpeg.base64EncodedString()
    }
}
