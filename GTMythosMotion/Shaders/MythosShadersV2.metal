#include <metal_stdlib>
using namespace metal;

// MARK: - Shared Structures (16-byte aligned)

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct Scene25DUniforms {
    // camOffset.xy, camZoom, camTiltRad
    float4 camera;
    // time, sceneTime, depthStrength, intensityMult
    float4 timing;
    // hipPivot.xy, chestCenter.xy
    float4 bodyA;
    // leftEye.xy, rightEye.xy
    float4 eyes;
    // tilakCenter.xy, faceCenter.xy
    float4 face;
    // faceRadius, hasFace, breathAmp, windAmp
    float4 puppet;
    // fireColor.rgb, godRayIntensity
    float4 fireAndRays;
    // rimColor.rgb, emberIntensity
    float4 rimAndEmbers;
    // mistOpacity, warmth, contrast, vignette
    float4 grade;
    // auraFlare, shakeX, shakeY, canvasAspect
    float4 reactive;
};

struct TransitionUniforms {
    // progress, intensity, dirX, dirY
    float4 params;
    // tintR, tintG, tintB, aspect
    float4 style;
};

struct WordInstance {
    float4 screenRect; // x, y, w, h in canvas pixels
    float4 uvRect;     // uMin, vMin, uMax, vMax
    float4 timing;     // startTime, endTime, emphasis (0/1), pad
};

struct SubtitleUniforms {
    float4 frame; // time, cueStartTime, invCanvasW, invCanvasH
    float4 shadow; // shadowOffsetU, shadowOffsetV, alphaMult, pad
};

struct SubtitleVertOut {
    float4 position [[position]];
    float2 uv;
    float2 localUV;
    float  activeAmount;
    float  wordProgress;
    float  cueAlpha;
};

constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler linearRepeat(coord::normalized, address::repeat, filter::linear);

// MARK: - Fullscreen Quad Vertex Shader

