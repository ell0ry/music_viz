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
    float upperMids = u.upperMids;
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

    // Mid-frequency ring: segmented, rotating ring at medium distance
    float midRadius = 0.5 + mids * 0.15;
    float midRingDist = abs(r - midRadius);
    float midRing = smoothstep(0.06, 0.0, midRingDist) * mids;
    float midSegments = sin(angle * 6.0 + t * 1.2) * 0.5 + 0.5;
    midSegments = smoothstep(0.2, 0.8, midSegments);
    midRing *= (0.5 + midSegments * 0.5);
    float midGlow = 0.012 / (midRingDist + 0.012) * mids * 0.4;

    // Upper-mid ripples: undulating ring further out
    float umRadius = 0.7 + upperMids * 0.1;
    float umWave = sin(angle * 10.0 - t * 2.0) * upperMids * 0.06;
    float umRingDist = abs(r - umRadius - umWave);
    float umRing = smoothstep(0.035, 0.0, umRingDist) * upperMids;
    float umGlow = 0.008 / (umRingDist + 0.008) * upperMids * 0.3;

    // High-frequency rays: thin radial lines from center
    float rays = pow(abs(sin(angle * 12.0 + t * 0.8)), 24.0);
    rays *= smoothstep(0.85, 0.2, r) * smoothstep(0.08, 0.25, r);
    float highRays = rays * highs * 1.2;

    // Finer sparkle layer
    float sparkle = pow(abs(sin(angle * 24.0 - t * 1.5)), 50.0);
    sparkle *= smoothstep(0.65, 0.12, r) * smoothstep(0.05, 0.18, r);
    float highSparkle = sparkle * highs * 0.7;

    // Color driven by frequency content
    float3 bassColor = float3(0.7, 0.15, 0.35);
    float3 midColor = float3(0.15, 0.4, 0.8);
    float3 upperMidColor = float3(0.4, 0.25, 0.85);
    float3 highColor = float3(0.2, 0.8, 0.5);

    float total = bass + mids + highs + 0.001;
    float3 audioColor = (bassColor * bass + midColor * mids + highColor * highs) / total;

    // Angular color variation
    float angShift = sin(angle * 3.0 + t * 0.4) * 0.5 + 0.5;
    float3 col = mix(audioColor, audioColor.gbr, angShift * 0.25);

    col *= (coreGlow + rings);

    // Layer mid-frequency visuals
    col += midRing * midColor * 1.5;
    col += midGlow * midColor;

    // Layer upper-mid ripples
    col += umRing * upperMidColor * 1.2;
    col += umGlow * upperMidColor;

    // Layer high-frequency rays and sparkles
    col += highRays * highColor * 1.5;
    col += highSparkle * float3(0.5, 0.9, 0.7);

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

// --- Visualization 1: Spectrogram (RGB) ---

