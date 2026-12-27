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
                        self.camera.focus(at: point, in: size)
                        showFocusReticle(at: point, in: size)
                    }

                    HStack {
                        Button(action: {
                            let next = (camera.flashMode + 1) % (isVideoMode ? 2 : 3)
                            camera.setFlashMode(next, video: isVideoMode)
                        }) {
                            Image(systemName: camera.flashMode == 0 ? "bolt.slash" : (camera.flashMode == 1 ? "bolt" : "bolt.badge.a"))
                                .font(.system(size: 22))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                        }
                        .animation(.easeInOut(duration: 0.2), value: camera.flashMode)

                        Spacer()

                        Button(action: {
                            camera.setStabilization(!camera.stabilizationEnabled)
                        }) {
                            Image(systemName: camera.stabilizationEnabled ? "video.fill" : "video.slash")
                                .font(.system(size: 20))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                        }
                        .animation(.easeInOut(duration: 0.2), value: camera.stabilizationEnabled)

                        Button(action: {
                            camera.setVideoQuality(camera.videoQuality == "4K" ? "1080p" : "4K")
                        }) {
                            Text(camera.videoQuality)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                        }
                        .animation(.easeInOut(duration: 0.2), value: camera.videoQuality)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)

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
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(camera.isRecording ? Color.red : Color.white.opacity(0.4), lineWidth: 2)
                )
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxWidth: 440)
                .padding(.horizontal, 4)
                .padding(.top, 16)

                Spacer(minLength: 8)

                HStack(spacing: 24) {
                    Button(action: {
                        isVideoMode.toggle()
                        if isVideoMode && camera.flashMode == 2 {
                            camera.setFlashMode(0, video: true)
                        }
                    }) {
                        Image(systemName: isVideoMode ? "video" : "camera")
                            .font(.system(size: 22))
                            .foregroundColor(.white)
                            .padding(10)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .animation(.easeInOut(duration: 0.2), value: isVideoMode)
                    }

                    if isVideoMode {
                        Button(action: { camera.toggleTimeLapse() }) {
                            Text(camera.isTimeLapseMode ? "TL" : "Live")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                        }
                        .animation(.easeInOut(duration: 0.2), value: camera.isTimeLapseMode)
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
                    .animation(.easeInOut(duration: 0.2), value: camera.isRecording)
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
