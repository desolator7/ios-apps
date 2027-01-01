import AVFoundation
import SwiftUI
import Vision

final class Camera: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate,
                    AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "Vorrat.Capture", qos: .userInitiated)
    private let photos = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var torchAvailability: NSKeyValueObservation?
    private var gate = ScanGate()
    private var running = false
    private var lastFrame = 0.0
    private var lastRate = 0.0
    private var capture: ((Data?) -> Void)?
    private struct DateRequest {
        let area: CGRect
        let pack: UUID
        var nextFrame: Double
        var frames: [String] = []
    }
    private var dateRequest: DateRequest?
    private var recognizing = false
    private var suppressUntil = 0.0
    private weak var preview: AVCaptureVideoPreviewLayer?
    var onScan: ((String) -> Void)?
    var onDate: ((UUID, String?) -> Void)?
    @Published var warning = ""
    @Published var held = false
    @Published var point: CGPoint?
    @Published var taking = false
    @Published private(set) var torchAvailable = false
    @Published private(set) var torchOn = false
    @Published private(set) var lightError = false

    func bind(_ layer: AVCaptureVideoPreviewLayer) {
        preview = layer
        layer.session = session
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    func visible(_ value: Bool) {
        queue.async {
            self.running = value
            guard value else {
                if let device = self.device, device.torchMode == .on { self.applyLight(nil) }
                if self.session.isRunning { self.session.stopRunning() }
                self.dateRequest = nil
                self.gate.interrupt()
                DispatchQueue.main.async {
                    self.point = nil
                    self.torchOn = false
                    self.torchAvailable = false
                    self.lightError = false
                }
                return
            }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: self.start()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    self.queue.async {
                        if granted { self.start() } else { self.denied() }
                    }
                }
            default: self.denied()
            }
        }
    }

    private func denied() {
        DispatchQueue.main.async { self.warning = "Bitte den Kamerazugriff in den Einstellungen erlauben." }
    }

    private func start() {
        guard running, !session.isRunning else { return }
        if device == nil {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera) else { denied(); return }
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            let codes = AVCaptureMetadataOutput()
            let video = AVCaptureVideoDataOutput()
            video.alwaysDiscardsLateVideoFrames = true
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            guard session.canAddInput(input) else { session.commitConfiguration(); denied(); return }
            session.addInput(input)
            for output: AVCaptureOutput in [codes, photos, video] {
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    DispatchQueue.main.async { self.warning = "Kamerakonfiguration nicht verfügbar." }
                    return
                }
                session.addOutput(output)
            }
            codes.setMetadataObjectsDelegate(self, queue: queue)
            codes.metadataObjectTypes = [.ean8,.ean13].filter { codes.availableMetadataObjectTypes.contains($0) }
            video.setSampleBufferDelegate(self, queue: queue)
            photos.maxPhotoQualityPrioritization = .balanced
            session.commitConfiguration()
            device = camera
            if camera.hasTorch {
                torchAvailability = camera.observe(\.isTorchAvailable, options: [.new]) { [weak self] _, _ in
                    self?.queue.async { [weak self] in self?.updateLight() }
                }
            }
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
                camera.isSubjectAreaChangeMonitoringEnabled = true
                let zoom = max(1.0, min(1.65, CGFloat(camera.minimumFocusDistance) / 115))
                camera.videoZoomFactor = min(camera.activeFormat.videoMaxZoomFactor, zoom)
                camera.unlockForConfiguration()
            }
        }
        session.startRunning()
        updateLight()
        DispatchQueue.main.async { self.warning = "" }
    }

    private func updateLight(failed: Bool = false) {
        guard let device else { return }
        let available = running && session.isRunning && device.hasTorch &&
            device.isTorchAvailable && device.isTorchModeSupported(.on)
        let active = available && device.torchMode == .on
        DispatchQueue.main.async {
            self.torchAvailable = available
            self.torchOn = active
            self.lightError = failed
        }
    }

    func toggleLight(level: Double) {
        queue.async {
            guard self.running, self.session.isRunning, let device = self.device else { return }
            self.applyLight(device.torchMode == .on ? nil : level)
        }
    }

    func adjustLight(_ level: Double) {
        queue.async {
            guard self.running, self.session.isRunning, self.device?.torchMode == .on else { return }
            self.applyLight(level)
        }
    }

    private func applyLight(_ level: Double?) {
        guard let device, device.hasTorch else { return }
        do {
            if let level {
                guard device.isTorchAvailable, device.isTorchModeSupported(.on) else {
                    updateLight(failed: true)
                    return
                }
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                try device.setTorchModeOn(level: Float(min(1, max(0.1, level))))
            } else {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.torchMode = .off
            }
            // A change in illumination is not evidence that the package left the frame.
            gate.interrupt()
            suppressUntil = max(suppressUntil, CACurrentMediaTime() + 0.7)
            updateLight()
        } catch { updateLight(failed: true) }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let objects = metadataObjects.compactMap { $0 as? AVMetadataMachineReadableCodeObject }
        guard !objects.isEmpty else { return }
        let now = CACurrentMediaTime()
        // Map real sensor coordinates into the aspect-fill view, including the cropped edges.
        DispatchQueue.main.async { [weak self] in
            guard let self, let layer = self.preview, layer.bounds.width > 0 else { return }
            let box = layer.bounds
            let candidates: [(String, CGPoint)] = objects.compactMap { item in
                guard let value = item.stringValue, let bounds = layer.transformedMetadataObject(for: item)?.bounds else { return nil }
                guard box.intersects(bounds) else { return nil }
                return (value, CGPoint(x: bounds.midX / box.width, y: bounds.midY / box.height))
            }
            let targets = candidates.filter { abs($0.1.x - 0.5) <= 0.39 && abs($0.1.y - 0.5) <= 0.23 }
            guard !candidates.isEmpty else { return }
            self.queue.async {
                guard self.running else { return }
                let code = targets.count == 1 ? targets[0].0 : nil
                let event = self.gate.observe(code, centered: code != nil, time: now)
                if case .accepted(let value) = event {
                    DispatchQueue.main.async {
                        self.held = true
                        self.onScan?(value)
                    }
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard running, now - lastFrame > 0.09, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer), let camera = device else { return }
        lastFrame = now
        if now - lastRate > 2 {
            lastRate = now
            let fps: Int32 = camera.iso > 520 || ProcessInfo.processInfo.thermalState.rawValue >= 2 ? 30 : 60
            let supported = camera.activeFormat.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(fps) && $0.minFrameRate <= Double(fps) }
            let interval = CMTime(value: 1, timescale: supported ? fps : 30)
            let legal = camera.activeFormat.videoSupportedFrameRateRanges.contains {
                $0.minFrameDuration <= interval && interval <= $0.maxFrameDuration
            }
            if legal, camera.activeVideoMinFrameDuration != interval, (try? camera.lockForConfiguration()) != nil {
                if interval > camera.activeVideoMaxFrameDuration {
                    camera.activeVideoMaxFrameDuration = interval
                    camera.activeVideoMinFrameDuration = interval
                } else {
                    camera.activeVideoMinFrameDuration = interval
                    camera.activeVideoMaxFrameDuration = interval
                }
                camera.unlockForConfiguration()
            }
        }
        if let task = dateRequest, now >= task.nextFrame, !recognizing {
            recognizing = true
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["de-DE", "en-US"]
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.008
                request.regionOfInterest = task.area
                try? VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right).perform([request])
                let text = ShelfDate.lines((request.results ?? []).compactMap { row in
                    guard let best = row.topCandidates(1).first, best.confidence >= 0.5 else { return nil }
                    return (best.string, row.boundingBox)
                })
                let frames = task.frames + [text]
                let year = Calendar(identifier: .gregorian).component(.year, from: Date())
                let date = frames.count >= 2 ? ShelfDate.reliable(frames, year: year) : nil
                self.queue.async {
                    self.recognizing = false
                    guard self.dateRequest?.nextFrame == task.nextFrame else { return }
                    if date != nil || frames.count == 3 {
                        self.dateRequest = nil
                        self.suppressUntil = CACurrentMediaTime() + 0.55
                        DispatchQueue.main.async { self.point = nil; self.onDate?(task.pack, date) }
                    } else {
                        self.dateRequest = DateRequest(area: task.area, pack: task.pack,
                                                       nextFrame: CACurrentMediaTime() + 0.1, frames: frames)
                    }
                }
            }
        }
        guard CVPixelBufferGetPlaneCount(buffer) > 0 else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let plane = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let bytes = plane.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let h = CVPixelBufferGetHeightOfPlane(buffer, 0)
        var pixels = [Int]()
        var edges = 0
        for y in 1...12 {
            for x in 1...8 {
                let offset = y * h / 13 * stride + w / 3 + x * w / 27
                let luma = Int(bytes[offset])
                pixels.append(luma)
                edges += abs(luma - Int(bytes[offset + 3]))
            }
        }
        let clear = edges > 330 && !camera.isAdjustingFocus && !camera.isAdjustingExposure
        let wasLocked = gate.locked
        gate.frame(pixels, clear: clear && dateRequest == nil && now > suppressUntil, time: now)
        if wasLocked && !gate.locked {
            DispatchQueue.main.async { self.held = false }
        }
    }

    func read(_ point: CGPoint, for id: UUID) {
        guard let preview else { return }
        let focus = preview.captureDevicePointConverted(fromLayerPoint: point)
        self.point = point
        queue.async {
            guard let camera = self.device else { return }
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isFocusPointOfInterestSupported { camera.focusPointOfInterest = focus }
                if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                camera.unlockForConfiguration()
            }
            // The portrait preview uses a rotated sensor and Vision's origin is bottom left.
            // Keep space before the tapped digits for labels like "MFG" and "Best before".
            let area = CGRect(x: min(0.14, max(0, 1 - focus.y - 0.52)), y: 1 - focus.x - 0.07,
                              width: 0.86, height: 0.14).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            self.dateRequest = DateRequest(area: area, pack: id, nextFrame: CACurrentMediaTime() + 0.3)
        }
    }

    func photo(_ completion: @escaping (Data?) -> Void) {
        guard !taking else { return }
        taking = true
        queue.async {
            guard self.session.isRunning else {
                DispatchQueue.main.async { self.taking = false; completion(nil) }
                return
            }
            self.capture = completion
            self.suppressUntil = CACurrentMediaTime() + 1
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .speed
            if let connection = self.photos.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            self.photos.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let jpg = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }.flatMap { image -> Data? in
            let ratio = min(1, 1500 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        queue.async {
            let handler = self.capture
            self.capture = nil
            DispatchQueue.main.async { self.taking = false; handler?(jpg) }
        }
    }
}

final class Preview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct CameraView: UIViewRepresentable {
    let camera: Camera
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.backgroundColor = .black
        camera.bind(view.video)
        return view
    }
    func updateUIView(_ uiView: Preview, context: Context) {}
}
