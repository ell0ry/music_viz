import Foundation
import os
import simd

let spectrogramBinCount = 32
let visualizationCount = 2

struct FrequencyBands: @unchecked Sendable {
    var subBass: Float = 0
    var bass: Float = 0
    var mids: Float = 0
    var upperMids: Float = 0
    var highs: Float = 0
    var energy: Float = 0
    var bassHit: Float = 0
}

struct AudioUniforms {
    var time: Float = 0
    var resolution: SIMD2<Float> = .zero
    var subBass: Float = 0
    var bass: Float = 0
    var mids: Float = 0
    var upperMids: Float = 0
    var highs: Float = 0
    var energy: Float = 0
    var bassHit: Float = 0
}

final class VisualizerData: @unchecked Sendable {
    struct Snapshot {
        var bands = FrequencyBands()
        var spectrumBins = [Float](repeating: 0, count: spectrogramBinCount)
    }

    private let lock = OSAllocatedUnfairLock()
    private var _snapshot = Snapshot()

    func update(bands: FrequencyBands, spectrumBins: [Float]) {
        lock.withLock {
            _snapshot.bands = bands
            _snapshot.spectrumBins = spectrumBins
        }
    }

    var snapshot: Snapshot {
        lock.withLock { _snapshot }
    }
}
