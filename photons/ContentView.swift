import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var flashOpacity: Double = 0
    @State private var focusPoint: CGPoint? = nil

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)

                    CameraPreview(camera: camera) { point, size in
                        camera.focus(at: point, in: size)
                        withAnimation(.easeOut(duration: 0.25)) {
                            focusPoint = point
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            withAnimation { focusPoint = nil }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                    if let point = focusPoint {
                        Circle()
                            .stroke(Color.yellow, lineWidth: 2)
                            .frame(width: 60, height: 60)
                            .position(point)
                            .transition(.opacity)
                    }

                    Color.white
                        .opacity(flashOpacity)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .allowsHitTesting(false)
                }
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxWidth: 410)
                .padding(.horizontal, 4)
                .padding(.top, 16)

                Spacer(minLength: 8)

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
                .padding(.bottom, 28)
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