vertex FullscreenOut fullscreenVertexV2(uint vid [[vertex_id]]) {
    const float2 pos[4] = {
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
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

// MARK: - Subdivided 2.5D Mesh Vertex Shader (Depth Parallax + Living Character Motion)

vertex FullscreenOut scene25DVertex(
    const device float2 *gridUV [[buffer(0)]],
    constant Scene25DUniforms &u [[buffer(1)]],
    texture2d<float, access::sample> depthTex [[texture(0)]],
    uint vid [[vertex_id]]
) {
    float2 uv = gridUV[vid];
    float depth = depthTex.sample(linearClamp, uv, level(0)).r;

    float time = u.timing.x;
    float depthStrength = u.timing.z;
    float intensity = u.timing.w;

    float2 pos = uv;

    // 1. Living Character Breathing (Chest Gaussian falloff, masked to foreground depth)
    float fgMask = smoothstep(0.32, 0.62, depth);
    float2 chestCenter = u.bodyA.zw;
    float2 dChest = (uv - chestCenter) / float2(0.22, 0.16);
    float wBreath = exp(-0.5 * dot(dChest, dChest)) * fgMask;
    float bWave = sin(time * 1.55) - 0.15 * sin(time * 3.10);
    pos += float2(dChest.x * 0.45, -0.40 + dChest.y * 0.25) * (wBreath * bWave * u.puppet.z * intensity);

    // 2. Subtle Torso Sway around Hip Pivot
    float2 hipPivot = u.bodyA.xy;
    float wSway = pow(smoothstep(hipPivot.y, max(0.05, chestCenter.y - 0.25), uv.y), 1.4) * fgMask;
    float swayAngle = sin(time * 0.95 + 0.7) * 0.014 * intensity * wSway;
    float2 rel = pos - hipPivot;
    float cs = cos(swayAngle), sn = sin(swayAngle);
    pos = hipPivot + float2(rel.x * cs - rel.y * sn, rel.x * sn + rel.y * cs);

    // 3. Edge-Only Flowing Hair / Drapery Wind Wave (protected outside face ellipse)
    float2 faceCenter = u.face.zw;
    float faceRadius = max(0.08, u.puppet.x);
    float faceProtect = smoothstep(faceRadius * 0.95, faceRadius * 1.55, length(uv - faceCenter));
    float lowerEdge = smoothstep(0.25, 0.85, uv.y) * fgMask * faceProtect;
    float wave = sin(uv.y * 14.0 - time * 3.6) + 0.35 * sin(uv.y * 27.0 - time * 5.8);
    pos.x += lowerEdge * wave * u.puppet.w * intensity;

    // 4. 2.5D Depth-Displaced Camera Parallax + Overscan
    float2 camOffset = u.camera.xy + u.reactive.yz;
    float camZoom = u.camera.z;
    float camTilt = u.camera.w;

    float2 centered = pos - 0.5;
    float parallaxScale = (depth - 0.35) * depthStrength * intensity;
    centered -= camOffset * (0.45 + depth * 0.95);
    centered += camOffset * parallaxScale;

    // Zoom with subtle depth expansion
    float zZoom = max(0.5, camZoom * (1.0 + (depth - 0.4) * 0.08 * intensity));
    centered *= zZoom;

    // Camera tilt (aspect-corrected)
    float aspect = max(0.2, u.reactive.w);
    float2 iso = float2(centered.x * aspect, centered.y);
    float ct = cos(camTilt), st = sin(camTilt);
    iso = float2(iso.x * ct - iso.y * st, iso.x * st + iso.y * ct);
    centered = float2(iso.x / aspect, iso.y);

    // Map [0..1] UV space to NDC [-1..1]
    float2 ndc = float2(centered.x * 2.0, -centered.y * 2.0);

    FullscreenOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.uv = uv;
    return out;
}

// MARK: - Helper Math (Hash, Noise, Depth-to-Normal, Relighting)

static inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm3(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * valueNoise(p);
        p = p * 2.04 + float2(13.7, 29.3);
        a *= 0.5;
    }
    return v;
}

static inline half3 reconstructNormal(texture2d<half> depthTex, float2 uv, float2 px, half strength, thread half &edgeMask) {
    half zC = depthTex.sample(linearClamp, uv).r;
    half zL = depthTex.sample(linearClamp, uv - float2(px.x, 0.0)).r;
    half zR = depthTex.sample(linearClamp, uv + float2(px.x, 0.0)).r;
    half zU = depthTex.sample(linearClamp, uv - float2(0.0, px.y)).r;
    half zD = depthTex.sample(linearClamp, uv + float2(0.0, px.y)).r;

    half rawGrad = abs(zR - zL) + abs(zD - zU);
    edgeMask = smoothstep(0.015h, 0.075h, rawGrad);

    const half tau = 0.05h;
    zL = (abs(zL - zC) > tau) ? zC : zL;
    zR = (abs(zR - zC) > tau) ? zC : zR;
    zU = (abs(zU - zC) > tau) ? zC : zU;
    zD = (abs(zD - zC) > tau) ? zC : zD;

    half dzdx = (zR - zL) * strength;
    half dzdy = (zD - zU) * strength;
    return normalize(half3(-dzdx, dzdy, 1.0h));
}

static inline float emberField(float2 uv, float time, float scale, float speed, float seed) {
    float2 p = uv * scale;
    p.y -= time * speed;
    p.x += sin(time * 0.75 + p.y * 0.45 + seed) * 0.30;
    float2 gv = fract(p) - 0.5;
    float2 id = floor(p);
    float acc = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 o = float2(float(x), float(y));
            float n = hash21(id + o + seed);
            if (n < 0.58) continue;
            float n2 = hash21((id + o) * 1.41 + 17.3 + seed);
            float2 jitter = float2(n - 0.5, n2 - 0.5) * 0.7;
            float d = length(gv - o - jitter);
            float sz = mix(0.025, 0.085, fract(n * 13.7));
            float fl = 0.55 + 0.45 * sin(time * (4.5 + n * 6.5) + n2 * 10.0);
            acc += (smoothstep(sz, sz * 0.15, d) + exp(-d / (sz * 2.0)) * 0.32) * fl;
        }
    }
    return acc;
}

// MARK: - Main Fused 2.5D Relighting + Mythological VFX Fragment Shader

