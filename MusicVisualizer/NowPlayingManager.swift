import AVFAudio
import Observation
import ShazamKit
import UIKit
import os

@Observable
@MainActor
final class NowPlayingManager {
    private(set) var trackName: String?
    private(set) var artistName: String?
    private(set) var albumArtwork: UIImage?
    private(set) var diagnosticMessage: String = ""

    var isAvailable: Bool { trackName != nil }

    private let session = SHSession()
    private let captureState = OSAllocatedUnfairLock(initialState: CaptureState())
    private var lastMatchedID: String?
    private var recognitionTask: Task<Void, Never>?

    private let recognitionInterval: TimeInterval = 15
    private let captureWindowDuration: TimeInterval = 6

    func start(audioManager: AudioCaptureManager) {
        guard recognitionTask == nil else { return }

        let captureState = self.captureState
        audioManager.onAudioBuffer = { buffer, time in
            captureState.withLock { state in
                guard state.isCapturing else { return }
                try? state.generator.append(buffer, at: time)
            }
        }

        diagnosticMessage = "Listening..."
        recognitionTask = Task { [weak self] in
            guard let self else { return }
            await self.recognitionLoop()
        }
    }

    func stop() {
        recognitionTask?.cancel()
        recognitionTask = nil
        captureState.withLock { state in
            state.isCapturing = false
            state.generator = SHSignatureGenerator()
        }
        trackName = nil
        artistName = nil
        albumArtwork = nil
        lastMatchedID = nil
        diagnosticMessage = ""
    }

    private func recognitionLoop() async {
        while !Task.isCancelled {
            captureState.withLock { state in
                state.isCapturing = true
                state.generator = SHSignatureGenerator()
            }

            try? await Task.sleep(for: .seconds(captureWindowDuration))
            guard !Task.isCancelled else { return }

            let signature = captureState.withLock { state -> SHSignature in
                state.isCapturing = false
                return state.generator.signature()
            }

            guard signature.duration > 1 else {
                diagnosticMessage = "Not enough audio captured"
                try? await Task.sleep(for: .seconds(recognitionInterval - captureWindowDuration))
                continue
            }

            diagnosticMessage = "Identifying..."
            let result = await session.result(from: signature)

            switch result {
            case .match(let match):
                guard let item = match.mediaItems.first else { continue }
                let matchID = item.shazamID ?? "\(item.title ?? "")|\(item.artist ?? "")"

                if matchID != lastMatchedID {
                    lastMatchedID = matchID
                    trackName = item.title
                    artistName = item.artist
                    diagnosticMessage = "Matched: \(item.title ?? "Unknown")"

                    if let artworkURL = item.artworkURL {
                        await fetchArtwork(from: artworkURL)
                    } else {
                        albumArtwork = nil
                    }
                } else {
                    diagnosticMessage = "Still playing: \(item.title ?? "Unknown")"
                }

            case .noMatch:
                diagnosticMessage = "No match found"

            case .error(let error, _):
                diagnosticMessage = "Error: \(error.localizedDescription)"

            @unknown default:
                diagnosticMessage = "Unknown result"
            }

            let remaining = recognitionInterval - captureWindowDuration
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
            }
        }
    }

    private func fetchArtwork(from url: URL) async {
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            albumArtwork = UIImage(data: data)
        } catch {
            albumArtwork = nil
        }
    }
}

nonisolated
private struct CaptureState: @unchecked Sendable {
    var isCapturing = false
    var generator = SHSignatureGenerator()
}
