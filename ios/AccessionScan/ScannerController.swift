import AVFoundation
import PhotosUI
import UIKit
import WebKit

// WKUserContentController retains its handlers. Keep the scanner owner weak.
private final class MessageRelay: NSObject, WKScriptMessageHandler {
    weak var owner: ScannerController?
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

final class ScannerController: UIViewController, WKNavigationDelegate {
    private let preview = UIView()
    private var page: WKWebView!
    private let file = Bundle.main.url(forResource: "index", withExtension: "html")
    // A constant origin keeps WebKit storage stable across bundle updates and
    // enables blob workers. The HTML is passed as bytes, never fetched.
    private let origin = URL(string: "https://accessionscan.invalid/")!
    private var frontmost = true
    private var generation = 0
    private var picking = false
    private var liveAppearance = false
    private var exportFolder: URL?
    private lazy var camera = LiveCamera(preview: preview, onFrame: { [weak self] uri, cropped in
        self?.invoke("liveFrame", [uri, cropped])
    }, onError: { [weak self] message in
        self?.invoke("liveError", [message])
    })

    override var preferredStatusBarStyle: UIStatusBarStyle { liveAppearance ? .lightContent : .default }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        guard let file, let scriptURL = Bundle.main.url(forResource: "Bridge", withExtension: "js"),
              let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
            let label = UILabel(frame: view.bounds)
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            label.numberOfLines = 0
            label.textAlignment = .center
            label.text = "The offline reader is missing.\nReinstall AccessionScan."
            view.addSubview(label)
            return
        }
        let config = WKWebViewConfiguration()
        let relay = MessageRelay()
        relay.owner = self
        config.userContentController.add(relay, name: "scanner")
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                                                               forMainFrameOnly: true))
        config.websiteDataStore = .default()
        page = WKWebView(frame: view.bounds, configuration: config)
        page.navigationDelegate = self
        page.isOpaque = false
        page.backgroundColor = .clear
        page.scrollView.backgroundColor = .clear
        page.scrollView.contentInsetAdjustmentBehavior = .never
        page.scrollView.bounces = false
        page.allowsLinkPreview = false
        preview.frame = view.bounds
        for item: UIView in [preview, page!] {
            item.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(item)
        }
        loadReader(file)
    }

    private func loadReader(_ file: URL) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
        // No remote resources. Blob workers contain the OCR engine and weights.
        let policy = """
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: blob:; \
        script-src 'unsafe-inline' 'unsafe-eval' blob:; worker-src blob:; style-src 'unsafe-inline'; \
        connect-src data: blob:; form-action 'none'; base-uri 'none'">
        """
        guard let head = data.range(of: Data("<head>".utf8)) else { return }
        var html = data
        html.insert(contentsOf: policy.utf8, at: head.upperBound)
        page.load(html, mimeType: "text/html", characterEncodingName: "utf-8", baseURL: origin)
    }

    private func local(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == origin.scheme && url.host == origin.host && url.path == origin.path &&
               url.port == nil && url.query == nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.targetFrame?.isMainFrame == true &&
                        local(navigationAction.request.url) ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        stopCamera()
        liveAppearance = false
        setNeedsStatusBarAppearanceUpdate()
        if let file { loadReader(file) }
    }

    private func invoke(_ name: String, _ values: [Any] = []) {
        guard let page, local(page.url) else { return }
        // Structured arguments keep filenames, OCR text and JPEGs out of executable JS.
        page.callAsyncJavaScript("if (typeof window[fn] === 'function') window[fn](...args)",
                                 arguments: ["fn": name, "args": values],
                                 in: nil, in: .page, completionHandler: nil)
    }

    private func stopCamera() {
        generation += 1
        camera.stop()
    }

    func suspend() {
        frontmost = false
        stopCamera()
        invoke("liveSuspend")
    }

    func resume() {
        frontmost = true
        if !picking { invoke("queueLiveResume") }
    }

    private func withPermission(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default: completion(false)
        }
    }

    private func start(_ smooth: Bool) {
        guard !picking, frontmost else { return }
        stopCamera()
        let request = generation
        withPermission { [weak self] granted in
            guard let self, self.generation == request, self.frontmost, !self.picking else { return }
            guard granted else {
                self.invoke("liveError", ["Allow camera access in Settings, or use a photo or typed ID."])
                return
            }
            self.invoke("livePreviewMode", [smooth ? "native" : "standard"])
            self.camera.start(smooth: smooth)
        }
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === page, local(page.url),
              let body = message.body as? [String: Any],
              let command = body["action"] as? String,
              let args = body["args"] as? [Any] else { return }
        switch command {
        case "appearance":
            liveAppearance = args.first as? Bool ?? false
            setNeedsStatusBarAppearanceUpdate()
        case "setLiveCrop":
            guard let v = args as? [Double], v.count == 4, v.allSatisfy({ $0.isFinite }) else { return }
            camera.setCrop(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]))
        case "startSmooth", "startLive": start(command == "startSmooth")
        case "nextFrame": if frontmost { camera.requestFrame() }
        case "stopLive": stopCamera()
        case "pick", "exportCsv":
            guard frontmost, !picking, presentedViewController == nil else { return }
            stopCamera()
            picking = true
            if command == "pick", let source = args.first as? String { pick(source) }
            else if command == "exportCsv", args.count == 2,
                    let name = args[0] as? String, let csv = args[1] as? String { export(name, csv) }
            else { finish("cancel") }
        default: break
        }
    }
}

