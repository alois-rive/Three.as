// three.js SSRNode (examples/jsm/tsl/display/SSRNode.js, r188dev), its
// mirror path (`stochastic` false) with traceLinear
// (examples/jsm/tsl/utils/traceLinear.js): one reflected ray a pixel,
// marched in screen space through the pre-pass depth; a hit takes the
// beauty's colour there, weighted by the environment BRDF and faded toward
// maxDistance. Output: the reflection premultiplied by its coverage, with
// the coverage in alpha (vec4(0) where three.js discards: the background,
// non-metals, no hit).
//
// Post shader contract (see copy.wgsl): in.uv has v down, as three.js's
// WebGPU uv, so TSL's getViewPosition / getScreenPositionAndDepth are
// ported as they are (NDC y = 1 - 2v, depth [0, 1]). Depth and normals are
// read with textureLoad (nearest, as three.js's example's targets; the
// march is non-uniform control flow); the beauty, metalness, roughness and
// specular textures with textureSampleLevel on the beauty's sampler.
// Compile-time switches of three.js (binaryRefine, reflectNonMetals, the
// camera type) are uniforms. The DFG term is three.wgsl's DFGApprox (the
// one the renderer's IBL uses; three.js dev reads a 16 x 16 DFG LUT).

struct Frame { view_proj: mat4x4<f32> };
struct Object { model: mat4x4<f32> };
@group(0) @binding(0) var<uniform> frame: Frame;
@group(1) @binding(0) var<uniform> object: Object;

struct QuadOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@location(0) position: vec3<f32>, @location(2) uv: vec2<f32>) -> QuadOut {
    var out: QuadOut;
    let keep = frame.view_proj[3][3] * 0.0 + object.model[3][3] * 0.0;
    out.clip = vec4<f32>(position.xy, 0.5 + keep, 1.0);
    out.uv = vec2<f32>(uv.x, 1.0 - uv.y);
    return out;
}

