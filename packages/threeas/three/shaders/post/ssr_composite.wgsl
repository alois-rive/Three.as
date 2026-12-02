// SSRPass's composite (Rive-only): three.js draws the reflections over the
// beauty with a CopyShader blended SrcAlpha / OneMinusSrcAlpha. The
// reflection targets hold straight (not premultiplied) colour and the
// composer's buffers premultiplied colour, so this does that blend in one
// draw: rgb = base * (1 - a) + ssr.rgb * a, as three.js, and alpha
// a + base.a * (1 - a) (premultiplied "over"; three.js's SrcAlpha alpha
// factor gives a * a + base.a * (1 - a)). `base` 0 leaves the base out: the
// reflections alone, premultiplied. Post shader contract: see copy.wgsl.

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

struct Uniforms { base: f32 };
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tDiffuse: texture_2d<f32>;
@group(2) @binding(2) var tSSR: texture_2d<f32>;
@group(2) @binding(3) var s_tex: sampler;

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    let base = textureSample(tDiffuse, s_tex, in.uv) * u.base;
    let ssr = textureSample(tSSR, s_tex, in.uv);
    let a = ssr.a;
    return vec4<f32>(base.rgb * (1.0 - a) + ssr.rgb * a, a + base.a * (1.0 - a));
}
