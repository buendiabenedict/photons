import SwiftUI
import AVFoundation
import Photos
import CoreImage
import CoreVideo

class CameraModel: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var session = AVCaptureSession()
    @Published var output = AVCapturePhotoOutput()
    @Published var videoOutput = AVCaptureVideoDataOutput()
    @Published var preview: AVCaptureVideoPreviewLayer?
    @Published var capturedImage: UIImage?
    @Published var isRecording = false
    @Published var videoURL: URL?
    @Published var videoDuration: Double = 0
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private var photoDelegate: PhotoCaptureDelegate?
    private var durationTimer: Timer?
    private var recordingStartDate: Date?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var writeQueue = DispatchQueue(label: "camera.video.write")
    private var videoQueue = DispatchQueue(label: "camera.video.capture")

    private lazy var ciContext: CIContext = CIContext()

    func start() {
        checkPermission { [weak self] granted in
            guard granted else { return }
            self?.setupSession()
        }
    }

    func stop() {
        if isRecording { stopRecording() }
        session.stopRunning()
    }

    private func checkPermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            completion(false)
        }
    }

    private func setupSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) { session.addInput(input) }
        } catch {
            print("Input error: \(error)")
        }

        if session.canAddOutput(output) { session.addOutput(output) }
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

        if let connection = output.connection(with: .video) {
            connection.videoOrientation = .portrait
        }

        if let videoConnection = videoOutput.connection(with: .video) {
            if videoConnection.isVideoOrientationSupported {
                videoConnection.videoOrientation = .portrait
            }
        }
        configureVideoFormat(device: device)

        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)

        session.commitConfiguration()

        DispatchQueue.global(qos: .userInitiated).async {
            self.session.startRunning()
        }
    }

    private func formatDimensions(_ format: AVCaptureDevice.Format) -> CGSize {
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return CGSize(width: Int(dims.width), height: Int(dims.height))
    }

    private func configureVideoFormat(device: AVCaptureDevice) {
        let formats = device.formats
        let fourK = formats.filter { formatDimensions($0).width >= 3840 }
        let pool = fourK.isEmpty ? formats : fourK
        let best = pool.max(by: { a, b in
            let da = formatDimensions(a)
            let db = formatDimensions(b)
            let pa = da.width * da.height
            let pb = db.width * db.height
            if pa == pb {
                let fa = a.videoSupportedFrameRateRanges.first?.maxFrameRate ?? 0
                let fb = b.videoSupportedFrameRateRanges.first?.maxFrameRate ?? 0
                return fa < fb
            }
            return pa < pb
        })
        guard let best = best else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = best
            device.unlockForConfiguration()
        } catch {
            print("Format error: \(error)")
        }
    }

    func capturePhoto() {
        let settings = AVCapturePhotoSettings()
        photoDelegate = PhotoCaptureDelegate { [weak self] image in
            guard let image = image else { return }
            let cropped = self?.cropToAspect(image, aspect: 9.0 / 16.0) ?? image
            DispatchQueue.main.async {
                self?.capturedImage = cropped
            }
            self?.saveToLibrary(cropped)
        }
        output.capturePhoto(with: settings, delegate: photoDelegate!)
    }

    func startRecording() {
        guard !isRecording else { return }
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent("video_\(UUID().uuidString).mov")
        videoURL = url
        isRecording = true
        sessionStarted = false
        videoDuration = 0
        recordingStartDate = Date()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let start = self.recordingStartDate else { return }
            self.videoDuration = Date().timeIntervalSince(start)
        }
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                self.writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            } catch {
                print("Writer error: \(error)")
                DispatchQueue.main.async { self.isRecording = false }
                return
            }
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: 2160,
                AVVideoHeightKey: 3840
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            self.writerInput = input
            self.writer?.add(input)
            if !(self.writer?.startWriting() ?? false) {
                print("startWriting failed: \(self.writer?.error?.localizedDescription ?? "unknown")")
                self.writer = nil
                self.writerInput = nil
                DispatchQueue.main.async { self.isRecording = false }
            }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        durationTimer?.invalidate()
        durationTimer = nil
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.writerInput?.markAsFinished()
            self.writer?.finishWriting { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let url = self.videoURL, FileManager.default.fileExists(atPath: url.path) {
                        self.saveVideoToLibrary(url)
                    }
                    self.writer = nil
                    self.writerInput = nil
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isRecording, writer?.status == .writing else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.writer?.status == .writing else { return }
            guard let writerInput = self.writerInput, writerInput.isReadyForMoreMediaData else { return }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            guard let cropped = self.cropToNineSix(pixelBuffer) else { return }
            var formatDescription: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: cropped,
                formatDescriptionOut: &formatDescription
            )
            guard status == noErr, let formatDescription = formatDescription else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let duration = CMSampleBufferGetDuration(sampleBuffer)
            if !sessionStarted {
                writer?.startSession(atSourceTime: pts)
                sessionStarted = true
            }
            var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var outBuffer: CMSampleBuffer?
            let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: cropped,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &outBuffer
            )
            guard sbStatus == noErr, let outBuffer = outBuffer else { return }
            writerInput.append(outBuffer)
        }
        writeQueue.async(execute: workItem)
    }

    private func cropToNineSix(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let srcWidth = CVPixelBufferGetWidth(source)
        let srcHeight = CVPixelBufferGetHeight(source)
        let targetAspect = 9.0 / 16.0
        var cropW = CGFloat(srcHeight) * targetAspect
        var cropH = CGFloat(srcHeight)
        if cropW > CGFloat(srcWidth) {
            cropW = CGFloat(srcWidth)
            cropH = CGFloat(srcWidth) * 16.0 / 9.0
        }
        if Int(cropW) % 2 != 0 { cropW += 1 }
        if Int(cropH) % 2 != 0 { cropH += 1 }
        let cropRect = CGRect(x: (CGFloat(srcWidth) - cropW) / 2, y: (CGFloat(srcHeight) - cropH) / 2, width: cropW, height: cropH)
        let srcImage = CIImage(cvPixelBuffer: source)
        let cropped = srcImage.cropped(to: cropRect)
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var dst: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, Int(cropW), Int(cropH), kCVPixelFormatType_32BGRA, attrs as CFDictionary, &dst)
        guard status == kCVReturnSuccess, let dst = dst else { return nil }
        ciContext.render(cropped, to: dst, bounds: cropped.extent, colorSpace: colorSpace)
        return dst
    }

    private func cropToAspect(_ image: UIImage, aspect: CGFloat) -> UIImage {
        let normalized = normalizeOrientation(image)
        guard let cgImage = normalized.cgImage else { return image }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let imageAspect = width / height
        var cropRect: CGRect = .zero
        if imageAspect > aspect {
            let newWidth = height * aspect
            cropRect = CGRect(x: (width - newWidth) / 2, y: 0, width: newWidth, height: height)
        } else {
            let newHeight = width / aspect
            cropRect = CGRect(x: 0, y: (height - newHeight) / 2, width: width, height: newHeight)
        }
        guard let cropped = cgImage.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: cropped, scale: normalized.scale, orientation: .up)
    }

    private func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        UIGraphicsBeginImageContextWithOptions(image.size, false, image.scale)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        let result = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return result ?? image
    }

    func focus(at point: CGPoint, in viewSize: CGSize) {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        let focusPoint: CGPoint
        if let preview = preview {
            focusPoint = preview.captureDevicePointConverted(fromLayerPoint: point)
        } else {
            let x = max(0, min(1, point.y / viewSize.height))
            let y = max(0, min(1, 1.0 - (point.x / viewSize.width)))
            focusPoint = CGPoint(x: x, y: y)
        }
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = focusPoint
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = focusPoint
                device.exposureMode = .autoExpose
            }
            device.unlockForConfiguration()
        } catch {
            print("Focus error: \(error)")
        }
    }

    private func saveToLibrary(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { _, error in
                if let error = error {
                    print("Save error: \(error)")
                }
            }
        }
    }

    private func saveVideoToLibrary(_ url: URL) {
        PHPhotoLibrary.requestAuthorization { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { _, error in
                if let error = error { print("Video save error: \(error)") }
            }
        }
    }

class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let completion: (UIImage?) -> Void

    init(completion: @escaping (UIImage?) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(),
              let image = UIImage(data: data) else {
            completion(nil)
            return
        }
        completion(image)
    }
}


}
