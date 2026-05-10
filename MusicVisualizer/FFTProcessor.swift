import Accelerate
import AVFAudio

final class FFTProcessor: Sendable {
    private let fftSize: Int
    private let halfN: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private let sampleRate: Float
    private let bassAttack: Float = 0.8
    private let bassDecay: Float = 0.15
    private let midAttack: Float = 0.6
    private let midDecay: Float = 0.2
    private let highAttack: Float = 0.7
    private let highDecay: Float = 0.25

    nonisolated(unsafe) private var window: [Float]
    nonisolated(unsafe) private var prevBands = FrequencyBands()
    nonisolated(unsafe) private var bassAccumulator: Float = 0
    nonisolated(unsafe) private var bassHitDecay: Float = 0

    private let binBoundaries: [Int]
    nonisolated(unsafe) private var prevBins = [Float](repeating: 0, count: spectrogramBinCount)

    nonisolated(unsafe) private var signal: [Float]
    nonisolated(unsafe) private var realParts: [Float]
    nonisolated(unsafe) private var imagParts: [Float]
    nonisolated(unsafe) private var magnitudes: [Float]

    init(fftSize: Int = 2048, sampleRate: Float = 44100) {
        self.fftSize = fftSize
        self.halfN = fftSize / 2
        self.sampleRate = sampleRate
        self.log2n = vDSP_Length(log2(Float(fftSize)))

        self.fftSetup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))!

        self.window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&self.window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        self.signal = [Float](repeating: 0, count: fftSize)
        self.realParts = [Float](repeating: 0, count: fftSize / 2)
        self.imagParts = [Float](repeating: 0, count: fftSize / 2)
        self.magnitudes = [Float](repeating: 0, count: fftSize / 2)

        let binWidth = sampleRate / Float(fftSize)
        var boundaries = [Int]()
        for i in 0...spectrogramBinCount {
            let freq = 20.0 * pow(1000.0, Float(i) / Float(spectrogramBinCount))
            boundaries.append(min(Int(freq / binWidth), fftSize / 2 - 1))
        }
        self.binBoundaries = boundaries
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    func process(samples: [Float]) -> (FrequencyBands, [Float]) {
        let samplesToProcess = min(samples.count, fftSize)

        vDSP_vclr(&signal, 1, vDSP_Length(fftSize))
        memcpy(&signal, samples, samplesToProcess * MemoryLayout<Float>.size)

        vDSP_vmul(signal, 1, window, 1, &signal, 1, vDSP_Length(fftSize))

        vDSP_vclr(&realParts, 1, vDSP_Length(halfN))
        vDSP_vclr(&imagParts, 1, vDSP_Length(halfN))

        realParts.withUnsafeMutableBufferPointer { realPtr in
            imagParts.withUnsafeMutableBufferPointer { imagPtr in
                var splitComplex = DSPSplitComplex(
                    realp: realPtr.baseAddress!,
                    imagp: imagPtr.baseAddress!
                )

                signal.withUnsafeBytes { signalBytes in
                    let complexPtr = signalBytes.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &splitComplex, 1, vDSP_Length(halfN))
                }

                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(kFFTDirection_Forward))
            }
        }

        vDSP_vclr(&magnitudes, 1, vDSP_Length(halfN))
        realParts.withUnsafeMutableBufferPointer { realPtr in
            imagParts.withUnsafeMutableBufferPointer { imagPtr in
                var splitComplex = DSPSplitComplex(
                    realp: realPtr.baseAddress!,
                    imagp: imagPtr.baseAddress!
                )
                vDSP_zvabs(&splitComplex, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        var scale = 1.0 / Float(fftSize)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(halfN))

        let bands = extractBands()
        let bins = computeSpectrumBins()

        let smoothed = FrequencyBands(
            subBass: asymSmooth(prevBands.subBass, bands.subBass, attack: bassAttack, decay: bassDecay),
            bass: asymSmooth(prevBands.bass, bands.bass, attack: bassAttack, decay: bassDecay),
            mids: asymSmooth(prevBands.mids, bands.mids, attack: midAttack, decay: midDecay),
            upperMids: asymSmooth(prevBands.upperMids, bands.upperMids, attack: highAttack, decay: highDecay),
            highs: asymSmooth(prevBands.highs, bands.highs, attack: highAttack, decay: highDecay),
            energy: asymSmooth(prevBands.energy, bands.energy, attack: 0.5, decay: 0.2)
        )

        let currentBass = bands.subBass + bands.bass
        let bassRise = max(0, currentBass - bassAccumulator)
        bassAccumulator = asymSmooth(bassAccumulator, currentBass, attack: 0.6, decay: 0.1)

        let hitThreshold: Float = 0.15
        let newHit = bassRise > hitThreshold ? min(bassRise * 3.0, 1.0) : 0.0
        bassHitDecay = max(newHit, bassHitDecay * 0.85)

        var result = smoothed
        result.bassHit = bassHitDecay
        prevBands = result
        return (result, bins)
    }

    private func computeSpectrumBins() -> [Float] {
        let gain: Float = 50.0
        var bins = [Float](repeating: 0, count: spectrogramBinCount)

        magnitudes.withUnsafeBufferPointer { magPtr in
            for i in 0..<spectrogramBinCount {
                let lo = binBoundaries[i]
                let hi = binBoundaries[i + 1]

                var avg: Float = 0
                if lo < hi {
                    var sum: Float = 0
                    vDSP_sve(magPtr.baseAddress! + lo, 1, &sum, vDSP_Length(hi - lo))
                    avg = sum / Float(hi - lo)
                } else if lo < magPtr.count {
                    avg = magPtr[lo]
                }

                let scaled = min(avg * gain, 1.0)
                bins[i] = asymSmooth(prevBins[i], scaled, attack: 0.7, decay: 0.2)
            }
        }

        prevBins = bins
        return bins
    }

    private func extractBands() -> FrequencyBands {
        let binWidth = sampleRate / Float(fftSize)

        func bandEnergy(low: Float, high: Float) -> Float {
            let lowBin = max(1, Int(low / binWidth))
            let highBin = min(halfN - 1, Int(high / binWidth))
            guard lowBin <= highBin else { return 0 }

            var sum: Float = 0
            magnitudes.withUnsafeBufferPointer { ptr in
                vDSP_sve(ptr.baseAddress! + lowBin, 1, &sum, vDSP_Length(highBin - lowBin + 1))
            }
            return sum / Float(highBin - lowBin + 1)
        }

        let subBass = bandEnergy(low: 20, high: 60)
        let bass = bandEnergy(low: 60, high: 250)
        let mids = bandEnergy(low: 250, high: 2000)
        let upperMids = bandEnergy(low: 2000, high: 6000)
        let highs = bandEnergy(low: 6000, high: 20000)

        var totalEnergy: Float = 0
        vDSP_sve(magnitudes, 1, &totalEnergy, vDSP_Length(halfN))
        totalEnergy /= Float(halfN)

        let gain: Float = 40.0
        return FrequencyBands(
            subBass: min(subBass * gain, 1.0),
            bass: min(bass * gain, 1.0),
            mids: min(mids * gain * 1.5, 1.0),
            upperMids: min(upperMids * gain * 2.0, 1.0),
            highs: min(highs * gain * 3.0, 1.0),
            energy: min(totalEnergy * gain, 1.0)
        )
    }

    private func asymSmooth(_ prev: Float, _ curr: Float, attack: Float, decay: Float) -> Float {
        let t = curr > prev ? attack : decay
        return prev + (curr - prev) * t
    }
}
