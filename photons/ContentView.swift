import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var flashOpacity: Double = 0
    @State private var focusPoint: CGPoint? = nil
    @State private var focusDismissWorkItem: DispatchWorkItem?

    private let reticleRadius: CGFloat = 30

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                Text("Photons")
                    .font(.title3.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.top, 8)

                ZStack {
                    CameraPreview(camera: camera) { point, size in
                        camera.focus(at: point, in: size)
                        showFocusReticle(at: point, in: size)
                    }

                    if let point = focusPoint {
                        Circle()
                            .stroke(Color.yellow, lineWidth: 2)
                            .frame(width: reticleRadius * 2, height: reticleRadius * 2)
                            .position(point)
                            .allowsHitTesting(false)
                    }

                    Color.white
                        .opacity(flashOpacity)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)
                )
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxWidth: 410)
                .padding(.horizontal, 4)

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
        .onDisappear {
            focusDismissWorkItem?.cancel()
            camera.stop()
        }
    }

    private func showFocusReticle(at point: CGPoint, in size: CGSize) {
        let clampedX = min(max(point.x, reticleRadius), max(reticleRadius, size.width - reticleRadius))
        let clampedY = min(max(point.y, reticleRadius), max(reticleRadius, size.height - reticleRadius))

        focusDismissWorkItem?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            focusPoint = CGPoint(x: clampedX, y: clampedY)
        }

        let workItem = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.2)) {
                focusPoint = nil
            }
        }
        focusDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: workItem)
    }
}
