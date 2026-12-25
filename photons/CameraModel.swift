import SwiftUI
import AVFoundation
import Photos

class CameraModel: NSObject, ObservableObject {
    @Published var session = AVCaptureSession()
    @Published var output = AVCapturePhotoOutput()
    @Published var preview: AVCaptureVideoPreviewLayer?
    @Published var capturedImage: UIImage?

    private var photoDelegate: PhotoCaptureDelegate?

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

        let formats = device.formats
        // Prefer a 9:16 (16:9) format for true full-frame capture
        var bestFormat: AVCaptureDevice.Format?
        var bestPixels: Int64 = 0
        for format in formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let aspect = Double(dims.width) / Double(dims.height)
            let isNineSixteen = abs(aspect - (9.0 / 16.0)) < 0.01 || abs(aspect - (16.0 / 9.0)) < 0.01
            guard isNineSixteen else { continue }
            let pixels = Int64(dims.width) * Int64(dims.height)
            if pixels > bestPixels {
                bestPixels = pixels
                bestFormat = format
            }
        }
        // Fallback to highest resolution if no 9:16 format found
        if bestFormat == nil {
            for format in formats {
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let pixels = Int64(dims.width) * Int64(dims.height)
                if pixels > bestPixels {
                    bestPixels = pixels
                    bestFormat = format
                }
            }
        }
        if let bestFormat = bestFormat {
            do {
                try device.lockForConfiguration()
                device.activeFormat = bestFormat
                device.unlockForConfiguration()
            } catch {
                print("Format error: \(error)")
            }
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) { session.addInput(input) }
        } catch {
            print("Input error: \(error)")
        }

        if session.canAddOutput(output) { session.addOutput(output) }

        if let connection = output.connection(with: .video) {
            connection.videoOrientation = .portrait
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
            DispatchQueue.main.async {
                self?.capturedImage = image
            }
            self?.saveToLibrary(image)
        }
        output.capturePhoto(with: settings, delegate: photoDelegate!)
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
