#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

struct AudioUniforms {
    float time;
    float2 resolution;
    float subBass;
    float bass;
    float mids;
    float upperMids;
    float highs;
    float energy;
    float bassHit;
};

constant float2 quadVertices[6] = {
    float2(-1, -1), float2( 1, -1), float2(-1,  1),
    float2(-1,  1), float2( 1, -1), float2( 1,  1)
};

vertex VertexOut vertexShader(uint vertexID [[vertex_id]]) {
    VertexOut out;
    out.position = float4(quadVertices[vertexID], 0, 1);
    out.uv = (quadVertices[vertexID] + 1.0) * 0.5;
    return out;
}

// --- Visualization 0: Radial Pulse ---

fragment float4 pulseFragment(VertexOut in [[stage_in]],
                              constant AudioUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float2 p = (uv - 0.5) * 2.0;
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    p.x *= aspect;

    float t = u.time;
    float bass = (u.subBass + u.bass) * 0.5;
    float mids = u.mids;
    float highs = u.highs;
    float kick = u.bassHit;
    float energy = u.energy;

    float r = length(p);
    float angle = atan2(p.y, p.x);

    // Core glow that pulses with bass
    float coreSize = 0.3 + bass * 0.5 + kick * 0.3;
    float coreGlow = coreSize / (r * 2.5 + 0.2);
    coreGlow = coreGlow * coreGlow;

    // Propagating ring waves
    float wave = sin(r * 8.0 - t * 3.0 - bass * 4.0) * 0.5 + 0.5;
    float waveMask = exp(-r * 1.5);
    float rings = wave * waveMask * (0.3 + energy * 0.5);

    // Color driven by frequency content
    float3 bassColor = float3(0.7, 0.15, 0.35);
    float3 midColor = float3(0.15, 0.4, 0.8);
    float3 highColor = float3(0.2, 0.8, 0.5);

    float total = bass + mids + highs + 0.001;
    float3 audioColor = (bassColor * bass + midColor * mids + highColor * highs) / total;

    // Angular color variation
    float angShift = sin(angle * 3.0 + t * 0.4) * 0.5 + 0.5;
    float3 col = mix(audioColor, audioColor.gbr, angShift * 0.25);

    col *= (coreGlow + rings);

    // Beat flash
    col += kick * kick * float3(0.12, 0.08, 0.18);

    // Background gradient
    float bg = 0.02 / (r * 0.5 + 0.8);
    col += bg * float3(0.1, 0.08, 0.18);

    // Vignette
    float vignette = 1.0 - r * r * 0.1;
    col *= max(vignette, 0.0);

    return float4(clamp(col, 0.0, 1.0), 1.0);
}

// --- Visualization 1: Spectrogram ---

fragment float4 spectrogramFragment(VertexOut in [[stage_in]],
                                    constant AudioUniforms &u [[buffer(0)]],
                                    constant float *bins [[buffer(1)]]) {
    float2 uv = in.uv;
    constant int binCount = 32;

    int binIndex = clamp(int(uv.x * float(binCount)), 0, binCount - 1);
    float magnitude = bins[binIndex];

    // Local X within the bar for gap rendering
    float barLocalX = fract(uv.x * float(binCount));
    float gap = smoothstep(0.0, 0.08, barLocalX) * smoothstep(1.0, 0.92, barLocalX);

    float inBar = step(uv.y, magnitude) * gap;

    // Color ramp: red (low) -> green (mid) -> blue (high)
    float freq_t = float(binIndex) / float(binCount - 1);
    float3 barColor;
    if (freq_t < 0.5) {
        barColor = mix(float3(0.9, 0.2, 0.1), float3(0.1, 0.8, 0.3), freq_t * 2.0);
    } else {
        barColor = mix(float3(0.1, 0.8, 0.3), float3(0.1, 0.4, 1.0), (freq_t - 0.5) * 2.0);
    }

    // Glow near the peak of each bar
    float peakGlow = smoothstep(magnitude - 0.05, magnitude, uv.y);
    barColor += peakGlow * 0.3;

    // Background with horizontal reference lines
    float3 bgColor = float3(0.03, 0.03, 0.05);
    float gridLine = smoothstep(0.003, 0.0, abs(uv.y - 0.25))
                   + smoothstep(0.003, 0.0, abs(uv.y - 0.50))
                   + smoothstep(0.003, 0.0, abs(uv.y - 0.75));
    bgColor += gridLine * float3(0.08, 0.08, 0.12);

    float3 col = mix(bgColor, barColor, inBar);

    return float4(col, 1.0);
}
