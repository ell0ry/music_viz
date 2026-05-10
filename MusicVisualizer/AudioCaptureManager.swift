import AVFAudio
import Observation

@Observable
@MainActor
final class AudioCaptureManager {
    enum ConnectionState {
        case disconnected
        case connecting
        case connected
    }

    private(set) var connectionState: ConnectionState = .disconnected
    private(set) var inputDeviceName: String?
    private(set) var needsDevicePairing = false
    private(set) var diagnosticMessage: String = ""

    private let audioEngine = AVAudioEngine()
    private let fftProcessor = FFTProcessor()
    let visualizerData = VisualizerData()

    private var isSessionConfigured = false
    private var inputObservation: NSKeyValueObservation?
    private var routeChangeObserver: Any?

    func start() {
        configureAudioSession()
        observeInputAvailability()
        observeRouteChanges()
        attemptStartEngine()

        if connectionState == .disconnected {
            needsDevicePairing = true
        }
    }

    func clearPairingRequest() {
        needsDevicePairing = false
    }

    func stop() {
        stopEngine()
        connectionState = .disconnected
        inputDeviceName = nil
    }

    private func stopEngine() {
        if audioEngine.isRunning {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
        }
    }

    private func configureAudioSession() {
        guard !isSessionConfigured else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [])
            try session.setActive(true)
            isSessionConfigured = true
            diagnosticMessage = "Audio session configured"
        } catch {
            diagnosticMessage = "Session config failed: \(error.localizedDescription)"
        }
    }

    private func observeInputAvailability() {
        let session = AVAudioSession.sharedInstance()
        inputObservation = session.observe(\.isInputAvailable, options: [.new]) { [weak self] _, change in
            guard let available = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if available {
                    self.needsDevicePairing = false
                    self.attemptStartEngine()
                } else {
                    self.stop()
                    self.needsDevicePairing = true
                }
            }
        }
    }

    private func observeRouteChanges() {
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                let routeReason = AVAudioSession.RouteChangeReason(rawValue: reason ?? 0)

                switch routeReason {
                case .newDeviceAvailable:
                    self.diagnosticMessage = "New audio device available"
                    self.stopEngine()
                    self.attemptStartEngine()
                case .oldDeviceUnavailable:
                    self.diagnosticMessage = "Audio device disconnected"
                    self.stop()
                    self.needsDevicePairing = true
                default:
                    break
                }
            }
        }
    }

    private func attemptStartEngine() {
        let session = AVAudioSession.sharedInstance()

        guard session.isInputAvailable else {
            connectionState = .disconnected
            diagnosticMessage = "No input available"
            return
        }

        let inputs = session.availableInputs ?? []
        diagnosticMessage = "Inputs: \(inputs.map { "\($0.portName) (\($0.portType.rawValue))" }.joined(separator: ", "))"

        connectionState = .connecting

        let inputNode = audioEngine.inputNode

        // Enable voice processing first (required for Continuity Mic),
        // then bypass it so we get unprocessed audio for visualization
        inputNode.isVoiceProcessingEnabled = true
        inputNode.isVoiceProcessingBypassed = true

        let format = inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            connectionState = .disconnected
            diagnosticMessage = "Invalid input format: \(format)"
            return
        }

        let fftProcessor = self.fftProcessor
        let visualizerData = self.visualizerData

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            let bands = fftProcessor.process(buffer: buffer)
            visualizerData.bands = bands
        }

        do {
            try audioEngine.start()
            connectionState = .connected
            let route = session.currentRoute
            inputDeviceName = route.inputs.first?.portName
            diagnosticMessage = "Engine running — \(inputDeviceName ?? "unknown input") @ \(Int(format.sampleRate))Hz"
        } catch {
            connectionState = .disconnected
            diagnosticMessage = "Engine start failed: \(error.localizedDescription)"
        }
    }

    deinit {
        if let observer = routeChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
