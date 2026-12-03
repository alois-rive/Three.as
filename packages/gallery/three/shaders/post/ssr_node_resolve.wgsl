// SSRNode's getTextureNode (Rive-only stage): three.js samples its blurred
// reflections' mip chain at lod = roughness² x mips (trilinear, mips 4);
// here the levels are separate targets (level 0 the raw reflections, 1-4
// the box blurs), so this draw blends the two levels around the lod, each
// read bilinearly, which is what a LinearMipmapLinear lookup computes, and
// writes the result at full resolution. Roughness is read at the pixel, as
// TSL samples the roughness node at the consumer's uv.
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
    mips: f32,
    roughnessChannel: f32,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tLevel0: texture_2d<f32>;
@group(2) @binding(2) var tLevel1: texture_2d<f32>;
@group(2) @binding(3) var tLevel2: texture_2d<f32>;
@group(2) @binding(4) var tLevel3: texture_2d<f32>;
@group(2) @binding(5) var tLevel4: texture_2d<f32>;
@group(2) @binding(6) var tRoughness: texture_2d<f32>;
@group(2) @binding(7) var s_tex: sampler;

fn level(i: i32, uv: vec2<f32>) -> vec4<f32> {
    switch i {
        case 0: { return textureSampleLevel(tLevel0, s_tex, uv, 0.0); }
        case 1: { return textureSampleLevel(tLevel1, s_tex, uv, 0.0); }
        case 2: { return textureSampleLevel(tLevel2, s_tex, uv, 0.0); }
        case 3: { return textureSampleLevel(tLevel3, s_tex, uv, 0.0); }
        default: { return textureSampleLevel(tLevel4, s_tex, uv, 0.0); }
    }
}

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    let c = textureSampleLevel(tRoughness, s_tex, in.uv, 0.0);
    let ch = i32(u.roughnessChannel);
    let r = select(select(select(c.x, c.y, ch == 1), c.z, ch == 2), c.w, ch == 3);
    let mips = u.mips;
    let lod = clamp(r * r * mips, 0.0, mips);
    let i0 = i32(floor(lod));
    let i1 = min(i0 + 1, i32(mips));
    let t = lod - f32(i0);
    return mix(level(i0, in.uv), level(i1, in.uv), t);
}
