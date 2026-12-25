import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)
                    CameraPreview(camera: camera)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                }
                .aspectRatio(9/16, contentMode: .fit)
                .frame(maxWidth: 340)
                .padding(.top, 40)

                Spacer()

                Button(action: { camera.capturePhoto() }) {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 60, height: 60)
                    }
                }
                .padding(.top, 15)
                .padding(.bottom, 40)
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
