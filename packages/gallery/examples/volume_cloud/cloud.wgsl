// VolumeCloud's ray-marcher (examples/volume_cloud/volume_cloud.as): three.js's
// webgl_volume_cloud vertex and fragment shaders in WGSL. The camera,
// brought into the box's model space, casts a ray through each pixel of
// the box's back faces; along it, `steps` samples of the 3D density
// texture (jittered per pixel and frame) are thresholded, shaded by the
// density's slope and composited front to back.
// Bindings follow the engine's three/materials/ShaderMaterial.as.

struct Frame {
    view_proj: mat4x4<f32>,
};

struct Object {
    model: mat4x4<f32>,
};

// The material's uniforms in insertion order (three.js's): base, map (a
// texture, bound below), cameraPos, threshold, opacity, range, steps, frame.
struct Uniforms {
    base: vec3<f32>,
    cameraPos: vec3<f32>,
    threshold: f32,
    opacity: f32,
    range: f32,
    steps: f32,
    frame: f32,
};

@group(0) @binding(0) var<uniform> frame: Frame;
@group(1) @binding(0) var<uniform> object: Object;
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var map: texture_3d<f32>;
@group(2) @binding(2) var s_map: sampler;

struct VsOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) vOrigin: vec3<f32>,
    @location(1) vDirection: vec3<f32>,
};

// GLSL's inverse() of an affine model matrix (WGSL has none).
fn inverse_affine(m: mat4x4<f32>) -> mat4x4<f32> {
    let a = m[0].xyz;
    let b = m[1].xyz;
    let c = m[2].xyz;
    let r0 = cross(b, c);
    let r1 = cross(c, a);
    let r2 = cross(a, b);
    let inv_det = 1.0 / dot(a, r0);
    // The rows of the inverse 3x3 are r0, r1, r2 / det.
    let i0 = r0 * inv_det;
    let i1 = r1 * inv_det;
    let i2 = r2 * inv_det;
    let t = m[3].xyz;
    let it = -vec3<f32>(dot(i0, t), dot(i1, t), dot(i2, t));
    return mat4x4<f32>(
        vec4<f32>(i0.x, i1.x, i2.x, 0.0),
        vec4<f32>(i0.y, i1.y, i2.y, 0.0),
        vec4<f32>(i0.z, i1.z, i2.z, 0.0),
        vec4<f32>(it, 1.0));
}

@vertex
fn vs_main(@location(0) position: vec3<f32>) -> VsOut {
    var out: VsOut;
    let mvPosition = object.model * vec4<f32>(position, 1.0);

    out.vOrigin = (inverse_affine(object.model) * vec4<f32>(u.cameraPos, 1.0)).xyz;
    out.vDirection = position - out.vOrigin;

    out.clip = frame.view_proj * mvPosition;
    return out;
}

fn wang_hash(seed_in: u32) -> u32 {
    var seed = seed_in;
    seed = (seed ^ 61u) ^ (seed >> 16u);
    seed *= 9u;
    seed = seed ^ (seed >> 4u);
    seed *= 0x27d4eb2du;
    seed = seed ^ (seed >> 15u);
    return seed;
}

fn randomFloat(seed: u32) -> f32 {
    return f32(wang_hash(seed)) / 4294967296.0;
}

fn hitBox(orig: vec3<f32>, dir: vec3<f32>) -> vec2<f32> {
    let box_min = vec3<f32>(-0.5);
    let box_max = vec3<f32>(0.5);
    let inv_dir = 1.0 / dir;
    let tmin_tmp = (box_min - orig) * inv_dir;
    let tmax_tmp = (box_max - orig) * inv_dir;
    let tmin = min(tmin_tmp, tmax_tmp);
    let tmax = max(tmin_tmp, tmax_tmp);
    let t0 = max(tmin.x, max(tmin.y, tmin.z));
    let t1 = min(tmax.x, min(tmax.y, tmax.z));
    return vec2<f32>(t0, t1);
}

// Level 0 explicitly: the loop below is not uniform control flow.
fn sample1(p: vec3<f32>) -> f32 {
    return textureSampleLevel(map, s_map, p, 0.0).r;
}

fn shading(coord: vec3<f32>) -> f32 {
    let step = 0.01;
    return sample1(coord + vec3<f32>(-step)) - sample1(coord + vec3<f32>(step));
}

fn linearToSRGB(value: vec4<f32>) -> vec4<f32> {
    return vec4<f32>(select(pow(value.rgb, vec3<f32>(0.41666)) * 1.055 - vec3<f32>(0.055), value.rgb * 12.92,
        value.rgb <= vec3<f32>(0.0031308)), value.a);
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let rayDir = normalize(in.vDirection);
    var bounds = hitBox(in.vOrigin, rayDir);

    if (bounds.x > bounds.y) { discard; }

    bounds.x = max(bounds.x, 0.0);

    let stepSize = (bounds.y - bounds.x) / u.steps;

    // Jitter

    // Nice little seed from
    // https://blog.demofox.org/2020/05/25/casual-shadertoy-path-tracing-1-basic-camera-diffuse-emissive/
    let seed = u32(in.clip.x) * 1973u + u32(in.clip.y) * 9277u + u32(u.frame) * 26699u;
    let size = vec3<f32>(textureDimensions(map, 0));
    let randNum = randomFloat(seed) * 2.0 - 1.0;
    var p = in.vOrigin + bounds.x * rayDir;
    p += rayDir * randNum * (1.0 / size);

    //

    var ac = vec4<f32>(u.base, 0.0);

    for (var i = 0.0; i < u.steps; i += 1.0) {

        let t = bounds.x + i * stepSize;

        var d = sample1(p + 0.5);

        d = smoothstep(u.threshold - u.range, u.threshold + u.range, d) * u.opacity;

        let col = shading(p + 0.5) * 3.0 + ((p.x + p.y) * 0.25) + 0.2;

        ac = vec4<f32>(ac.rgb + (1.0 - ac.a) * d * col, ac.a);

        ac.a += (1.0 - ac.a) * d;

        if (ac.a >= 0.95) { break; }

        p += rayDir * stepSize;

    }

    let color = linearToSRGB(ac);

    if (color.a == 0.0) { discard; }

    // three.js blends this with SRC_ALPHA / ONE_MINUS_SRC_ALPHA; the
    // renderer's blending takes premultiplied colour.
    return vec4<f32>(color.rgb * color.a, color.a);
}