// Uniforms, in SSRNodeShader's insertion order (SSRNode.as).
struct Uniforms {
    cameraProjectionMatrix: mat4x4<f32>,
    cameraProjectionMatrixInverse: mat4x4<f32>,
    resolution: vec2<f32>,
    cameraNear: f32,
    cameraFar: f32,
    maxDistance: f32,
    thickness: f32,
    intensity: f32,
    quality: f32,
    maxLuminance: f32,
    perspective: f32,
    binaryRefine: f32,
    reflectNonMetals: f32,
    metalnessChannel: f32,   // -1: no metalness texture (0)
    roughnessChannel: f32,   // -1: no roughness texture (0)
    f0Mode: f32,             // 0: tSpecular is F0; 1: tSpecular is the diffuse colour; 2: neither
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tColor: texture_2d<f32>;
@group(2) @binding(2) var tDepth: texture_depth_2d;
@group(2) @binding(3) var tNormal: texture_2d<f32>;
@group(2) @binding(4) var tMetalness: texture_2d<f32>;
@group(2) @binding(5) var tRoughness: texture_2d<f32>;
@group(2) @binding(6) var tSpecular: texture_2d<f32>;
@group(2) @binding(7) var s_tex: sampler;

// The texel of a texture of `size` at uv (v down), clamped to its edge.
fn texel_of(uv: vec2<f32>, size: vec2<u32>) -> vec2<i32> {
    let s = vec2<i32>(size);
    return clamp(vec2<i32>(floor(uv * vec2<f32>(size))), vec2<i32>(0), s - vec2<i32>(1));
}

fn sample_depth(uv: vec2<f32>) -> f32 {
    // projectionDepth: the pre-pass writes window depth (no logarithmic depth).
    return textureLoad(tDepth, texel_of(uv, textureDimensions(tDepth)), 0);
}

fn sample_normal(uv: vec2<f32>) -> vec3<f32> {
    return textureLoad(tNormal, texel_of(uv, textureDimensions(tNormal)), 0).rgb;
}

fn channel(c: vec4<f32>, ch: f32) -> f32 {
    let i = i32(ch);
    return select(select(select(c.x, c.y, i == 1), c.z, i == 2), c.w, i == 3);
}

// TSL getViewPosition (WebGPU coordinates).
fn getViewPosition(screenPosition: vec2<f32>, depth: f32, projectionMatrixInverse: mat4x4<f32>) -> vec3<f32> {
    let ndc = vec4<f32>(screenPosition.x * 2.0 - 1.0, (1.0 - screenPosition.y) * 2.0 - 1.0, depth, 1.0);
    let viewSpacePosition = projectionMatrixInverse * ndc;
    return viewSpacePosition.xyz / viewSpacePosition.w;
}

// TSL getScreenPositionAndDepth (WebGPU coordinates): uv (v down) and depth.
fn getScreenPositionAndDepth(viewPosition: vec3<f32>, projectionMatrix: mat4x4<f32>) -> vec3<f32> {
    let clip = projectionMatrix * vec4<f32>(viewPosition, 1.0);
    let ndc = clip.xyz / clip.w;
    return vec3<f32>(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5, ndc.z);
}

fn isBackgroundDepth(depth: f32) -> bool {
    return depth >= 1.0;
}

fn pointToLineDistance(point: vec3<f32>, linePointA: vec3<f32>, linePointB: vec3<f32>) -> f32 {
    // https://mathworld.wolfram.com/Point-LineDistance3-Dimensional.html
    return length(cross(point - linePointA, point - linePointB)) / length(linePointB - linePointA);
}

fn pointPlaneDistance(point: vec3<f32>, planePoint: vec3<f32>, planeNormal: vec3<f32>) -> f32 {
    // planeNormal is already normalized, so the denominator is 1.
    let d = -(planeNormal.x * planePoint.x + planeNormal.y * planePoint.y + planeNormal.z * planePoint.z);
    return planeNormal.x * point.x + planeNormal.y * point.y + planeNormal.z * point.z + d;
}

// three.wgsl's dfg_approx (three.js's DFGApprox) of roughness and dotNV.
fn DFGApprox(roughness: f32, dotNV: f32) -> vec2<f32> {
    let c0 = vec4<f32>(-1.0, -0.0275, -0.572, 0.022);
    let c1 = vec4<f32>(1.0, 0.0425, 1.04, -0.04);
    let r = roughness * c0 + c1;
    let a004 = min(r.x * r.x, exp2(-9.28 * dotNV)) * r.x + r.y;
    return vec2<f32>(-1.04, 1.04) * a004 + r.zw;
}

// Fdez-Agüera's multiple-scattering environment BRDF (three.js's
// EnvironmentBRDF_MultiScattering).
fn EnvironmentBRDF_MultiScattering(specularColor: vec3<f32>, specularF90: f32, dfg: vec2<f32>) -> vec3<f32> {
    let FssEss = specularColor * dfg.x + vec3<f32>(specularF90 * dfg.y);
    let Ess = dfg.x + dfg.y;
    let Ems = 1.0 - Ess;
    let Favg = specularColor + (vec3<f32>(1.0) - specularColor) * 0.047619;   // 1/21
    let Fms = FssEss * Favg / (vec3<f32>(1.0) - Ems * Favg);
    return FssEss + Fms * Ems;
}

// The ray, shared by the march's helpers.
var<private> viewPosition: vec3<f32>;
var<private> d1viewPosition: vec3<f32>;
var<private> viewReflectDir: vec3<f32>;
var<private> origin: vec3<f32>;
var<private> rayEnd: vec3<f32>;   // traceLinear's `end`
var<private> uvPixelStepX: vec2<f32>;

// View-space point on the ray at s (linear in uv and projected depth).
fn rayPointAt(s: f32) -> vec3<f32> {
    return getViewPosition(mix(origin.xy, rayEnd.xy, s), mix(origin.z, rayEnd.z, s), u.cameraProjectionMatrixInverse);
}

// SSRNode's acceptHit: the surface at uvS is within the thickness of the
// ray (widened to the step's length when refining from `lastS` >= 0) and
// faces it.
fn acceptHit(uvS: vec2<f32>, s: f32, raw: f32, lastS: f32) -> bool {
    let d = raw;
    let vP = getViewPosition(uvS, d, u.cameraProjectionMatrixInverse);
    let minThickness = (getViewPosition(uvS + uvPixelStepX, d, u.cameraProjectionMatrixInverse).x - vP.x) * 3.0;
    let away = pointToLineDistance(vP, viewPosition, d1viewPosition);
    let tk = max(minThickness, u.thickness);
    var tolerance = tk;
    if (lastS >= 0.0) {
        tolerance = max(tk, distance(rayPointAt(lastS), rayPointAt(s)));
    }
    return !isBackgroundDepth(d) && away <= tolerance && dot(viewReflectDir, sample_normal(uvS)) < 0.0;
}

fn refineHit(uvS: vec2<f32>) -> bool {
    return dot(viewReflectDir, sample_normal(uvS)) < 0.0;
}

fn luminance(rgb: vec3<f32>) -> f32 {
    return dot(rgb, vec3<f32>(0.2126, 0.7152, 0.0722));
}

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    let uvNode = in.uv;

