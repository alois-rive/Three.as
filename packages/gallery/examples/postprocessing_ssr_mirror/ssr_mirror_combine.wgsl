// PostprocessingSsrMirror's output (three.js's example's TSL graph):
// mode 0 the beauty plus the reflections, `beauty.rgb + mix(raw.rgb,
// blurred.rgb, blur)`; 1 the raw reflections ("SSR"); 2 the blurred ones
// ("SSR DN"); 3 the coverage (raw alpha, shown without colour transform,
// as three.js's outputColorTransform false). Modes 0-2 write linear colour
// for an OutputPass; mode 3 goes to the screen as is.
// Post shader contract: see the engine's three/shaders/post/copy.wgsl.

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
    mode: f32,
    blur: f32,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tBeauty: texture_2d<f32>;
@group(2) @binding(2) var tRaw: texture_2d<f32>;
@group(2) @binding(3) var tBlurred: texture_2d<f32>;
@group(2) @binding(4) var s_tex: sampler;

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    let raw = textureSample(tRaw, s_tex, in.uv);
    let blurred = textureSample(tBlurred, s_tex, in.uv);
    let beauty = textureSample(tBeauty, s_tex, in.uv);
    let mode = i32(u.mode + 0.5);
    if (mode == 1) {
        return vec4<f32>(raw.rgb, 1.0);
    }
    if (mode == 2) {
        return vec4<f32>(blurred.rgb, 1.0);
    }
    if (mode == 3) {
        return vec4<f32>(raw.aaa, 1.0);
    }
    return vec4<f32>(mix(raw.rgb, blurred.rgb, u.blur) + beauty.rgb, 1.0);
}
