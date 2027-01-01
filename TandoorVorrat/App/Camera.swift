import AVFoundation
import SwiftUI
import Vision

final class Camera: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate,
                    AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "Vorrat.Capture", qos: .userInitiated)
    private let photos = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var gate = ScanGate()
    private var running = false
    private var lastBarcode = 0.0
    private var lastFrame = 0.0
    private var lastRate = 0.0
    private var capture: ((Data?) -> Void)?
    private var dateRequest: (CGPoint, UUID, Double, String?)?
    private var recognizing = false
    private var suppressUntil = 0.0
    private weak var preview: AVCaptureVideoPreviewLayer?
    var onScan: ((String) -> Void)?
    var onDate: ((UUID, String?) -> Void)?
    @Published var warning = ""
    @Published var held = false
    @Published var point: CGPoint?
    @Published var taking = false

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
                if self.session.isRunning { self.session.stopRunning() }
                self.dateRequest = nil
                DispatchQueue.main.async { self.point = nil }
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
        DispatchQueue.main.async { self.warning = "" }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let objects = metadataObjects.compactMap { $0 as? AVMetadataMachineReadableCodeObject }
        guard !objects.isEmpty else { return }
        let now = CACurrentMediaTime()
        lastBarcode = now
        // Map real sensor coordinates into the aspect-fill view, including the cropped edges.
        DispatchQueue.main.async { [weak self] in
            guard let self, let layer = self.preview, layer.bounds.width > 0 else { return }
            let box = layer.bounds
            let candidates: [(String, CGPoint)] = objects.compactMap { item in
                guard let value = item.stringValue, let bounds = layer.transformedMetadataObject(for: item)?.bounds else { return nil }
                return (value, CGPoint(x: bounds.midX / box.width, y: bounds.midY / box.height))
            }
            let targets = candidates.filter { abs($0.1.x - 0.5) <= 0.39 && abs($0.1.y - 0.5) <= 0.23 }
            let outside = candidates.filter { abs($0.1.x - 0.5) > 0.53 || abs($0.1.y - 0.5) > 0.54 }
            self.queue.async {
                guard self.running else { return }
                if targets.count == 1 {
                    let event = self.gate.observe(targets[0].0, centered: true, time: now)
                    DispatchQueue.main.async {
                        switch event {
                        case .accepted(let code): self.held = false; self.onScan?(code)
                        case .held: if !self.held { self.held = true }
                        case .none: break
                        }
                    }
                } else if now > self.suppressUntil && self.dateRequest == nil {
                    for entry in outside { _ = self.gate.observe(entry.0, centered: false, time: now) }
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
        if let task = dateRequest, now >= task.2, !recognizing {
            recognizing = true
            let point = task.0
            let area = CGRect(x: point.x - 0.065, y: (1 - point.y) - 0.32, width: 0.13, height: 0.64)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.regionOfInterest = CGRect(x: area.minY, y: 1 - area.maxX, width: area.height, height: area.width)
                try? VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right).perform([request])
                let text = (request.results ?? []).compactMap { row -> String? in
                    guard let best = row.topCandidates(1).first, best.confidence > 0.72 else { return nil }
                    return best.string
                }.joined(separator: "\n")
                self.queue.async {
                    self.recognizing = false
                    guard self.dateRequest?.2 == task.2 else { return }
                    if let first = task.3 {
                        self.dateRequest = nil
                        self.suppressUntil = CACurrentMediaTime() + 0.55
                        let date = ShelfDate.reliable(first, text, year: Calendar.current.component(.year, from: Date()))
                        DispatchQueue.main.async { self.point = nil; self.onDate?(task.1, date) }
                    } else { self.dateRequest = (task.0, task.1, CACurrentMediaTime() + 0.1, text) }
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
        gate.frame(pixels, clear: clear, absent: now - lastBarcode > 0.22 && dateRequest == nil && now > suppressUntil)
        if now - lastBarcode > 0.35 {
            DispatchQueue.main.async { if self.held { self.held = false } }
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
            self.dateRequest = (focus, id, CACurrentMediaTime() + 0.3, nil)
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