    // reconstruct at the depth texel center
    let depthSize = vec2<f32>(textureDimensions(tDepth));
    let uvPos = (floor(uvNode * depthSize) + 0.5) / depthSize;

    let depth = sample_depth(uvPos);

    // Skip background pixels (cleared far-plane depth).
    if (isBackgroundDepth(depth)) {
        return vec4<f32>(0.0);
    }

    viewPosition = getViewPosition(uvPos, depth, u.cameraProjectionMatrixInverse);
    let viewNormal = sample_normal(uvNode);

    let perspective = u.perspective > 0.5;
    let viewIncidentDir = select(vec3<f32>(0.0, 0.0, -1.0), normalize(viewPosition), perspective);

    var metalness = 0.0;
    if (u.metalnessChannel >= 0.0) {
        metalness = channel(textureSampleLevel(tMetalness, s_tex, uvNode, 0.0), u.metalnessChannel);
    }
    if (u.reflectNonMetals < 0.5 && metalness <= 0.0) {
        return vec4<f32>(0.0);
    }

    var roughness = 0.0;
    if (u.roughnessChannel >= 0.0) {
        roughness = channel(textureSampleLevel(tRoughness, s_tex, uvNode, 0.0), u.roughnessChannel);
    }

    let V = normalize(-viewIncidentDir);

    // The base color only feeds the metalness F0 fallback.
    var albedo = vec3<f32>(1.0);
    if (u.f0Mode > 0.5 && u.f0Mode < 1.5) {
        albedo = textureSampleLevel(tSpecular, s_tex, uvPos, 0.0).rgb;
    }
    var f0 = mix(vec3<f32>(0.04), albedo, metalness);
    if (u.f0Mode < 0.5) {
        f0 = textureSampleLevel(tSpecular, s_tex, uvNode, 0.0).rgb;
    }
    let f90 = 1.0;

    viewReflectDir = normalize(reflect(viewIncidentDir, viewNormal));

    // directional specular albedo, the weight the material gives its environment radiance
    let dfg = DFGApprox(roughness, saturate(dot(viewNormal, V)));
    let finalSampleWeight = EnvironmentBRDF_MultiScattering(f0, f90, dfg);

    let maxReflectRayLen = u.maxDistance / max(dot(-viewIncidentDir, viewNormal), 1e-4);

    d1viewPosition = viewPosition + viewReflectDir * maxReflectRayLen;

    if (perspective && d1viewPosition.z > -u.cameraNear) {
        let t = (-u.cameraNear - viewPosition.z) / viewReflectDir.z;
        d1viewPosition = viewPosition + viewReflectDir * t;
    }

    // the ray in UV and projected depth, where it is linear, clipped to the screen so all steps land on visible texels

    origin = vec3<f32>(uvPos, depth);
    let rayEndFull = getScreenPositionAndDepth(d1viewPosition, u.cameraProjectionMatrix);
    let extent = rayEndFull.xy - uvPos;
    let exitT = vec2<f32>(
        select(uvPos.x, 1.0 - uvPos.x, extent.x >= 0.0),
        select(uvPos.y, 1.0 - uvPos.y, extent.y >= 0.0)
    ) / max(abs(extent), vec2<f32>(1e-9));
    rayEnd = mix(origin, rayEndFull, min(min(exitT.x, exitT.y), 1.0));

