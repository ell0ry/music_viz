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
    private let fftQueue = DispatchQueue(label: "com.musicvisualizer.fft", qos: .userInteractive)
    let visualizerData = VisualizerData()
    var onAudioBuffer: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?

    private var isSessionConfigured = false
    private var inputObservation: NSKeyValueObservation?
    private var routeChangeObserver: Any?
    private var interruptionObserver: Any?

    func start() {
        configureAudioSession()
        observeInputAvailability()
        observeRouteChanges()
        observeInterruptions()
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
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetooth])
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
                    self.diagnosticMessage = "Route changed (reason: \(reason ?? 0))"
                    self.stopEngine()
                    self.attemptStartEngine()
                }
            }
        }
    }

    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

                switch type {
                case .began:
                    self.diagnosticMessage = "Audio session interrupted"
                    self.stopEngine()
                    self.connectionState = .disconnected
                case .ended:
                    self.diagnosticMessage = "Interruption ended, restarting…"
                    self.isSessionConfigured = false
                    self.configureAudioSession()
                    self.attemptStartEngine()
                @unknown default:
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

        inputNode.isVoiceProcessingBypassed = true

        let format = inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            connectionState = .disconnected
            diagnosticMessage = "Invalid input format: \(format)"
            return
        }

        let fftProcessor = self.fftProcessor
        let visualizerData = self.visualizerData
        let fftQueue = self.fftQueue

        let fftSize = 2048
        let hop = 1024

        let onAudioBuffer = self.onAudioBuffer

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
            guard let channelData = buffer.floatChannelData else { return }
            let frameCount = Int(buffer.frameLength)
            let samples = Array(UnsafeBufferPointer(start: channelData[0], count: frameCount))

            fftQueue.async {
                var offset = 0

                samples.withUnsafeBufferPointer { ptr in
                    while offset + fftSize <= frameCount {
                        let (bands, bins) = fftProcessor.process(samples: ptr.baseAddress! + offset, count: fftSize)
                        visualizerData.update(bands: bands, spectrumBins: bins)
                        offset += hop
                    }
                }
            }

            onAudioBuffer?(buffer, time)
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

    func cleanup() {
        stop()
        if let observer = routeChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            routeChangeObserver = nil
        }
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
        inputObservation = nil
    }
}
