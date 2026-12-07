import SwiftUI
import WebKit
import Vision
import PhotosUI

// HouseSplit runs the same screens as the web version (../index.html, bundled into the app),
// shown full-screen in a web view. Native code only adds what a web view lacks on its own:
// alert/confirm pop-ups, the iOS share sheet, and reading receipts from a photo (Apple's on-device text recognition).

@main
struct HouseSplitApp: App {
    var body: some Scene {
        WindowGroup {
            HouseSplitView()
                .ignoresSafeArea()
                .background(Color(red: 0.118, green: 0.122, blue: 0.133))
                .preferredColorScheme(.dark) // light status-bar text on the dark app
        }
    }
}

struct HouseSplitView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "native")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.uiDelegate = context.coordinator
        webView.scrollView.contentInsetAdjustmentBehavior = .never // the page handles the notch itself
        webView.scrollView.bounces = false
        webView.isOpaque = false
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        context.coordinator.webView = webView
        if let page = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKUIDelegate, WKScriptMessageHandler, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
        weak var webView: WKWebView?

        private func present(_ vc: UIViewController) {
            guard let root = webView?.window?.rootViewController else { return }
            var top = root
            while let next = top.presentedViewController { top = next }
            if let pop = vc.popoverPresentationController, let view = webView { // iPad
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
            }
            top.present(vc, animated: true)
        }

        // JavaScript alert()
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            present(alert)
        }

        // JavaScript confirm()
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            present(alert)
        }

        // window.webkit.messageHandlers.native.postMessage({ share: text } | { filename, content } | { scan: true })
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let how = body["scan"] as? String {
                if how == "camera" { openCamera() } else if how == "library" { openLibrary() } else { chooseReceiptSource() }
                return
            }
            var items: [Any] = []
            if let text = body["share"] as? String {
                items = [text]
            } else if let name = body["filename"] as? String, let content = body["content"] as? String {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                guard (try? content.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
                items = [file]
            }
            if !items.isEmpty { present(UIActivityViewController(activityItems: items, applicationActivities: nil)) }
        }

        // ---- Receipt scanning ----
        private func chooseReceiptSource() {
            let sheet = UIAlertController(title: "Scan a receipt", message: "Lay the receipt flat, in good light, and fit the whole thing in.", preferredStyle: .actionSheet)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                sheet.addAction(UIAlertAction(title: "Take photo", style: .default) { _ in self.openCamera() })
            }
            sheet.addAction(UIAlertAction(title: "Choose from Photos", style: .default) { _ in self.openLibrary() })
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in self.sendScan(["error": "cancelled"]) })
            present(sheet)
        }

        private func openCamera() {
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                return sendScan(["error": "This device has no camera. Tap Upload to choose a photo instead."])
            }
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            present(picker)
        }

        private func openLibrary() {
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            present(picker)
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            picker.dismiss(animated: true)
            if let image = info[.originalImage] as? UIImage { readText(in: image) } else { sendScan(["error": "cancelled"]) }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            sendScan(["error": "cancelled"])
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return sendScan(["error": "cancelled"]) }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async {
                    if let image = object as? UIImage { self.readText(in: image) } else { self.sendScan(["error": "Could not open that photo."]) }
                }
            }
        }

        // Finds every piece of text and where it sits on the page (0–1, top-left origin); the page groups it into lines.
        private func readText(in image: UIImage) {
            guard let cgImage = image.cgImage else { return sendScan(["error": "Could not open that photo."]) }
            webView?.evaluateJavaScript("window.receiptScanning && receiptScanning()")
            let preview = previewDataURL(image)
            let request = VNRecognizeTextRequest { request, error in
                let found = (request.results as? [VNRecognizedTextObservation]) ?? []
                let words: [[String: Any]] = found.compactMap { obs in
                    guard let text = obs.topCandidates(1).first?.string else { return nil }
                    let box = obs.boundingBox
                    return ["t": text, "x": box.minX, "y": 1 - box.maxY, "w": box.width, "h": box.height]
                }
                DispatchQueue.main.async {
                    self.sendScan(error != nil ? ["error": "Could not read that photo.", "image": preview] : ["words": words, "image": preview])
                }
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // keep prices and product codes exactly as printed
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { DispatchQueue.main.async { self.sendScan(["error": "Could not read that photo."]) } }
            }
        }

        // A smaller, upright copy of the photo for the page to show (keeps memory and the hand-over small).
        private func previewDataURL(_ image: UIImage) -> String {
            let longest = max(image.size.width, image.size.height), scale = min(1, 1400 / max(longest, 1))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpeg = small.jpegData(compressionQuality: 0.7) else { return "" }
            return "data:image/jpeg;base64," + jpeg.base64EncodedString()
        }

        private func sendScan(_ result: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: result), let json = String(data: data, encoding: .utf8) else { return }
            webView?.evaluateJavaScript("window.receiptScanned && receiptScanned(\(json))")
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
