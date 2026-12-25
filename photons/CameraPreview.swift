import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    @ObservedObject var camera: CameraModel

    func makeUIView(context: Context) -> UIView {
        let view = PreviewView()
        let previewLayer = AVCaptureVideoPreviewLayer(session: camera.session)
        previewLayer.videoGravity = .resizeAspectFill
        if let connection = previewLayer.connection {
            connection.videoOrientation = .portrait
        }
        view.previewLayer = previewLayer
        view.layer.addSublayer(previewLayer)
        camera.preview = previewLayer
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = camera.preview, let view = uiView as? PreviewView {
            layer.frame = view.bounds
        }
    }
}

class PreviewView: UIView {
    var previewLayer: AVCaptureVideoPreviewLayer?

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
}