fragment float4 spectrogramFragment(VertexOut in [[stage_in]],
                                    constant AudioUniforms &u [[buffer(0)]],
                                    constant float *bins [[buffer(1)]]) {
    float2 uv = in.uv;
    const int binCount = 32;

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

// --- Visualization 2: Spectrogram (Pink) ---

fragment float4 pinkSpectrogramFragment(VertexOut in [[stage_in]],
                                        constant AudioUniforms &u [[buffer(0)]],
                                        constant float *bins [[buffer(1)]]) {
    float2 uv = in.uv;
    const int binCount = 32;

    int binIndex = clamp(int(uv.x * float(binCount)), 0, binCount - 1);
    float magnitude = bins[binIndex];

    float barLocalX = fract(uv.x * float(binCount));
    float gap = smoothstep(0.0, 0.08, barLocalX) * smoothstep(1.0, 0.92, barLocalX);

    float inBar = step(uv.y, magnitude) * gap;

    float3 pinkBase = float3(1.0, 0.71, 0.76);
    float3 pinkBright = float3(1.0, 0.85, 0.88);
    float heightT = uv.y / max(magnitude, 0.001);
    float3 barColor = mix(pinkBase, pinkBright, clamp(heightT * 0.5, 0.0, 1.0));

    float peakGlow = smoothstep(magnitude - 0.05, magnitude, uv.y);
    barColor += peakGlow * float3(0.15, 0.08, 0.1);

    float3 bgColor = float3(0.04, 0.02, 0.03);
    float gridLine = smoothstep(0.003, 0.0, abs(uv.y - 0.25))
                   + smoothstep(0.003, 0.0, abs(uv.y - 0.50))
                   + smoothstep(0.003, 0.0, abs(uv.y - 0.75));
    bgColor += gridLine * float3(0.1, 0.06, 0.08);

    float3 col = mix(bgColor, barColor, inBar);

    return float4(col, 1.0);
}

// --- Visualization 3: Geometric Orbits ---

float sdPolygon(float2 p, float r, int sides) {
    float angle = atan2(p.y, p.x);
    float slice = 6.2831853 / float(sides);
    float d = cos(floor(0.5 + angle / slice) * slice - angle) * length(p);
    return d - r;
}

fragment float4 geometricFragment(VertexOut in [[stage_in]],
                                  constant AudioUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float2 p = (uv - 0.5) * 2.0;
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    p.x *= aspect;

    float t = u.time;
    float bass = (u.subBass + u.bass) * 0.5;
    float mids = u.mids;
    float highs = (u.upperMids + u.highs) * 0.5;
    float kick = u.bassHit;

    float3 col = float3(0.02, 0.02, 0.04);

    // Ring 1: 3 triangles, reacts to bass
    {
        float ringRadius = 0.35 + bass * 0.15;
        float rotSpeed = t * 0.5;
        float shapeSize = 0.06 + bass * 0.08;

        for (int i = 0; i < 3; i++) {
            float a = float(i) * 6.2831853 / 3.0 + rotSpeed;
            float2 center = float2(cos(a), sin(a)) * ringRadius;
            float2 lp = p - center;
            float sa = sin(a + t * 0.3);
            float ca = cos(a + t * 0.3);
            lp = float2(lp.x * ca - lp.y * sa, lp.x * sa + lp.y * ca);
            float d = sdPolygon(lp, shapeSize, 3);
            float shape = smoothstep(0.01, -0.01, d);
            float glow = 0.005 / (abs(d) + 0.005);
            col += shape * float3(0.9, 0.2, 0.3) * (0.5 + bass);
            col += glow * float3(0.5, 0.1, 0.15) * 0.3;
        }
    }

    // Ring 2: 5 squares, reacts to mids
    {
        float ringRadius = 0.6 + mids * 0.1;
        float rotSpeed = -t * 0.3;
        float shapeSize = 0.04 + mids * 0.06;

        for (int i = 0; i < 5; i++) {
            float a = float(i) * 6.2831853 / 5.0 + rotSpeed;
            float2 center = float2(cos(a), sin(a)) * ringRadius;
            float2 lp = p - center;
            float sa = sin(-a + t * 0.2);
            float ca = cos(-a + t * 0.2);
            lp = float2(lp.x * ca - lp.y * sa, lp.x * sa + lp.y * ca);
            float d = sdPolygon(lp, shapeSize, 4);
            float shape = smoothstep(0.01, -0.01, d);
            float glow = 0.005 / (abs(d) + 0.005);
            col += shape * float3(0.2, 0.5, 0.9) * (0.5 + mids);
            col += glow * float3(0.1, 0.25, 0.5) * 0.3;
        }
    }

    // Ring 3: 8 hexagons, reacts to highs
    {
        float ringRadius = 0.85 + highs * 0.08;
        float rotSpeed = t * 0.2;
        float shapeSize = 0.03 + highs * 0.04;

        for (int i = 0; i < 8; i++) {
            float a = float(i) * 6.2831853 / 8.0 + rotSpeed;
            float2 center = float2(cos(a), sin(a)) * ringRadius;
            float2 lp = p - center;
            float sa = sin(a * 2.0 + t * 0.4);
            float ca = cos(a * 2.0 + t * 0.4);
            lp = float2(lp.x * ca - lp.y * sa, lp.x * sa + lp.y * ca);
            float d = sdPolygon(lp, shapeSize, 6);
            float shape = smoothstep(0.01, -0.01, d);
            float glow = 0.004 / (abs(d) + 0.004);
            col += shape * float3(0.3, 0.8, 0.4) * (0.5 + highs);
            col += glow * float3(0.15, 0.4, 0.2) * 0.3;
        }
    }

    // Connecting orbital trails
    float cr = length(p);
    float ca = atan2(p.y, p.x);

    float trail1 = smoothstep(0.015, 0.0, abs(cr - 0.35 - bass * 0.15));
    col += trail1 * float3(0.3, 0.08, 0.1) * (0.3 + bass * 0.3);

    float trail2 = smoothstep(0.012, 0.0, abs(cr - 0.6 - mids * 0.1));
    col += trail2 * float3(0.08, 0.15, 0.3) * (0.3 + mids * 0.3);

    float trail3 = smoothstep(0.01, 0.0, abs(cr - 0.85 - highs * 0.08));
    col += trail3 * float3(0.1, 0.25, 0.12) * (0.3 + highs * 0.3);

    // Center glow
    float centerGlow = 0.025 / (cr + 0.08);
    col += centerGlow * float3(0.4, 0.25, 0.5) * (0.5 + u.energy);

    // Beat flash
    col += kick * kick * float3(0.1, 0.07, 0.15);

    return float4(clamp(col, 0.0, 1.0), 1.0);
}

// --- Visualization 4: Fire ---

float fireHash(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float fireNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);

    float a = fireHash(i);
    float b = fireHash(i + float2(1.0, 0.0));
    float c = fireHash(i + float2(0.0, 1.0));
    float d = fireHash(i + float2(1.0, 1.0));

    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fireFbm(float2 p) {
    float val = 0.0;
    float amp = 0.5;
    float2 shift = float2(100.0, 100.0);
    for (int i = 0; i < 5; i++) {
        val += amp * fireNoise(p);
        p = p * 2.0 + shift;
        amp *= 0.5;
    }
    return val;
}

fragment float4 fireFragment(VertexOut in [[stage_in]],
                             constant AudioUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float t = u.time;
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);

    float bass = (u.subBass + u.bass) * 0.5;
    float mids = u.mids;
    float highs = (u.upperMids + u.highs) * 0.5;
    float kick = u.bassHit;
    float energy = u.energy;

    // p.y = 0 at bottom edge, 1 at top — flames rise from bottom
    float2 p = float2((uv.x - 0.5) * aspect, uv.y);

    // Organic coordinate warping
    float2 warp1 = float2(
        fireFbm(p * 3.0 + float2(t * 0.15, t * 0.1)),
        fireFbm(p * 3.0 + float2(t * 0.1, -t * 0.2))
    );
    float2 warp2 = float2(
        fireFbm(p * 4.0 + warp1 * 2.0 + float2(t * 0.08, t * 0.12)),
        fireFbm(p * 4.0 + warp1 * 2.0 + float2(-t * 0.1, t * 0.05))
    );

    // Bass layer: thick orange base — low idle height, surges with bass/kicks
    float2 fp1 = p + warp1 * 0.15 * (1.0 + bass * 0.5);
    float n1 = fireFbm(fp1 * float2(3.0, 2.0) + float2(0.0, -t * 0.5));
    float height1 = 0.22 + bass * 0.6 + kick * 0.4;
    float f1 = smoothstep(height1, 0.0, fp1.y) * (n1 * 0.45 + 0.55);

    // Mids layer: pink flames with gentle sway
    float sway = sin(t * 0.7 + p.y * 3.0) * 0.03 * mids;
    float2 fp2 = p + warp2 * 0.12 * (1.0 + mids * 0.4) + float2(sway, 0.0);
    float n2 = fireFbm(fp2 * float2(4.5, 2.5) + float2(40.0, -t * 0.7));
    float height2 = 0.16 + mids * 0.55;
    float f2 = smoothstep(height2, 0.0, fp2.y) * (n2 * 0.55 + 0.45);

    // Highs layer: wispy purple tendrils
    float2 fp3 = p + warp1 * 0.2 * (1.0 + highs * 0.3);
    float n3 = fireFbm(fp3 * float2(5.5, 3.5) + float2(80.0, -t * 1.0));
    float height3 = 0.10 + highs * 0.45;
    float f3 = smoothstep(height3, 0.0, fp3.y) * (n3 * 0.65 + 0.35);

    // Color each layer
    float3 col1 = mix(float3(0.7, 0.25, 0.03), float3(1.0, 0.65, 0.12), f1) * f1;
    float3 col2 = mix(float3(0.65, 0.12, 0.35), float3(1.0, 0.5, 0.7), f2) * f2;
    float3 col3 = mix(float3(0.3, 0.08, 0.45), float3(0.75, 0.35, 0.9), f3) * f3;

    float3 col = col1 + col2 * 0.85 + col3 * 0.7;

    // Subtle warm glow where orange and pink overlap
    col += f1 * f2 * float3(1.0, 0.75, 0.5) * 0.25;

    // Sparse embers only in the flame region
    float embers = pow(fireNoise(p * 18.0 + float2(t * 0.3, -t * 2.0)), 12.0);
    embers *= smoothstep(0.5, 0.0, p.y) * energy;
    col += embers * float3(1.0, 0.6, 0.3) * 0.35;

    // Clean black background
    col = max(col, float3(0.015, 0.008, 0.02));

    return float4(clamp(col, 0.0, 1.0), 1.0);
}
