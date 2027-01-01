import AVFoundation
import SwiftUI
import Vision

enum VehicleHint: Equatable, Sendable {
    case car, motorcycle

    var symbol: String { self == .motorcycle ? "motorcycle.fill" : "car.fill" }

    // A specific two-wheeler label takes precedence over "vehicle" in the same frame.
    static func match(_ predictions: [(String, Float)]) -> VehicleHint? {
        var hint: VehicleHint?
        for (label, score) in predictions.prefix(12) where score > 0.25 {
            switch label.lowercased() {
            case "motorcycle", "scooter": return .motorcycle
            case "car", "automobile", "vehicle", "engine_vehicle", "sportscar", "sports_car",
                 "truck", "semi_truck", "firetruck", "van", "taxi", "bus", "suv", "jeep",
                 "sedan", "coupe", "motorhome", "formula_one_car", "police_car": hint = .car
            default: break
            }
        }
        return hint
    }
}

@MainActor final class Camera: ObservableObject {
    enum Mode { case starting, live, denied, sample, unavailable }
    @Published private(set) var mode: Mode = .starting
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var detected: VehicleHint?
    @Published private(set) var hasTorch = false
    @Published private(set) var lighting = false
    @Published private(set) var taking = false
    private let rig = CameraRig()
    var session: AVCaptureSession { rig.session }
    private var running = false

    func setActive(_ active: Bool) async {
        guard active else {
            running = false
            lighting = false
            detected = nil
            rig.stop()
            return
        }
        guard !running else { return }
        #if targetEnvironment(simulator)
        mode = .sample
        #else
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        let allowed: Bool
        if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        else { allowed = status == .authorized }
        if Task.isCancelled { return }
        guard allowed else { mode = .denied; return }
        running = true
        rig.start(zoom: zoom, detect: { [weak self] detected in
            guard let self, self.running, self.detected != detected else { return }
            self.detected = detected
        }, ready: { [weak self] ok, torch in
            guard let self, self.running else { return }
            self.mode = ok ? .live : .unavailable
            self.hasTorch = torch
            if !ok { self.running = false }
        })
        #endif
    }

    func setZoom(_ value: CGFloat) {
        zoom = max(1, min(4, value))
        rig.setZoom(zoom)
    }

    func toggleLight() {
        rig.torch(!lighting) { [weak self] on in self?.lighting = on }
    }

    func capture(_ completion: @escaping @MainActor (Data?) -> Void) {
        guard running, !taking else { return }
        taking = true
        rig.capture { [weak self] data in
            self?.taking = false
            completion(data)
        }
    }

    func focus(at point: CGPoint) { rig.focus(at: point) }
}

struct Viewfinder: UIViewRepresentable {
    let camera: Camera
    let aimed: (CGPoint) -> Void

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var aim: ((CGPoint) -> Void)?
        var pinch: ((CGFloat) -> Void)?
        @objc func tap(_ gesture: UITapGestureRecognizer) {
            aim?(gesture.location(in: self))
        }
        @objc func zoom(_ gesture: UIPinchGestureRecognizer) {
            pinch?(gesture.scale)
            gesture.scale = 1
        }
    }

    func makeUIView(context: Context) -> Surface {
        let v = Surface()
        v.preview.videoGravity = .resizeAspectFill
        v.preview.session = camera.session
        if v.preview.connection?.isVideoRotationAngleSupported(90) == true {
            v.preview.connection?.videoRotationAngle = 90
        }
        v.addGestureRecognizer(UITapGestureRecognizer(target: v, action: #selector(Surface.tap)))
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: v, action: #selector(Surface.zoom)))
        v.aim = { [weak v] p in
            guard let v, v.bounds.width > 0, v.bounds.height > 0 else { return }
            camera.focus(at: v.preview.captureDevicePointConverted(fromLayerPoint: p))
            aimed(CGPoint(x: p.x / v.bounds.width, y: p.y / v.bounds.height))
        }
        v.pinch = { camera.setZoom(camera.zoom * $0) }
        return v
    }

    func updateUIView(_ uiView: Surface, context: Context) {}
}

// All device/session mutations happen on one queue. Only the local classifier
// sees preview buffers, at most once a second. No frames leave this object.
private final class CameraRig: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "peek.capture", qos: .userInitiated)
    private let frames = DispatchQueue(label: "peek.preview", qos: .utility)
    private let photo = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var pending: (@MainActor (Data?) -> Void)?
    private var detection: (@MainActor (VehicleHint?) -> Void)?
    private var lastHint: VehicleHint?
    private var lastFrame: Double = -.infinity
    private var lastSeen: Double = -.infinity

    func start(zoom: CGFloat, detect: @escaping @MainActor (VehicleHint?) -> Void,
               ready: @escaping @MainActor (Bool, Bool) -> Void) {
        frames.async {
            self.detection = detect
            self.lastFrame = -.infinity
            self.lastSeen = -.infinity
            self.lastHint = nil
        }
        queue.async { [self] in
            if device == nil { configure() }
            guard let device else { DispatchQueue.main.async { ready(false, false) }; return }
            adjustZoom(zoom)
            if !session.isRunning { session.startRunning() }
            let ok = session.isRunning
            let torch = device.hasTorch
            DispatchQueue.main.async { ready(ok, torch) }
        }
    }

    private func configure() {
        guard let lens = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: lens) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        guard session.canAddOutput(photo) else { session.removeInput(input); return }
        session.addOutput(photo)
        photo.maxPhotoQualityPrioritization = .balanced
        if let connection = photo.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        device = lens
        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: frames)
        if session.canAddOutput(video) { session.addOutput(video) }
    }

    func stop() {
        queue.async { [self] in
            if let device, device.isTorchActive, (try? device.lockForConfiguration()) != nil {
                device.torchMode = .off
                device.unlockForConfiguration()
            }
            if session.isRunning { session.stopRunning() }
        }
    }

    func torch(_ on: Bool, completion: @escaping @MainActor (Bool) -> Void) {
        queue.async { [self] in
            guard let device, device.isTorchAvailable, (try? device.lockForConfiguration()) != nil else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            defer { device.unlockForConfiguration() }
            if on { try? device.setTorchModeOn(level: 0.6) } else { device.torchMode = .off }
            let lit = device.torchMode == .on
            DispatchQueue.main.async { completion(lit) }
        }
    }

    func setZoom(_ value: CGFloat) { queue.async { self.adjustZoom(value) } }
    private func adjustZoom(_ value: CGFloat) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, value))
    }

    func focus(at point: CGPoint) {
        queue.async { [self] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = point
                device.exposureMode = .continuousAutoExposure
            }
        }
    }

    func capture(_ completion: @escaping @MainActor (Data?) -> Void) {
        queue.async { [self] in
            guard session.isRunning, pending == nil else { DispatchQueue.main.async { completion(nil) }; return }
            pending = completion
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .balanced
            photo.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        finish(error == nil ? photo.fileDataRepresentation() : nil)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if error != nil { finish(nil) }
    }

    private func finish(_ data: Data?) {
        queue.async { [self] in
            guard let done = pending else { return }
            pending = nil
            DispatchQueue.main.async { done(data) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFrame >= 1, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        if (try? handler.perform([request])) != nil,
           let results = request.results,
           let hint = VehicleHint.match(results.prefix(12).map({ ($0.identifier, $0.confidence) })) {
            lastSeen = now
            lastHint = hint
        }
        let show = now - lastSeen < 1.8 ? lastHint : nil
        let notify = detection
        DispatchQueue.main.async { notify?(show) }
    }
}
