#include <metal_stdlib>
using namespace metal;

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct LayerUniforms {
    // halfExtents.xy, canvasAspect, layerScale
    float4 geom;
    // layerPos.xy, layerRotationRad, opacity
    float4 transform;
    // cameraPan.xy, cameraZoom, cameraTiltRad
    float4 camera;
    // zDepth, shakeX, shakeY, reserved
    float4 parallax;
};

struct AuraUniforms {
    // rgb, intensity
    float4 colorAndIntensity;
    // centerX, centerY, radius, time
    float4 params;
    // canvasAspect, cameraZoom, cameraPanX, cameraPanY
    float4 view;
};

struct EmberUniforms {
    // time, intensity, speed, canvasAspect
    float4 params;
    // cameraPanX, cameraPanY, cameraZoom, reserved
    float4 view;
};

struct MistUniforms {
    // time, opacity, speed, canvasAspect
    float4 params;
    // cameraPanX, cameraPanY, cameraZoom, reserved
    float4 view;
};

struct GradeUniforms {
    // exposure, contrast, saturation, warmth
    float4 grade;
    // vignetteIntensity, canvasAspect, time, reserved
    float4 finish;
};

// MARK: - Fullscreen Quad Vertex Shader

vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    const float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };

    FullscreenOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

// MARK: - 2.5D Layer Vertex & Fragment Shaders

vertex FullscreenOut layerVertex(uint vid [[vertex_id]],
                                 constant LayerUniforms &u [[buffer(0)]]) {
    const float2 corners[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };

    float2 halfExtents = u.geom.xy;
    float canvasAspect = u.geom.z;
    float layerScale = u.geom.w;

    float2 layerPos = u.transform.xy;
    float layerRot = u.transform.z;

    float2 camPan = u.camera.xy;
    float camZoom = u.camera.z;
    float camTilt = u.camera.w;

    float zDepth = u.parallax.x;
    float2 shake = u.parallax.yz;

    // 1. Scale unit quad in isotropic canvas coordinates (X in [-aspect, aspect], Y in [-1, 1])
    float2 p = corners[vid] * halfExtents * layerScale;

    // 2. Rotate layer around its own center
    float cs = cos(layerRot);
    float sn = sin(layerRot);
    p = float2(p.x * cs - p.y * sn, p.x * sn + p.y * cs);

    // 3. Translate layer into world space
    p += layerPos;

    // 4. 2.5D Camera parallax: deeper layers move and zoom more subtly than foreground layers
    float effectiveZoom = max(0.25, 1.0 + (camZoom - 1.0) * (0.35 + 0.65 * zDepth));
    float2 effectivePan = camPan * zDepth + shake * (0.5 + 0.5 * zDepth);
    p = (p - effectivePan) * effectiveZoom;

    // 5. Camera tilt
    float ct = cos(camTilt);
    float st = sin(camTilt);
    p = float2(p.x * ct - p.y * st, p.x * st + p.y * ct);

    // 6. Convert isotropic coordinates back to NDC
    float2 ndc = float2(p.x / canvasAspect, p.y);

    FullscreenOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

fragment float4 layerFragment(FullscreenOut in [[stage_in]],
                              texture2d<float> layerTex [[texture(0)]],
                              constant LayerUniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 tex = layerTex.sample(s, in.uv);
    float opacity = clamp(u.transform.w, 0.0, 1.0);
    // Textures are stored premultiplied RGBA8, so scaling all 4 channels preserves premultiplied blending
    return tex * opacity;
}

// MARK: - Divine Aura VFX (Rendered behind Subject)

fragment float4 divineAuraFragment(FullscreenOut in [[stage_in]],
                                   constant AuraUniforms &u [[buffer(0)]]) {
    float aspect = u.view.x;
    float camZoom = u.view.y;
    float2 camPan = u.view.zw;

    // Convert UV to isotropic canvas space (Y up)
    float2 p = float2((in.uv.x * 2.0 - 1.0) * aspect, (1.0 - in.uv.y * 2.0));
    float2 center = float2(u.params.x * aspect, u.params.y) - camPan * 0.85;
    float2 d = (p - center) / max(0.35, camZoom * 0.92);

    float dist = length(d);
    float radius = max(0.15, u.params.z);
    float time = u.params.w;

    // Soft radiant core + outer halo
    float core = exp(-pow(dist / (radius * 0.55), 2.0));
    float halo = exp(-pow(dist / (radius * 1.15), 1.65)) * 0.65;

    // Subtle rotating divine sun-rays
    float angle = atan2(d.y, d.x);
    float raysA = 0.5 + 0.5 * sin(angle * 12.0 + time * 0.55);
    float raysB = 0.5 + 0.5 * sin(angle * 20.0 - time * 0.35 + 1.4);
    float rays = mix(raysA, raysB, 0.45) * exp(-dist / (radius * 1.35)) * smoothstep(0.04, 0.25, dist);

    // Gentle divine breathing pulse
    float pulse = 0.90 + 0.10 * sin(time * 1.8);
    float glow = (core * 0.85 + halo * 0.70 + rays * 0.42) * pulse * u.colorAndIntensity.w;

    // Hot white-gold center tint
    float3 baseColor = u.colorAndIntensity.rgb;
    float3 hotColor = mix(baseColor, float3(1.0, 0.98, 0.90), clamp(core * 0.65, 0.0, 0.7));
    float3 finalRGB = hotColor * glow;

    return float4(finalRGB, clamp(glow, 0.0, 1.0));
}

// MARK: - Rising Glowing Embers VFX

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float emberLayer(float2 uv, float time, float scale, float speed, float seedOffset) {
    float2 p = uv * scale;
    p.y -= time * speed;
    p.x += sin(time * 0.7 + p.y * 0.45 + seedOffset) * 0.35;

    float2 gv = fract(p) - 0.5;
    float2 id = floor(p);

    float accum = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 offs = float2(float(x), float(y));
            float2 cellId = id + offs;
            float n = hash21(cellId + seedOffset);
            if (n < 0.52) continue;

            float n2 = hash21(cellId * 1.37 + 19.1 + seedOffset);
            float2 jitter = float2(n - 0.5, n2 - 0.5) * 0.72;
            jitter.x += sin(time * (1.2 + n * 2.0) + n2 * 6.2831) * 0.14;

            float d = length(gv - offs - jitter);
            float size = mix(0.025, 0.095, fract(n * 17.3));
            float flicker = 0.55 + 0.45 * sin(time * (4.0 + n * 7.0) + n2 * 12.0);
            float spark = smoothstep(size, size * 0.15, d) * flicker;
            float halo = exp(-d / (size * 2.1)) * 0.35 * flicker;
            accum += (spark + halo);
        }
    }
    return accum;
}