fragment half4 scene25DFragment(
    FullscreenOut in [[stage_in]],
    texture2d<half> colorTex [[texture(0)]],
    texture2d<half> depthTex [[texture(1)]],
    constant Scene25DUniforms &u [[buffer(1)]]
) {
    float2 uv = in.uv;
    float time = u.timing.x;
    float intensity = u.timing.w;
    float aspect = max(0.2, u.reactive.w);
    half auraFlare = half(u.reactive.x);

    // Subtle heat-haze distortion near lower frame / background
    half depth = depthTex.sample(linearClamp, uv).r;
    float hazeMask = smoothstep(0.45, 0.95, uv.y) * (1.0 - float(depth) * 0.65) * 0.0028 * intensity;
    float2 warpedUV = uv + float2(
        sin(uv.y * 28.0 - time * 5.2) * hazeMask,
        cos(uv.x * 22.0 - time * 4.1) * hazeMask * 0.6
    );

    half3 albedo = colorTex.sample(linearClamp, warpedUV).rgb;
    float2 texel = float2(1.0 / max(1.0, float(depthTex.get_width())), 1.0 / max(1.0, float(depthTex.get_height())));

    // 1. Depth-to-Normal Dynamic 2.5D Relighting (Firelight + Anime Rim + Gold Armor Specular)
    half edgeMask = 0.0h;
    half3 N = reconstructNormal(depthTex, warpedUV, texel * 2.0, 8.0h, edgeMask);

    half flicker = 0.88h + 0.08h * half(sin(time * 13.3)) + 0.04h * half(sin(time * 27.1 + 1.2)) + auraFlare * 0.35h;
    half3 fragPos = half3(half((uv.x * 2.0 - 1.0) * aspect), half(1.0 - uv.y * 2.0), depth * 0.45h);
    half3 firePos = half3(half(sin(time * 0.8) * 0.25), -0.45h, 0.72h);
    half3 Lvec = firePos - fragPos;
    half distSq = dot(Lvec, Lvec) + 0.25h;
    half3 L = normalize(Lvec);
    half diff = saturate((dot(N, L) + 0.35h) / 1.35h);

    half luma = dot(albedo, half3(0.299h, 0.587h, 0.114h));
    half warmthMask = saturate((albedo.r - albedo.b) * 2.0h);
    half armorMask = smoothstep(0.35h, 0.78h, luma * 0.7h + warmthMask * 0.5h);

    half3 V = half3(0.0h, 0.0h, 1.0h);
    half3 H = normalize(L + V);
    half spec = pow(max(dot(N, H), 0.0h), 28.0h) * armorMask * 0.95h;

    half3 fireCol = half3(u.fireAndRays.rgb);
    half3 rimCol = half3(u.rimAndEmbers.rgb);
    half3 rgb = albedo + (albedo * diff * 0.28h + spec * 0.55h) * fireCol * (flicker / distSq) * half(0.55 * intensity);

    // Anime Rim-Lighting along silhouette & Fresnel edge
    half fresnel = pow(saturate(1.0h - max(dot(N, V), 0.0h)), 2.6h);
    half rimFactor = saturate(fresnel * 0.75h + edgeMask * 0.70h) * smoothstep(0.25h, 0.55h, depth);
    rgb += rimCol * rimFactor * half((0.32 + float(auraFlare) * 0.28) * intensity);

    // 2. Vision-Locked Glowing Eyes & Tilak Pulse (Fragment Only, Zero Face Distortion)
    if (u.puppet.y > 0.5) {
        float2 aspectScale = float2(aspect, 1.0);
        float dL = length((uv - u.eyes.xy) * aspectScale);
        float dR = length((uv - u.eyes.zw) * aspectScale);
        float dT = length((uv - u.face.xy) * aspectScale);
        half pulse = 0.75h + 0.25h * half(sin(time * 2.4)) + auraFlare * 0.5h;
        half eyeGlow = (exp(-dL * dL / 0.00018) + exp(-dR * dR / 0.00018)) * 0.55h * pulse;
        half tilakGlow = exp(-dT * dT / 0.00028) * 0.45h * pulse;
        rgb += half3(1.0h, 0.88h, 0.45h) * (eyeGlow + tilakGlow) * half(intensity);
    }

    // 3. Depth-Occluded Volumetric God-Rays (16-tap IGN radial march)
    half rayStrength = half(u.fireAndRays.w * intensity) * (1.0h + auraFlare * 0.45h);
    if (rayStrength > 0.01h) {
        float2 lightPos = float2(0.5, 0.26);
        float2 delta = (uv - lightPos) / 16.0;
        float ign = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
        float2 samplePos = uv - delta * ign;
        half illum = 0.0h;
        half decay = 1.0h;
        for (int i = 0; i < 16; i++) {
            samplePos -= delta;
            half dSample = depthTex.sample(linearClamp, samplePos).r;
            half sky = 1.0h - smoothstep(0.35h, 0.62h, dSample);
            illum += sky * decay * 0.075h;
            decay *= 0.92h;
        }
        float radialFade = exp(-length((uv - lightPos) * float2(aspect, 1.0)) * 1.45);
        rgb += rimCol * illum * half(radialFade) * rayStrength;
    }

    // 4. Rising Glowing Embers
    float emberStrength = u.rimAndEmbers.w * intensity * (1.0 + float(auraFlare) * 0.65);
    if (emberStrength > 0.01) {
        float2 eUV = float2(uv.x * aspect, 1.0 - uv.y);
        float e1 = emberField(eUV, time, 6.5, 0.60, 2.3);
        float e2 = emberField(eUV, time, 11.5, 0.95, 17.9) * 0.72;
        float vMask = smoothstep(1.05, 0.15, eUV.y);
        float totalE = (e1 + e2) * vMask * emberStrength;
        half3 eCol = mix(half3(1.0h, 0.42h, 0.08h), half3(1.0h, 0.92h, 0.55h), half(saturate(totalE * 0.85)));
        rgb += eCol * half(totalE);
    }

    // 5. Volumetric Mist / Incense Drift
    float mistOpacity = u.grade.x * intensity;
    if (mistOpacity > 0.01) {
        float2 mUV = float2(uv.x * aspect, 1.0 - uv.y);
        float n1 = fbm3(mUV * float2(2.6, 3.2) + float2(time * 0.12, -time * 0.03));
        float smoke = smoothstep(0.30, 0.82, n1);
        float band = smoothstep(0.72, 0.02, mUV.y);
        half alpha = half(smoke * (0.25 + 0.75 * band) * mistOpacity);
        rgb = mix(rgb, half3(0.86h, 0.88h, 0.94h), alpha * 0.65h);
    }

    // 6. Color Grade + ACES Filmic Tonemap + Vignette + Midtone Film Grain
    half warmth = half(u.grade.y);
    half contrast = half(u.grade.z);
    half vignette = half(u.grade.w);

    rgb.r *= (1.0h + warmth * 0.18h);
    rgb.g *= (1.0h + warmth * 0.04h);
    rgb.b *= (1.0h - warmth * 0.20h);
    rgb = (rgb - 0.5h) * contrast + 0.5h;

    // ACES Filmic curve
    rgb = max(rgb, 0.0h);
    rgb = (rgb * (2.51h * rgb + 0.03h)) / (rgb * (2.43h * rgb + 0.59h) + 0.14h);

    // Radial Vignette
    float2 cUV = uv * 2.0 - 1.0;
    cUV.x *= 0.78;
    half vig = 1.0h - half(smoothstep(0.32, 1.50, dot(cUV, cUV))) * vignette;
    rgb *= vig;

    // Subtle midtone film grain (hides 8-bit video compression banding)
    half grain = (half(hash21(in.position.xy + fract(time * 37.0) * 100.0)) - 0.5h) * 0.025h;
    half midWeight = 1.0h - abs(luma * 2.0h - 1.0h);
    rgb += grain * midWeight;

    return half4(saturate(rgb), 1.0h);
}

