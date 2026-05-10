import MetalKit

final class MetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pulsePipeline: MTLRenderPipelineState
    private let spectrogramPipeline: MTLRenderPipelineState
    private let pinkSpectrogramPipeline: MTLRenderPipelineState
    private let geometricPipeline: MTLRenderPipelineState
    private let firePipeline: MTLRenderPipelineState
    private var uniformBuffer: MTLBuffer
    private var binBuffer: MTLBuffer
    private let startTime: CFAbsoluteTime
    let visualizerData: VisualizerData
    var visualizationMode: Int = 0

    private var animatedBands = FrequencyBands()
    private var animatedBins = [Float](repeating: 0, count: spectrogramBinCount)
    private var lastFrameTime: CFAbsoluteTime = 0

    init?(metalDevice: MTLDevice, visualizerData: VisualizerData) {
        self.device = metalDevice
        self.visualizerData = visualizerData
        self.startTime = CFAbsoluteTimeGetCurrent()

        guard let queue = metalDevice.makeCommandQueue() else { return nil }
        self.commandQueue = queue

        guard let library = metalDevice.makeDefaultLibrary(),
              let vertexFunc = library.makeFunction(name: "vertexShader"),
              let pulseFunc = library.makeFunction(name: "pulseFragment"),
              let spectrogramFunc = library.makeFunction(name: "spectrogramFragment"),
              let pinkSpectrogramFunc = library.makeFunction(name: "pinkSpectrogramFragment"),
              let geometricFunc = library.makeFunction(name: "geometricFragment"),
              let fireFunc = library.makeFunction(name: "fireFragment") else {
            return nil
        }

        let pixelFormat = MTLPixelFormat.bgra8Unorm

        let pulseDesc = MTLRenderPipelineDescriptor()
        pulseDesc.vertexFunction = vertexFunc
        pulseDesc.fragmentFunction = pulseFunc
        pulseDesc.colorAttachments[0].pixelFormat = pixelFormat

        let spectrogramDesc = MTLRenderPipelineDescriptor()
        spectrogramDesc.vertexFunction = vertexFunc
        spectrogramDesc.fragmentFunction = spectrogramFunc
        spectrogramDesc.colorAttachments[0].pixelFormat = pixelFormat

        let pinkSpectrogramDesc = MTLRenderPipelineDescriptor()
        pinkSpectrogramDesc.vertexFunction = vertexFunc
        pinkSpectrogramDesc.fragmentFunction = pinkSpectrogramFunc
        pinkSpectrogramDesc.colorAttachments[0].pixelFormat = pixelFormat

        let geometricDesc = MTLRenderPipelineDescriptor()
        geometricDesc.vertexFunction = vertexFunc
        geometricDesc.fragmentFunction = geometricFunc
        geometricDesc.colorAttachments[0].pixelFormat = pixelFormat

        let fireDesc = MTLRenderPipelineDescriptor()
        fireDesc.vertexFunction = vertexFunc
        fireDesc.fragmentFunction = fireFunc
        fireDesc.colorAttachments[0].pixelFormat = pixelFormat

        guard let pulsePipe = try? metalDevice.makeRenderPipelineState(descriptor: pulseDesc),
              let spectrogramPipe = try? metalDevice.makeRenderPipelineState(descriptor: spectrogramDesc),
              let pinkSpectrogramPipe = try? metalDevice.makeRenderPipelineState(descriptor: pinkSpectrogramDesc),
              let geometricPipe = try? metalDevice.makeRenderPipelineState(descriptor: geometricDesc),
              let firePipe = try? metalDevice.makeRenderPipelineState(descriptor: fireDesc) else {
            return nil
        }
        self.pulsePipeline = pulsePipe
        self.spectrogramPipeline = spectrogramPipe
        self.pinkSpectrogramPipeline = pinkSpectrogramPipe
        self.geometricPipeline = geometricPipe
        self.firePipeline = firePipe

        guard let uniformBuf = metalDevice.makeBuffer(
            length: MemoryLayout<AudioUniforms>.stride,
            options: .storageModeShared
        ),
        let binBuf = metalDevice.makeBuffer(
            length: MemoryLayout<Float>.stride * spectrogramBinCount,
            options: .storageModeShared
        ) else {
            return nil
        }
        self.uniformBuffer = uniformBuf
        self.binBuffer = binBuf

        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastFrameTime == 0 ? Float(1.0 / 60.0) : Float(now - lastFrameTime)
        lastFrameTime = now

        guard let drawable = view.currentDrawable,
              let renderPassDescriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }

        let target = visualizerData.consumeSnapshot()
        interpolate(toward: target, dt: dt)

        var uniforms = AudioUniforms(
            time: Float(CFAbsoluteTimeGetCurrent() - startTime),
            resolution: SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height)),
            subBass: animatedBands.subBass,
            bass: animatedBands.bass,
            mids: animatedBands.mids,
            upperMids: animatedBands.upperMids,
            highs: animatedBands.highs,
            energy: animatedBands.energy,
            bassHit: animatedBands.bassHit
        )

        memcpy(uniformBuffer.contents(), &uniforms, MemoryLayout<AudioUniforms>.stride)

        let mode = visualizationMode
        let pipeline: MTLRenderPipelineState
        switch mode {
        case 0: pipeline = pulsePipeline
        case 1: pipeline = spectrogramPipeline
        case 2: pipeline = pinkSpectrogramPipeline
        case 3: pipeline = geometricPipeline
        case 4: pipeline = firePipeline
        default: pipeline = pulsePipeline
        }

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBuffer(uniformBuffer, offset: 0, index: 0)

        if mode == 1 || mode == 2 {
            animatedBins.withUnsafeMutableBufferPointer { ptr in
                memcpy(binBuffer.contents(), ptr.baseAddress!, spectrogramBinCount * MemoryLayout<Float>.stride)
            }
            encoder.setFragmentBuffer(binBuffer, offset: 0, index: 1)
        }

        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func interpolate(toward target: VisualizerData.Snapshot, dt: Float) {
        func lerp(_ current: Float, _ target: Float, attack: Float, decay: Float) -> Float {
            let speed = target > current ? attack : decay
            return current + (target - current) * (1 - exp(-speed * dt))
        }

        animatedBands.subBass = lerp(animatedBands.subBass, target.bands.subBass, attack: 25, decay: 8)
        animatedBands.bass = lerp(animatedBands.bass, target.bands.bass, attack: 25, decay: 8)
        animatedBands.mids = lerp(animatedBands.mids, target.bands.mids, attack: 20, decay: 10)
        animatedBands.upperMids = lerp(animatedBands.upperMids, target.bands.upperMids, attack: 22, decay: 12)
        animatedBands.highs = lerp(animatedBands.highs, target.bands.highs, attack: 22, decay: 12)
        animatedBands.energy = lerp(animatedBands.energy, target.bands.energy, attack: 15, decay: 8)

        let decayedHit = animatedBands.bassHit * exp(-12.0 * dt)
        animatedBands.bassHit = max(target.bands.bassHit, decayedHit)

        for i in 0..<spectrogramBinCount {
            animatedBins[i] = lerp(animatedBins[i], target.spectrumBins[i], attack: 22, decay: 10)
        }
    }
}
