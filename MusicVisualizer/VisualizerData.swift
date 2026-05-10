import Foundation
import os
import simd

let spectrogramBinCount = 32
let visualizationCount = 5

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

    private let lock = OSAllocatedUnfairLock(initialState: Snapshot())

    func update(bands: FrequencyBands, spectrumBins: [Float]) {
        lock.withLock { state in
            let pendingHit = state.bands.bassHit
            state.bands = bands
            state.bands.bassHit = max(pendingHit, bands.bassHit)
            state.spectrumBins = spectrumBins
        }
    }

    func consumeSnapshot() -> Snapshot {
        lock.withLock { state in
            let snap = state
            state.bands.bassHit = 0
            return snap
        }
    }
}
