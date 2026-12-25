import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    @ObservedObject var camera: CameraModel

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        let previewLayer = AVCaptureVideoPreviewLayer(session: camera.session)
        previewLayer.videoGravity = .resizeAspectFill
        if let connection = previewLayer.connection {
            connection.videoOrientation = .portrait
        }
        view.layer.addSublayer(previewLayer)
        camera.preview = previewLayer
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = camera.preview {
            layer.frame = uiView.bounds
        }
    }
}