    // dominant-axis ray length in texels
    let pixels = abs((rayEnd.xy - uvPos) * u.resolution);

    // one step per texel of the ray, times quality
    let totalStep = max(i32(trunc(max(pixels.x, pixels.y) * saturate(u.quality))), 1);

    uvPixelStepX = vec2<f32>(1.0 / u.resolution.x, 0.0);

    // traceLinear: march toward d1 (s = (i + 1) / totalStep), looking for an
    // intersection with the depth buffer.
    let refine = u.binaryRefine > 0.5;
    let delta = rayEnd - origin;
    var hit = false;
    var hitUV = vec2<f32>(0.0);
    var hitDepth = 0.0;
    var hitS = 0.0;
    var hitPreviousS = 0.0;
    var hitPreviousInFront = false;
    var previousS = 0.0;
    var previousInFront = true;
    let steps = totalStep - 1;
    for (var i = 0; i < steps; i++) {
        let s = f32(i + 1) / f32(totalStep);
        let sampleUV = origin.xy + delta.xy * s;
        if (s > 1.0 || any(sampleUV < vec2<f32>(0.0)) || any(sampleUV > vec2<f32>(1.0))) {
            break;
        }
        let raw = sample_depth(sampleUV);
        let inFront = origin.z + delta.z * s < raw;
        let lastS = previousS;
        let lastInFront = previousInFront;
        previousS = s;
        previousInFront = inFront;
        if (!inFront && acceptHit(sampleUV, s, raw, select(-1.0, lastS, refine))) {
            hit = true;
            hitUV = sampleUV;
            hitDepth = raw;
            hitS = s;
            hitPreviousS = lastS;
            hitPreviousInFront = lastInFront;
            break;
        }
    }
    if (refine) {
        // bisect front-to-back crossings
        if (hit && hitPreviousInFront) {
            for (var k = 0; k < 8; k++) {
                let s = (hitPreviousS + hitS) * 0.5;
                let sampleUV = origin.xy + delta.xy * s;
                let raw = sample_depth(sampleUV);
                if (!(origin.z + delta.z * s < raw) && refineHit(sampleUV)) {
                    hitS = s;
                } else {
                    hitPreviousS = s;
                }
            }
            hitUV = origin.xy + delta.xy * hitS;
            hitDepth = sample_depth(hitUV);
        }
        // bisection can land on a depth discontinuity, so validate the refined hit
        if (hit) {
            hit = acceptHit(hitUV, hitS, hitDepth, -1.0);
        }
    }

    var output = vec4<f32>(0.0);
    if (hit) {
        // Shade the hit, reusing the depth fetched during the march (or refinement).
        let vP = getViewPosition(hitUV, hitDepth, u.cameraProjectionMatrixInverse);

        // the ratio² falloff re-grows past maxDistance, so over-range hits are dropped
        let distancePointPlane = pointPlaneDistance(vP, viewPosition, viewNormal);
        if (distancePointPlane <= u.maxDistance) {
            let reflectColor = textureSampleLevel(tColor, s_tex, hitUV, 0.0);
            var weightedColor = reflectColor.rgb * finalSampleWeight;
            // the mirror path fades hits out toward maxDistance
            let ratio = 1.0 - distancePointPlane / u.maxDistance;
            let fade = ratio * ratio;
            weightedColor = weightedColor * fade;
            // the fade exceeds 1 for a hit behind the plane of the surface
            output = vec4<f32>(weightedColor, min(fade, 1.0));
        }
    }

    let lum = max(luminance(output.rgb), 1e-4);
    output = vec4<f32>(output.rgb * min(u.maxLuminance / lum, 1.0), output.a);

    // scale the reflection color by the user-controlled intensity
    output = vec4<f32>(output.rgb * u.intensity, output.a);

    return max(output, vec4<f32>(0.0));
}
