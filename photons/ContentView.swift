import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var flashOpacity: Double = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)
                    CameraPreview(camera: camera) { point, size in
                        camera.focus(at: point, in: size)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    Color.white
                        .opacity(flashOpacity)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                }
                .aspectRatio(9/16, contentMode: .fit)
                .frame(maxWidth: 400)
                .padding(.top, 40)

                Spacer()

                Button(action: {
                    withAnimation(.easeIn(duration: 0.1)) { flashOpacity = 0.8 }
                    camera.capturePhoto()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeOut(duration: 0.2)) { flashOpacity = 0 }
                    }
                }) {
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