fragment float4 embersFragment(FullscreenOut in [[stage_in]],
                               constant EmberUniforms &u [[buffer(0)]]) {
    float time = u.params.x;
    float intensity = u.params.y;
    float speed = u.params.z;
    float aspect = u.params.w;

    // UV with Y pointing upward
    float2 uv = float2(in.uv.x * aspect, 1.0 - in.uv.y);
    uv -= u.view.xy * 0.35;

    float e1 = emberLayer(uv, time, 6.5, 0.55 * speed, 1.7);
    float e2 = emberLayer(uv, time, 11.0, 0.85 * speed, 13.4) * 0.78;
    float e3 = emberLayer(uv, time, 17.5, 1.20 * speed, 29.9) * 0.52;

    // Embers are richest near lower & mid frame and gently taper at very top
    float verticalMask = smoothstep(1.08, 0.18, uv.y);
    float total = (e1 + e2 + e3) * verticalMask * intensity;

    float3 warmOrange = float3(1.0, 0.44, 0.08);
    float3 hotGold = float3(1.0, 0.90, 0.48);
    float3 col = mix(warmOrange, hotGold, clamp(total * 0.85, 0.0, 1.0)) * total;

    return float4(col, clamp(total, 0.0, 1.0));
}

// MARK: - Procedural Volumetric Mist / Smoke Drift VFX

static float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);

    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));

    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm(float2 p) {
    float val = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        val += amp * valueNoise(p);
        p = p * 2.03 + float2(17.1, 31.7);
        amp *= 0.5;
    }
    return val;
}

fragment float4 mistFragment(FullscreenOut in [[stage_in]],
                             constant MistUniforms &u [[buffer(0)]]) {
    float time = u.params.x;
    float opacity = u.params.y;
    float speed = u.params.z;
    float aspect = u.params.w;

    float2 uv = float2(in.uv.x * aspect, 1.0 - in.uv.y);
    float2 p1 = uv * float2(2.6, 3.2) + float2(time * 0.14 * speed, -time * 0.04 * speed);
    float2 p2 = uv * float2(4.4, 5.2) + float2(-time * 0.09 * speed, -time * 0.06 * speed);

    float n1 = fbm(p1);
    float n2 = fbm(p2 + float2(n1 * 1.1, n1 * 0.6));
    float smoke = smoothstep(0.28, 0.82, n1 * 0.55 + n2 * 0.55);

    // Concentrate mist softly along bottom third + subtle upper veil
    float bottomBand = smoothstep(0.75, 0.02, uv.y);
    float alpha = smoke * (0.28 + 0.72 * bottomBand) * opacity;

    float3 mistColor = float3(0.86, 0.89, 0.95);
    return float4(mistColor * alpha, clamp(alpha, 0.0, 1.0));
}

// MARK: - Final Cinematic Color Grade & Vignette Pass

fragment float4 gradeAndVignetteFragment(FullscreenOut in [[stage_in]],
                                         texture2d<float> sceneTex [[texture(0)]],
                                         constant GradeUniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 col = sceneTex.sample(s, in.uv);
    float3 rgb = col.rgb;

    float exposure = u.grade.x;
    float contrast = u.grade.y;
    float saturation = u.grade.z;
    float warmth = u.grade.w;
    float vignetteStrength = u.finish.x;

    // 1. Exposure
    rgb *= exp2(exposure);

    // 2. Warmth / Temperature shift
    rgb.r *= (1.0 + warmth * 0.20);
    rgb.g *= (1.0 + warmth * 0.05);
    rgb.b *= (1.0 - warmth * 0.22);

    // 3. Contrast around mid-grey
    rgb = (rgb - 0.5) * contrast + 0.5;

    // 4. Saturation
    float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    rgb = mix(float3(luma), rgb, saturation);

    // 5. Gentle filmic highlight rolloff
    rgb = max(rgb, 0.0);
    rgb = (rgb * (2.51 * rgb + 0.03)) / (rgb * (2.43 * rgb + 0.59) + 0.14);

    // 6. Smooth radial vignette
    float2 centered = in.uv * 2.0 - 1.0;
    centered.x *= 0.78;
    float distSq = dot(centered, centered);
    float vig = 1.0 - smoothstep(0.32, 1.48, distSq) * clamp(vignetteStrength, 0.0, 1.0);
    rgb *= vig;

    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}
