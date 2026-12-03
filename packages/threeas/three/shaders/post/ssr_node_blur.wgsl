// three.js's boxBlur (examples/jsm/tsl/display/boxBlur.js) as SSRNode's
// blur material uses it: (2 size + 1)² taps of the raw reflections, spaced
// `separation` texels of that texture apart (SSRNode's _blurSpread, the
// level being made), straight (not premultiplied) average. Each level of
// SSRNode's blur chain is one draw of this into a target of that level's
// size (three.js renders into the mips of one texture). `size` (the
// blurQuality) is a uniform loop bound (three.js unrolls it).
// Post shader contract: see copy.wgsl (in.uv has v down).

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
    size: f32,
    separation: f32,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tDiffuse: texture_2d<f32>;
@group(2) @binding(2) var s_tex: sampler;

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    let size = i32(u.size);
    let sep = max(u.separation, 1.0);
    let pixelStep = vec2<f32>(1.0) / vec2<f32>(textureDimensions(tDiffuse));
    var result = vec4<f32>(0.0);
    var count = 0.0;
    for (var i = -size; i <= size; i++) {
        for (var j = -size; j <= size; j++) {
            let uvs = in.uv + vec2<f32>(f32(i), f32(j)) * pixelStep * sep;
            result += textureSampleLevel(tDiffuse, s_tex, uvs, 0.0);
            count += 1.0;
        }
    }
    return result / count;
}
