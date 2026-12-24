import AVFoundation
import CoreImage
import ImageIO
import UIKit

/// The preview and the Live web view share the same bounds. The page sends its
/// guide as fractions of those bounds, measured from the upper left.
@MainActor
final class LiveCamera {
    private weak var preview: UIView?
    private let onFrame: (String, Bool) -> Void
    private let onError: (String) -> Void
    private let queue = DispatchQueue(label: "org.accessionscan.camera", qos: .userInitiated,
                                      autoreleaseFrequency: .workItem)
    private var layer: AVCaptureVideoPreviewLayer?
    private var stream: CameraStream?
    private var crop = CGRect.zero
    private var waiting = false

    init(preview: UIView, onFrame: @escaping (String, Bool) -> Void,
         onError: @escaping (String) -> Void) {
        self.preview = preview
        self.onFrame = onFrame
        self.onError = onError
    }

    func setCrop(_ rect: CGRect) {
        crop = rect
        resizePreview()
    }

    private func resizePreview() {
        guard let layer, let preview, layer.frame != preview.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = preview.bounds
        CATransaction.commit()
    }

    func start(smooth: Bool) {
        stop()
        // A fresh identity for each launch prevents an old callback reaching
        // the next session, even if the user immediately resumes scanning.
        let next = CameraStream(owner: self, smooth: smooth)
        stream = next
        waiting = true
        queue.async { [queue] in next.configure(on: queue) }
    }

    fileprivate func prepared(_ source: CameraStream) {
        guard source === stream else { return }
        if source.smooth {
            guard let preview else {
                failed(source, "Camera preview unavailable. Try a photo.")
                return
            }
            let surface = AVCaptureVideoPreviewLayer(session: source.session)
            surface.videoGravity = .resizeAspectFill
            guard portrait(surface.connection) else {
                failed(source, "Choose standard preview in the scanner menu.")
                return
            }
            layer = surface
            resizePreview()
            preview.layer.insertSublayer(surface, at: 0)
        }
        let viewSize = preview?.bounds.size ?? .zero
        queue.async { [crop] in
            source.request(guide: crop, viewport: viewSize)
            source.session.startRunning()
            if !source.session.isRunning { source.interrupted() }
        }
    }

    func requestFrame() {
        guard let stream, !waiting else { return }
        waiting = true
        resizePreview()
        let viewSize = preview?.bounds.size ?? .zero
        queue.async { [crop] in stream.request(guide: crop, viewport: viewSize) }
    }

    fileprivate func received(_ source: CameraStream, dataURL: String, cropped: Bool) {
        guard source === stream, waiting else { return }
        waiting = false
        onFrame(dataURL, cropped)
    }

    fileprivate func failed(_ source: CameraStream, _ message: String) {
        guard source === stream else { return }
        stop()
        onError(message)
    }

    func stop() {
        guard let old = stream else { return }
        stream = nil
        waiting = false
        layer?.removeFromSuperlayer()
        layer = nil
        queue.async { old.close() }
    }

    deinit {
        if let old = stream { queue.async { old.close() } }
    }
}

// The app is locked to portrait and uses the back wide-angle camera. Rotate
// both connections before starting so the pixels align with the preview.
private func portrait(_ connection: AVCaptureConnection?) -> Bool {
    guard let connection else { return false }
    if #available(iOS 17.0, *) {
        guard connection.isVideoRotationAngleSupported(90) else { return false }
        connection.videoRotationAngle = 90
    } else {
        guard connection.isVideoOrientationSupported else { return false }
        connection.videoOrientation = .portrait
    }
    return true
}

/// Session operations, frame requests and the sample-buffer delegate all run
/// on one serial queue. Preview attachment runs on main between setup and start.
private final class CameraStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let smooth: Bool
    private weak var owner: LiveCamera?
    private let output = AVCaptureVideoDataOutput()
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var requested = false
    private var guide = CGRect.zero
    private var viewport = CGSize.zero
    private var nextFrameTime: TimeInterval = 0

    init(owner: LiveCamera, smooth: Bool) {
        self.owner = owner
        self.smooth = smooth
        super.init()
    }

    func configure(on queue: DispatchQueue) {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else {
            report("Back camera unavailable. Close other camera apps or choose a photo.")
            return
        }
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            report("Camera output unavailable. Try a photo.")
            return
        }
        session.addOutput(output)
        session.commitConfiguration()
        guard portrait(output.connection(with: .video)) else {
            report("Unable to orient the camera. Try a photo.")
            return
        }
        if camera.isFocusModeSupported(.continuousAutoFocus), (try? camera.lockForConfiguration()) != nil {
            camera.focusMode = .continuousAutoFocus
            camera.unlockForConfiguration()
        }
        output.setSampleBufferDelegate(self, queue: queue)
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(sessionFailed(_:)),
                                                   name: name, object: session)
        }
        DispatchQueue.main.async { self.owner?.prepared(self) }
    }

    @objc private func sessionFailed(_ note: Notification) {
        interrupted()
    }

    func interrupted() {
        report("Camera interrupted. Restart the scanner or choose a photo.")
    }

    private func report(_ message: String) {
        DispatchQueue.main.async { self.owner?.failed(self, message) }
    }

    func request(guide: CGRect, viewport: CGSize) {
        self.guide = guide
        self.viewport = viewport
        requested = true
    }

    // Undo centered aspect fill, then convert the top-left guide origin to
    // Core Image's lower-left origin. A full frame lets JS crop if layout
    // has not settled yet or the user selected standard preview.
    private func region(in frame: CGRect) -> CGRect? {
        guard smooth, viewport.width > 0, viewport.height > 0,
              guide.origin.x.isFinite, guide.origin.y.isFinite,
              guide.width.isFinite, guide.height.isFinite, !guide.isEmpty else { return nil }
        let box = guide.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !box.isEmpty else { return nil }
        let scale = max(viewport.width / frame.width, viewport.height / frame.height)
        let w = viewport.width / scale, h = viewport.height / scale
        let rect = CGRect(x: frame.midX + (box.minX - 0.5) * w,
                          y: frame.midY + (0.5 - box.maxY) * h,
                          width: box.width * w, height: box.height * h).integral.intersection(frame)
        return rect.width >= 8 && rect.height >= 8 ? rect : nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard requested else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard timestamp >= nextFrameTime,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        requested = false
        // Bound full-frame transport overhead in standard preview. Smooth
        // preview runs independently at the camera rate.
        nextFrameTime = timestamp + 0.083
        let image = CIImage(cvPixelBuffer: buffer)
        let box = region(in: image.extent)
        let pixels = box.map { image.cropped(to: $0) } ?? image
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let data = context.jpegRepresentation(of: pixels, colorSpace: colorSpace,
                                                    options: [quality: 0.82]) else {
            interrupted()
            return
        }
        let url = "data:image/jpeg;base64," + data.base64EncodedString()
        DispatchQueue.main.async {
            self.owner?.received(self, dataURL: url, cropped: box != nil)
        }
    }

    func close() {
        requested = false
        NotificationCenter.default.removeObserver(self)
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        session.outputs.forEach { session.removeOutput($0) }
        session.inputs.forEach { session.removeInput($0) }
    }
}
