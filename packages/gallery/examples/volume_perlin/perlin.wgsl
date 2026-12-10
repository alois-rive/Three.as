// VolumePerlin's isosurface ray-marcher (examples/volume_perlin/volume_perlin.as):
// three.js's webgl_volume_perlin vertex and fragment shaders in WGSL. The
// camera, brought into the box's model space, casts a ray through each
// pixel of the box's back faces; the first of `steps` samples of the 3D
// noise texture above `threshold` is the surface (bisected 4 times when
// `refine` is set), coloured by its normal (the density's gradient) and
// position.
// Bindings follow the engine's three/materials/ShaderMaterial.as.

struct Frame {
    view_proj: mat4x4<f32>,
};

struct Object {
    model: mat4x4<f32>,
};

// The material's uniforms in insertion order (three.js's): map (a texture,
// bound below), cameraPos, threshold, steps, refine (three.js's bool, as
// 0 or 1).
struct Uniforms {
    cameraPos: vec3<f32>,
    threshold: f32,
    steps: f32,
    refine: f32,
};

@group(0) @binding(0) var<uniform> frame: Frame;
@group(1) @binding(0) var<uniform> object: Object;
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var map: texture_3d<f32>;
@group(2) @binding(2) var s_map: sampler;

const REFINEMENT_STEPS: i32 = 4;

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

const epsilon: f32 = 0.0001;

fn normal(coord: vec3<f32>) -> vec3<f32> {
    if (coord.x < epsilon) { return vec3<f32>(1.0, 0.0, 0.0); }
    if (coord.y < epsilon) { return vec3<f32>(0.0, 1.0, 0.0); }
    if (coord.z < epsilon) { return vec3<f32>(0.0, 0.0, 1.0); }
    if (coord.x > 1.0 - epsilon) { return vec3<f32>(-1.0, 0.0, 0.0); }
    if (coord.y > 1.0 - epsilon) { return vec3<f32>(0.0, -1.0, 0.0); }
    if (coord.z > 1.0 - epsilon) { return vec3<f32>(0.0, 0.0, -1.0); }

    let step = 0.01;
    let x = sample1(coord + vec3<f32>(-step, 0.0, 0.0)) - sample1(coord + vec3<f32>(step, 0.0, 0.0));
    let y = sample1(coord + vec3<f32>(0.0, -step, 0.0)) - sample1(coord + vec3<f32>(0.0, step, 0.0));
    let z = sample1(coord + vec3<f32>(0.0, 0.0, -step)) - sample1(coord + vec3<f32>(0.0, 0.0, step));

    return normalize(vec3<f32>(x, y, z));
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {

    let rayDir = normalize(in.vDirection);
    var bounds = hitBox(in.vOrigin, rayDir);

    if (bounds.x > bounds.y) { discard; }

    bounds.x = max(bounds.x, 0.0);

    let stepSize = (bounds.y - bounds.x) / u.steps;

    // GLSL's unset `out` colour, read as 0.
    var color = vec4<f32>(0.0);

    for (var i = 0.0; i < u.steps; i += 1.0) {

        let t = bounds.x + i * stepSize;
        var p = in.vOrigin + t * rayDir;
        let d = sample1(p + 0.5);

        if (d > u.threshold) {

            if (u.refine != 0.0) {

                // The surface lies between the previous ray parameter i.e. (t - stepSize)
                // and the current ray parameter (t). Bisect that interval to localize
                // the crossing precisely.

                var t0 = max(t - stepSize, bounds.x);
                var t1 = t;

                for (var j = 0; j < REFINEMENT_STEPS; j++) {

                    let tm = (t0 + t1) * 0.5;
                    let dm = sample1(in.vOrigin + tm * rayDir + 0.5);

                    let isGreater = dm > u.threshold;
                    t1 = select(t1, tm, isGreater);
                    t0 = select(tm, t0, isGreater);

                }

                p = in.vOrigin + t1 * rayDir;

            }

            color = vec4<f32>(normal(p + 0.5) * 0.5 + (p * 1.5 + 0.25), 1.0);
            break;

        }

    }

    if (color.a == 0.0) { discard; }

    return color;
}