extension ScannerController: PHPickerViewControllerDelegate, UIImagePickerControllerDelegate,
                            UINavigationControllerDelegate, UIDocumentPickerDelegate {
    private func finish(_ kind: String, _ message: String = "", image: String = "") {
        if let folder = exportFolder {
            try? FileManager.default.removeItem(at: folder)
            exportFolder = nil
        }
        picking = false
        invoke("nativeResult", [["kind": kind, "message": message, "image": image]])
    }

    private func pick(_ source: String) {
        if source == "album" {
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            present(picker, animated: true)
            return
        }
        guard source == "camera", UIImagePickerController.isSourceTypeAvailable(.camera) else {
            finish("error", "Camera unavailable. Use a photo or type an ID.")
            return
        }
        withPermission { [weak self] allowed in
            guard let self else { return }
            guard self.frontmost else { self.finish("cancel"); return }
            guard allowed else {
                self.finish("error", "Allow camera access in Settings to take a photo.")
                return
            }
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            self.present(picker, animated: true)
        }
    }

    private func read(_ image: UIImage?) {
        guard let image, image.size.width > 0, image.size.height > 0 else {
            finish("error", "Could not open that photo. Choose a local image or type the ID.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scale = min(image.scale, 2560 / max(image.size.width, image.size.height))
            let size = CGSize(width: max(1, (image.size.width * scale).rounded()),
                              height: max(1, (image.size.height * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            // Drawing upright removes metadata, including location and EXIF orientation.
            let jpeg = UIGraphicsImageRenderer(size: size, format: format)
                .jpegData(withCompressionQuality: 0.93) { context in
                    let rect = CGRect(origin: .zero, size: size)
                    UIColor.white.setFill()
                    context.fill(rect)
                    image.draw(in: rect)
                }
            let data = "data:image/jpeg;base64," + jpeg.base64EncodedString()
            DispatchQueue.main.async { self?.finish("read", image: data) }
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let item = results.first else { self?.finish("cancel"); return }
            item.itemProvider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async { self?.read(object as? UIImage) }
            }
        }
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let image = info[.originalImage] as? UIImage
        picker.dismiss(animated: true) { [weak self] in self?.read(image) }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { [weak self] in self?.finish("cancel") }
    }

    private func export(_ filename: String, _ text: String) {
        guard !text.isEmpty else { finish("error", "No CSV rows available."); return }
        let safe = !filename.hasPrefix(".") && filename.range(
            of: #"^[\p{L}\p{N} _.-]{1,100}\.[cC][sS][vV]\z"#, options: .regularExpression) != nil
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(safe ? filename : "AccessionScan.csv")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            exportFolder = folder
            try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            present(picker, animated: true)
        } catch { finish("error", "Could not prepare the CSV file. Check available space.") }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(urls.isEmpty ? "cancel" : "exported")
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish("cancel") }
}

#if DEBUG && targetEnvironment(simulator)
extension ScannerController {
    // The GitHub simulator run exercises the same page, worker and model as
    // a phone, with a printed test label instead of a camera permission prompt.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard ProcessInfo.processInfo.arguments.contains("--verify-reader") else { return }
        let check = """
        if (!window.AccessionNative?.startLive || !document.querySelector('#app')) throw Error('Bridge unavailable')
        localStorage.setItem('acc-scanner-smoke','yes')
        if (localStorage.getItem('acc-scanner-smoke') !== 'yes') throw Error('Storage unavailable')
        localStorage.removeItem('acc-scanner-smoke')
        if (typeof readOffline !== 'function') throw Error('Reader missing')
        await readOffline.warm()
        const c = document.createElement('canvas')
        c.width = 264; c.height = 90
        const g = c.getContext('2d')
        g.fillStyle='#f4efe7'; g.fillRect(0,0,264,90)
        g.fillStyle='#111'; g.font='47px Arial'; g.textAlign='center'; g.fillText('Cal-0',132,61)
        const raw = await readOffline(c)
        const id = resolve(raw,'camera').common[0]?.id
        return id === '7061' ? 'PASS Cal-0 7061' : 'Unexpected test OCR result ' + raw
        """
        webView.callAsyncJavaScript(check, arguments: [:], in: nil, in: .page) { outcome in
            let message: String
            switch outcome {
            case .success(let answer): message = String(describing: answer)
            case .failure(let error): message = String(describing: error)
            }
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? message.write(to: folder.appendingPathComponent("smoke.txt"), atomically: true, encoding: .utf8)
        }
    }
}
#endif
