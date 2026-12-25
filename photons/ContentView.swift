import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var showGallery = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                CameraPreview(camera: camera)
                    .aspectRatio(9/16, contentMode: .fit)
                    .frame(maxWidth: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24)
                            .stroke(Color.white.opacity(0.3), lineWidth: 1)
                    )
                    .padding(.top, 40)

                Spacer()

                HStack(spacing: 40) {
                    Button(action: { showGallery = true }) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 28))
                            .foregroundColor(.white)
                            .padding()
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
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
                }
                .padding(.bottom, 40)
            }
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(camera: camera)
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
