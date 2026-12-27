import AVFoundation
import Photos
import UIKit

class CameraModel: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published var isRecording = false
    @Published var flashMode = 0
    @Published var videoURL: URL?
    @Published var videoDuration: Double = 0
    @Published var capturedImage: UIImage?
    @Published var zoomFactor: CGFloat = 1.0
    @Published var videoQuality: String = "4K"
    @Published var stabilizationEnabled: Bool = true
    @Published var isTimeLapseMode: Bool = false

    let session = AVCaptureSession()
    var output = AVCapturePhotoOutput()
    var videoOutput = AVCaptureVideoDataOutput()
    var audioOutput = AVCaptureAudioDataOutput()
    var audioWriterInput: AVAssetWriterInput?
    var preview: AVCaptureVideoPreviewLayer?

    private var photoDelegate: PhotoCaptureDelegate?
    private var durationTimer: Timer?
    private var unlockWorkItem: DispatchWorkItem?
    private var recordingStartDate: Date?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var lastPTS: CMTime = .invalid
    private var droppedFrameCount = 0
    private var timeLapseFrameCounter = 0
    private var writeQueue = DispatchQueue(label: "camera.video.write")
    private var videoQueue = DispatchQueue(label: "camera.video.capture")

    func start() {
        checkPermission { [weak self] granted in
            guard granted else { return }
            self?.setupSession()
        }
    }

    func stop() {
        session.stopRunning()
    }

    private func checkPermission(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { completion($0) }
        default:
            completion(false)
        }
    }

    private func setupSession() {
        session.beginConfiguration()
        session.sessionPreset = .inputPriority

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) { session.addInput(input) }
        } catch {
            print("Input error: \(error)")
        }

        if session.canAddOutput(output) { session.addOutput(output) }
        output.isHighResolutionCaptureEnabled = true
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        if let audioDevice = AVCaptureDevice.default(for: .audio) {
            do {
                let audioInput = try AVCaptureDeviceInput(device: audioDevice)
                if session.canAddInput(audioInput) { session.addInput(audioInput) }
            } catch {
                print("Audio input error: \(error)")
            }
        }
        if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }

        if let connection = output.connection(with: .video) {
            connection.videoOrientation = .portrait
        }

        if let videoConnection = videoOutput.connection(with: .video) {
            if videoConnection.isVideoOrientationSupported {
                videoConnection.videoOrientation = .portrait
            }
            videoConnection.preferredVideoStabilizationMode = stabilizationEnabled ? .standard : .off
        }
        configureVideoFormat(device: device)
        applyVideoQuality(videoQuality)

        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)

        audioOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.audio.capture"))

        session.commitConfiguration()

        DispatchQueue.global(qos: .userInitiated).async {
            self.session.startRunning()
        }

        print("Active format: \(device.activeFormat.formatDescription)")
        print("Active max fps: \(1.0 / device.activeVideoMaxFrameDuration.seconds)")
    }

    private func configureVideoFormat(device: AVCaptureDevice) {
        let formats = device.formats
        let candidates = formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let supports30 = format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
            return dims.width >= 3840 && supports30
        }
        let pool = candidates.isEmpty ? formats : candidates
        let best = pool.max(by: { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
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
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
            device.unlockForConfiguration()
        } catch {
            print("Format error: \(error)")
        }
    }

    func setFlashMode(_ mode: Int, video: Bool = false) {
        flashMode = mode
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        if device.hasTorch {
            do {
                try device.lockForConfiguration()
                device.torchMode = (video && mode == 1) ? .on : .off
                device.unlockForConfiguration()
            } catch { print("Flash error: \(error)") }
        }
    }

    func capturePhoto() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        let settings = AVCapturePhotoSettings()
        settings.isHighResolutionPhotoEnabled = true
        switch flashMode {
        case 1: settings.flashMode = .on
        case 2: settings.flashMode = .auto
        default: settings.flashMode = .off
        }
        photoDelegate = PhotoCaptureDelegate { [weak self] image in
            guard let image = image else { return }
            DispatchQueue.main.async {
                self?.capturedImage = image
            }
            self?.saveToLibrary(image)
        }
        output.capturePhoto(with: settings, delegate: photoDelegate!)
    }

    func startRecording() {
        guard !isRecording else { return }
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent("video_\(UUID().uuidString).mov")
        videoURL = url
        isRecording = true
        timeLapseFrameCounter = 0
        applyVideoQuality(videoQuality)
        sessionStarted = false
        videoDuration = 0
        recordingStartDate = Date()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let start = self.recordingStartDate else { return }
            self.videoDuration = Date().timeIntervalSince(start)
        }
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.lastPTS = .invalid
            self.droppedFrameCount = 0
            do {
                self.writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            } catch {
                print("Writer error: \(error)")
                DispatchQueue.main.async { self.isRecording = false }
                return
            }
            var width: Int
            var height: Int
            if let device = (self.session.inputs.first as? AVCaptureDeviceInput)?.device {
                let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                width = Int(dims.width)
                height = Int(dims.height)
            } else {
                width = 1920
                height = 1080
            }
            let isPortrait = self.videoOutput.connection(with: .video)?.videoOrientation == .portrait
            if isPortrait && width > height {
                swap(&width, &height)
            }
            let evenWidth = max(2, (width / 2) * 2)
            let evenHeight = max(2, (height / 2) * 2)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: evenWidth,
                AVVideoHeightKey: evenHeight,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: (self.videoQuality == "4K") ? 25_000_000 : 12_000_000,
                    AVVideoExpectedSourceFrameRateKey: self.isTimeLapseMode ? 1 : 30
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            self.writerInput = input
            let audioSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128000
            ]
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audioInput.expectsMediaDataInRealTime = true
            self.audioWriterInput = audioInput
            if self.writer?.canAdd(audioInput) == true {
                self.writer?.add(audioInput)
            }
            if self.writer?.canAdd(input) == true {
                self.writer?.add(input)
            } else {
                print("Cannot add input")
                self.writer = nil
                self.writerInput = nil
                DispatchQueue.main.async { self.isRecording = false }
                return
            }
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
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
        isRecording = false
        durationTimer?.invalidate()
        durationTimer = nil
        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.lastPTS = .invalid
            self.droppedFrameCount = 0
            self.writerInput?.markAsFinished()
            self.audioWriterInput?.markAsFinished()
            self.writer?.finishWriting { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let url = self.videoURL, FileManager.default.fileExists(atPath: url.path) {
                        self.saveVideoToLibrary(url)
                    }
                    self.writer = nil
                    self.writerInput = nil
                    self.audioWriterInput = nil
                    self.sessionStarted = false
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput {
            handleVideoSample(sampleBuffer)
            return
        }
        if output === audioOutput {
            guard isRecording, let writer = writer, writer.status == .writing, let audioInput = audioWriterInput, audioInput.isReadyForMoreMediaData else { return }
            audioInput.append(sampleBuffer)
            return
        }
    }

    func handleVideoSample(_ sampleBuffer: CMSampleBuffer) {
        guard isRecording, writer?.status == .writing else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.writer?.status == .writing else { return }
            guard let writerInput = self.writerInput else { return }
            if self.isTimeLapseMode {
                self.timeLapseFrameCounter += 1
                if self.timeLapseFrameCounter % 30 != 0 { return }
            }
            if !writerInput.isReadyForMoreMediaData {
                self.droppedFrameCount += 1
                print("Backpressure: droppedFrameCount=\(self.droppedFrameCount)")
                return
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if self.lastPTS.isValid && CMTimeCompare(pts, self.lastPTS) <= 0 { return }
            self.lastPTS = pts
            if !self.sessionStarted {
                self.writer?.startSession(atSourceTime: pts)
                self.sessionStarted = true
            }
            writerInput.append(sampleBuffer)
        }
        writeQueue.async(execute: workItem)
    }

    private func saveToLibrary(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { _, error in
                if let error = error { print("Save error: \(error)") }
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

    func setZoom(_ factor: CGFloat) {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        do {
            try device.lockForConfiguration()
            let clamped = (factor >= 1.5) ? 2.0 : 1.0
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.zoomFactor = clamped }
        } catch {
            print("Zoom error: \(error)")
        }
    }

    func setVideoQuality(_ q: String) {
        videoQuality = q
        applyVideoQuality(q)
    }

    private func applyVideoQuality(_ q: String) {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        let targetWidth = (q == "4K") ? 3840 : 1920
        let candidates = device.formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let supports30 = format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
            return Int(dims.width) >= targetWidth - 200 && supports30
        }
        let pool = candidates.isEmpty ? device.formats : candidates
        let best = pool.max(by: { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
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
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
            device.unlockForConfiguration()
        } catch {
            print("Quality error: \(error)")
        }
    }

    func setStabilization(_ enabled: Bool) {
        stabilizationEnabled = enabled
        if enabled && videoQuality == "4K" {
            setVideoQuality("1080p")
        }
        if let videoConnection = videoOutput.connection(with: .video) {
            videoConnection.preferredVideoStabilizationMode = enabled ? .standard : .off
        }
    }

    func toggleTimeLapse() {
        isTimeLapseMode.toggle()
        timeLapseFrameCounter = 0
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, let dev = (self.session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
                do {
                    try dev.lockForConfiguration()
                    if dev.isFocusPointOfInterestSupported { dev.focusMode = .locked }
                    if dev.isExposurePointOfInterestSupported { dev.exposureMode = .locked }
                    dev.unlockForConfiguration()
                } catch {}
                self.unlockWorkItem?.cancel()
                let w = DispatchWorkItem { [weak self] in
                    guard let self = self, let dev = (self.session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
                    do {
                        try dev.lockForConfiguration()
                        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                        if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                        dev.unlockForConfiguration()
                    } catch {}
                }
                self.unlockWorkItem = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: w)
            }
        } catch {
            print("Focus error: \(error)")
        }
    }
}

class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let completion: (UIImage?) -> Void
    init(completion: @escaping (UIImage?) -> Void) { self.completion = completion }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            completion(nil)
            return
        }
        // Normalize to upright pixels
        UIGraphicsBeginImageContextWithOptions(image.size, false, image.scale)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        let upright = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        let src = upright ?? image
        let targetAspect: CGFloat = 9.0 / 16.0
        let size = src.size
        let currentAspect = size.width / size.height
        var cropRect = CGRect(origin: .zero, size: size)
        if currentAspect > targetAspect {
            let newWidth = size.height * targetAspect
            cropRect.origin.x = (size.width - newWidth) / 2
            cropRect.size.width = newWidth
        } else if currentAspect < targetAspect {
            let newHeight = size.width / targetAspect
            cropRect.origin.y = (size.height - newHeight) / 2
            cropRect.size.height = newHeight
        }
        if let cg = src.cgImage?.cropping(to: cropRect) {
            completion(UIImage(cgImage: cg, scale: src.scale, orientation: .up))
        } else {
            completion(src)
        }
    }
}




