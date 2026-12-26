import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var flashOpacity: Double = 0
    @State private var focusPoint: CGPoint? = nil
    @State private var focusDismissWorkItem: DispatchWorkItem?

    private let reticleRadius: CGFloat = 22

    @State private var isVideoMode = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    CameraPreview(camera: camera) { point, size in
                        camera.focus(at: point, in: size)
                        showFocusReticle(at: point, in: size)
                    }

                    if let point = focusPoint {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.yellow, lineWidth: 2)
                            .frame(width: reticleRadius * 2, height: reticleRadius * 2)
                            .position(point)
                            .allowsHitTesting(false)
                    }

                    Color.white
                        .opacity(flashOpacity)
                        .allowsHitTesting(false)

                    if camera.isRecording {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 10, height: 10)
                            Text(String(format: "%d:%02d", Int(camera.videoDuration) / 60, Int(camera.videoDuration) % 60))
                                .font(.caption.bold())
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.6))
                        .clipShape(Capsule())
                        .padding(.top, 12)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)
                )
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxWidth: 410)
                .padding(.horizontal, 4)
                .padding(.top, 16)

                Spacer(minLength: 8)

                HStack(spacing: 24) {
                    Button(action: { isVideoMode.toggle() }) {
                        Image(systemName: isVideoMode ? "camera" : "video")
                            .font(.system(size: 22))
                            .foregroundColor(.white)
                            .padding(10)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }

                    Button(action: {
                        if isVideoMode {
                            if camera.isRecording {
                                camera.stopRecording()
                            } else {
                                camera.startRecording()
                            }
                        } else {
                            withAnimation(.easeIn(duration: 0.1)) { flashOpacity = 0.8 }
                            camera.capturePhoto()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                withAnimation(.easeOut(duration: 0.2)) { flashOpacity = 0 }
                            }
                        }
                    }) {
                        ZStack {
                            Circle()
                                .stroke(Color.white, lineWidth: 4)
                                .frame(width: 72, height: 72)
                            if isVideoMode {
                                Circle()
                                    .fill(camera.isRecording ? Color.red : Color.white)
                                    .frame(width: 60, height: 60)
                            } else {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 60, height: 60)
                            }
                        }
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .onAppear { camera.start() }
        .onDisappear {
            focusDismissWorkItem?.cancel()
            if camera.isRecording { camera.stopRecording() }
            camera.stop()
        }
        .sheet(isPresented: Binding(get: { camera.showVideoPlayer }, set: { camera.showVideoPlayer = $0 })) {
            if let url = camera.videoURL {
                VideoPlayerView(videoURL: url)
            }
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
