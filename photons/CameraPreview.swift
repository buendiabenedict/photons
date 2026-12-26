import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    @ObservedObject var camera: CameraModel
    var onTap: (CGPoint, CGSize) -> Void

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

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        view.addGestureRecognizer(pinch)
        view.isUserInteractionEnabled = true
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = camera.preview, let view = uiView as? PreviewView {
            layer.frame = view.bounds
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject {
        let parent: CameraPreview
        init(_ parent: CameraPreview) { self.parent = parent }
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            let view = gesture.view!
            let point = gesture.location(in: view)
            parent.onTap(point, view.bounds.size)
        }
        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .changed {
                parent.camera.setZoom(gesture.scale)
            }
            if gesture.state == .ended {
                gesture.scale = 1.0
            }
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
