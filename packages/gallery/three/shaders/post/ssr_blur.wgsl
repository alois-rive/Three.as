// three.js SSRBlurShader (examples/jsm/shaders/SSRShader.js, r170), for
// SSRPass: a five-tap cross blur of the reflections weighted by their
// alpha. Where no tap has any alpha the colour is 0 (three.js divides by
// zero: NaN in this pass's half float target). Post shader contract: see
// copy.wgsl (in.uv has v down; the taps are symmetric).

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

struct Uniforms {
    resolution: vec2<f32>,
    opacity: f32,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tDiffuse: texture_2d<f32>;
@group(2) @binding(2) var s_tex: sampler;

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    //reverse engineering from PhotoShop blur filter, then change coefficient

    let texelSize = 1.0 / u.resolution;

    let c = textureSampleLevel(tDiffuse, s_tex, in.uv, 0.0);
    let cl = textureSampleLevel(tDiffuse, s_tex, in.uv + vec2<f32>(-1.0, 0.0) * texelSize, 0.0);
    let cr = textureSampleLevel(tDiffuse, s_tex, in.uv + vec2<f32>(1.0, 0.0) * texelSize, 0.0);
    // three.js's (0, -1) and (0, 1) offsets, in v-down coordinates.
    let cb = textureSampleLevel(tDiffuse, s_tex, in.uv + vec2<f32>(0.0, 1.0) * texelSize, 0.0);
    let ct = textureSampleLevel(tDiffuse, s_tex, in.uv + vec2<f32>(0.0, -1.0) * texelSize, 0.0);

    let coeCenter = 0.2;
    let coeSide = 0.2;
    let a = c.a * coeCenter + cl.a * coeSide + cr.a * coeSide + cb.a * coeSide + ct.a * coeSide;
    let sum = c.rgb * c.a * coeCenter + cl.rgb * cl.a * coeSide + cr.rgb * cr.a * coeSide
        + cb.rgb * cb.a * coeSide + ct.rgb * ct.a * coeSide;
    let rgb = select(vec3<f32>(0.0), sum / a, a > 0.0);
    return vec4<f32>(rgb, a);
}
