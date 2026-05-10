import SwiftUI
import AVKit

struct ContentView: View {
    @State private var audioManager = AudioCaptureManager()
    @State private var nowPlayingManager = NowPlayingManager()
    @State private var showDevicePicker = false
    @State private var showOverlay = false
    @State private var showNowPlaying = false
    @State private var visualizationMode: Int = 0

    var body: some View {
        ZStack {
            MetalVisualizerView(visualizerData: audioManager.visualizerData, visualizationMode: visualizationMode)
                .ignoresSafeArea()

            if showNowPlaying {
                if nowPlayingManager.isAvailable {
                    NowPlayingOverlayView(
                        trackName: nowPlayingManager.trackName!,
                        artistName: nowPlayingManager.artistName,
                        artwork: nowPlayingManager.albumArtwork
                    )
                    .transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    VStack {
                        Spacer()
                        HStack {
                            Text("No track info — \(nowPlayingManager.diagnosticMessage)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .padding(.horizontal, 24)
                                .padding(.vertical, 16)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                            Spacer()
                        }
                        .padding(.leading, 60)
                        .padding(.bottom, 60)
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }

            if showOverlay || audioManager.connectionState == .disconnected {
                overlayView
                    .transition(.opacity)
            }
        }
        .focusable()
        .onAppear {
            audioManager.start()
            nowPlayingManager.start(audioManager: audioManager)
        }
        .onDisappear {
            audioManager.cleanup()
            nowPlayingManager.stop()
        }
        .onTapGesture {
            showDevicePicker = true
        }
        .onMoveCommand { direction in
            switch direction {
            case .left:
                visualizationMode = (visualizationMode - 1 + visualizationCount) % visualizationCount
            case .right:
                visualizationMode = (visualizationMode + 1) % visualizationCount
            case .up:
                withAnimation(.easeInOut(duration: 0.3)) {
                    showNowPlaying.toggle()
                }
            case .down:
                withAnimation(.easeInOut(duration: 0.3)) {
                    showOverlay.toggle()
                }
            @unknown default:
                break
            }
        }
        .onChange(of: audioManager.needsDevicePairing) { _, needsPairing in
            if needsPairing {
                showDevicePicker = true
                audioManager.clearPairingRequest()
            }
        }
        .continuityDevicePicker(isPresented: $showDevicePicker) { device in
            if device != nil {
                audioManager.stop()
                audioManager.start()
            }
        }
    }

    private var overlayView: some View {
        VStack {
            Spacer()

            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    connectionIndicator
                    Text(statusText)
                        .font(.headline)
                        .foregroundStyle(.white)
                }

                if !audioManager.diagnosticMessage.isEmpty {
                    Text(audioManager.diagnosticMessage)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.bottom, 60)
        }
    }

    private var connectionIndicator: some View {
        Circle()
            .fill(connectionColor)
            .frame(width: 12, height: 12)
    }

    private var connectionColor: Color {
        switch audioManager.connectionState {
        case .connected: .green
        case .connecting: .yellow
        case .disconnected: .red
        }
    }

    private var statusText: String {
        switch audioManager.connectionState {
        case .connected:
            if let name = audioManager.inputDeviceName {
                return "Connected: \(name)"
            }
            return "Connected"
        case .connecting:
            return "Connecting..."
        case .disconnected:
            return "No microphone — press Select to connect"
        }
    }
}

#Preview {
    ContentView()
}
