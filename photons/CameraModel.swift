import SwiftUI
import AVFoundation
import Photos
import AVKit

class CameraModel: NSObject, ObservableObject {
    @Published var session = AVCaptureSession()
    @Published var output = AVCapturePhotoOutput()
    @Published var videoOutput = AVCaptureMovieFileOutput()
    @Published var preview: AVCaptureVideoPreviewLayer?
    @Published var capturedImage: UIImage?
    @Published var isRecording = false
    @Published var videoURL: URL?
    @Published var videoDuration: Double = 0
    @Published var showVideoPlayer = false

    private var photoDelegate: PhotoCaptureDelegate?
    private var durationTimer: Timer?
    private var recordingStartDate: Date?
    private var recordingDelegate: VideoRecordingDelegate?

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

        session.commitConfiguration()

        DispatchQueue.global(qos: .userInitiated).async {
            self.session.startRunning()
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
        guard !videoOutput.isRecording else { return }
        let tempDir = FileManager.default.temporaryDirectory
        let filename = "video_\(UUID().uuidString).mov"
        let url = tempDir.appendingPathComponent(filename)
        recordingDelegate = VideoRecordingDelegate { [weak self] url in
            guard let self = self, let url = url else { return }
            DispatchQueue.main.async {
                self.isRecording = false
                self.durationTimer?.invalidate()
                self.durationTimer = nil
                self.recordingStartDate = nil
                if FileManager.default.fileExists(atPath: url.path) {
                    self.videoURL = url
                    self.saveVideoToLibrary(url)
                    self.showVideoPlayer = true
                }
            }
        }
        videoOutput.startRecording(to: url, recordingDelegate: recordingDelegate!)
        videoURL = url
        isRecording = true
        videoDuration = 0
        recordingStartDate = Date()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let start = self.recordingStartDate else { return }
            self.videoDuration = Date().timeIntervalSince(start)
        }
    }

    func stopRecording() {
        guard videoOutput.isRecording else { return }
        videoOutput.stopRecording()
        isRecording = false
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

    func cropToAspect(_ image: UIImage, aspect: CGFloat) -> UIImage {
        // Normalize orientation to upright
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

class VideoRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    let completion: (URL?) -> Void

    init(completion: @escaping (URL?) -> Void) {
        self.completion = completion
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?) {
        completion(outputFileURL)
    }
}