// MARK: - 5 Cinematic GPU Transitions

static inline half3 sampleDualWhip(texture2d<half> texA, texture2d<half> texB, float2 p) {
    if (p.x >= 0.0 && p.x <= 1.0 && p.y >= 0.0 && p.y <= 1.0) {
        return texA.sample(linearClamp, p).rgb;
    }
    return texB.sample(linearClamp, fract(p)).rgb;
}

fragment half4 transitionWhipPan(
    FullscreenOut in [[stage_in]],
    texture2d<half> texA [[texture(0)]],
    texture2d<half> texB [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    float p = u.params.x;
    float ep = p < 0.5 ? 16.0 * p * p * p * p * p : 1.0 - pow(-2.0 * p + 2.0, 5.0) * 0.5;
    float vel = sin(3.14159265 * p);
    vel *= vel;

    float2 dir = u.params.zw;
    float2 blurStep = dir * (0.045 * vel * u.params.y);
    float2 chroma = dir * (0.004 * vel);
    half3 accum = half3(0.0h);

    constexpr int SAMPLES = 11;
    for (int i = 0; i < SAMPLES; i++) {
        float offs = (float(i) / float(SAMPLES - 1)) - 0.5;
        float2 shifted = in.uv + blurStep * offs + dir * ep;
        half r = sampleDualWhip(texA, texB, shifted + chroma).r;
        half g = sampleDualWhip(texA, texB, shifted).g;
        half b = sampleDualWhip(texA, texB, shifted - chroma).b;
        accum += half3(r, g, b);
    }
    return half4(accum / half(SAMPLES), 1.0h);
}

fragment half4 transitionGoldenFlash(
    FullscreenOut in [[stage_in]],
    texture2d<half> texA [[texture(0)]],
    texture2d<half> texB [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    float p = u.params.x;
    float flash = exp(-pow((p - 0.48) / 0.16, 2.0)) * u.params.y;
    float2 zoomUV = (in.uv - 0.5) / (1.0 + 0.06 * flash) + 0.5;

    float blend = smoothstep(0.42, 0.56, p);
    half3 base = mix(texA.sample(linearClamp, zoomUV).rgb, texB.sample(linearClamp, zoomUV).rgb, half(blend));

    float n = fbm3(in.uv * float2(3.0, 5.0) + float2(p * 0.9, -p * 0.5));
    float radial = 1.0 - smoothstep(0.0, 0.95, length((in.uv - 0.5) * float2(1.0, 1.77)));
    float leak = clamp(flash * (0.55 + 0.75 * radial + 0.40 * n), 0.0, 1.6);

    half3 gold = mix(half3(u.style.rgb), half3(1.0h, 0.97h, 0.88h), half(saturate(leak - 0.45)));
    return half4(saturate(base + gold * half(leak)), 1.0h);
}

fragment half4 transitionZoomPortal(
    FullscreenOut in [[stage_in]],
    texture2d<half> texA [[texture(0)]],
    texture2d<half> texB [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    float p = u.params.x;
    float2 d = in.uv - 0.5;
    float aspectDist = length(d * float2(1.0, 1.777));

    float angle = 0.60 * p * u.params.y * saturate(1.0 - aspectDist);
    float cs = cos(angle), sn = sin(angle);
    float2 rotD = float2(d.x * cs - d.y * sn, d.x * sn + d.y * cs);
    float2 uvA = rotD / (1.0 + 2.6 * p * p) + 0.5;

    float scaleB = mix(0.64, 1.0, 1.0 - pow(1.0 - p, 3.0));
    float2 uvB = d / scaleB + 0.5;

    float n = fbm3(in.uv * 4.5 + float2(0.0, -p * 1.2));
    float radius = p * 1.45;
    float mask = smoothstep(radius + 0.08, radius - 0.08, aspectDist + (n - 0.5) * 0.14);

    half3 colA = texA.sample(linearClamp, uvA).rgb;
    half3 colB = texB.sample(linearClamp, uvB).rgb;
    float rim = 4.0 * mask * (1.0 - mask) * (1.0 - p * 0.45);
    half3 col = mix(colA, colB, half(mask)) + half3(u.style.rgb) * half(rim * 1.35);
    return half4(saturate(col), 1.0h);
}

fragment half4 transitionSmokeWipe(
    FullscreenOut in [[stage_in]],
    texture2d<half> texA [[texture(0)]],
    texture2d<half> texB [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    float p = u.params.x;
    float fbm = fbm3(in.uv * float2(3.5, 6.0) + float2(p * 0.5, -p * 0.8));
    float grad = dot(in.uv - 0.5, u.params.zw) + 0.5;
    float field = grad * 0.60 + fbm * 0.40;
    float thresh = mix(-0.18, 1.18, p);
    float alpha = smoothstep(thresh - 0.14, thresh + 0.14, field);

    float band = 4.0 * alpha * (1.0 - alpha);
    float2 refract = float2(fbm - 0.5, 0.5 - fbm) * (0.018 * band);
    half3 colA = texA.sample(linearClamp, in.uv + refract).rgb;
    half3 colB = texB.sample(linearClamp, in.uv - refract).rgb;
    half3 smoke = half3(0.86h, 0.78h, 0.68h);

    half3 mixed = mix(colA, colB, half(alpha));
    return half4(mix(mixed, smoke, half(band * 0.55 * u.params.y)), 1.0h);
}

fragment half4 transitionCrossDissolve(
    FullscreenOut in [[stage_in]],
    texture2d<half> texA [[texture(0)]],
    texture2d<half> texB [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    float3 a = pow(max(float3(texA.sample(linearClamp, in.uv).rgb), 0.0), 2.2);
    float3 b = pow(max(float3(texB.sample(linearClamp, in.uv).rgb), 0.0), 2.2);
    float w = smoothstep(0.0, 1.0, u.params.x);
    return half4(half3(pow(mix(a, b, w), 1.0 / 2.2)), 1.0h);
}

// MARK: - GPU Devanagari Karaoke Subtitle Shader

static inline float elasticPop(float dt, float amp) {
    if (dt <= 0.0) return 0.0;
    if (dt >= 0.35) return 1.0;
    return 1.0 - exp(-11.0 * dt) * cos(22.0 * dt) * amp;
}

vertex SubtitleVertOut subtitleVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device WordInstance *words [[buffer(0)]],
    constant SubtitleUniforms &u [[buffer(1)]]
) {
    const float2 corners[4] = { float2(0,0), float2(1,0), float2(0,1), float2(1,1) };
    float2 c = corners[vid];
    WordInstance w = words[iid];

    float time = u.frame.x;
    float cueStart = u.frame.y;
    float cueDt = max(0.0, time - cueStart);
    float wordStart = w.timing.x;
    float wordEnd = w.timing.y;
    bool isActive = (time >= wordStart && time <= wordEnd);
    float wordDt = time - wordStart;

    float cueScale = mix(0.84, 1.0, saturate(elasticPop(cueDt, 1.0)));
    float targetPop = (w.timing.z > 0.5) ? 1.18 : 1.10;
    float wordScale = isActive ? mix(1.0, targetPop, saturate(elasticPop(wordDt, 0.85))) : 1.0;
    float totalScale = cueScale * wordScale;

    float2 center = w.screenRect.xy + w.screenRect.zw * 0.5;
    float2 posPx = center + (c - 0.5) * w.screenRect.zw * totalScale;
    posPx.y += (1.0 - saturate(cueDt / 0.14)) * 16.0;

    SubtitleVertOut out;
    out.position = float4(posPx * u.frame.zw * 2.0 - 1.0, 0.0, 1.0);
    out.position.y *= -1.0;
    out.uv = mix(w.uvRect.xy, w.uvRect.zw, c);
    out.localUV = c;
    out.activeAmount = isActive ? 1.0 : 0.0;
    out.wordProgress = saturate((time - wordStart) / max(0.001, wordEnd - wordStart));
    out.cueAlpha = saturate(cueDt / 0.06) * u.shadow.z;
    return out;
}

fragment half4 subtitleFragment(
    SubtitleVertOut in [[stage_in]],
    texture2d<half> maskTex [[texture(0)]],
    constant SubtitleUniforms &u [[buffer(1)]]
) {
    half2 rg = maskTex.sample(linearClamp, in.uv).rg;
    half fillA = rg.r;
    half strokeA = rg.g;

    float2 shOff = u.shadow.xy;
    half sh = (
        maskTex.sample(linearClamp, in.uv + shOff).g +
        maskTex.sample(linearClamp, in.uv + shOff + float2( 0.002, 0.002)).g +
        maskTex.sample(linearClamp, in.uv + shOff + float2(-0.002, 0.002)).g +
        maskTex.sample(linearClamp, in.uv + shOff + float2( 0.0,   0.004)).g
    ) * 0.25h;
    half4 shadowCol = half4(0.04h, 0.02h, 0.01h, sh * 0.75h);
    half4 strokeCol = half4(0.06h, 0.02h, 0.01h, strokeA);

    half y = half(in.localUV.y);
    half3 goldTop = half3(1.00h, 0.95h, 0.70h);
    half3 goldMid = half3(0.98h, 0.74h, 0.05h);
    half3 goldBot = half3(0.76h, 0.42h, 0.00h);
    half3 gold = (y < 0.5h) ? mix(goldTop, goldMid, y * 2.0h) : mix(goldMid, goldBot, (y - 0.5h) * 2.0h);

    half shimmerPos = half(in.wordProgress) * 1.4h - 0.2h;
    half shimmer = smoothstep(0.18h, 0.0h, abs((half(in.localUV.x) + y * 0.25h) - shimmerPos));
    gold += half3(0.32h, 0.24h, 0.10h) * shimmer * half(in.activeAmount);

    half3 ivory = half3(1.00h, 0.98h, 0.93h);
    half3 fillRGB = mix(ivory, gold, half(in.activeAmount));

    half4 outCol = shadowCol;
    outCol = half4(strokeCol.rgb * strokeCol.a, strokeCol.a) + outCol * (1.0h - strokeCol.a);
    outCol = half4(fillRGB * fillA, fillA) + outCol * (1.0h - fillA);
    return outCol * half(in.cueAlpha);
}
