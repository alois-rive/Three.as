// Baked shader variants (Rive-only, PLAN.md M18): tools/threeas_bake.sh
// specializes three/shaders/three.wgsl for the program keys a project
// draws (GPURenderer.programKey) and writes each into the project as
// threeas_baked/v_<h>.wgsl, <h> the FNV-1a hash of THREE_WGSL_HASH, "|" and
// the key. GPURenderer finds a key's variant by that name alone: no
// registry, and a variant baked from another three.wgsl is never found.
// tests/shader_variants_test.as and `tools/threeas_bake.sh --self-test`
// check the same hash vectors.

import { THREE_WGSL_HASH } from "./ShaderSourceHash";

/// The folder (and asset name prefix) of a project's baked variants.
export const BAKED_SHADER_PREFIX: string = "threeas_baked/v_";

const HEX_DIGITS: string = "0123456789abcdef";

/// The 64-bit FNV-1a hash of `s`, as 16 lowercase hex digits. Hashes the low
/// byte of each UTF-16 unit: the bytes of an ASCII string (program keys are).
export function fnv1a64(s: string): string {
    let h: u64 = 0xcbf29ce484222325;
    for (let i = 0; i < s.length; i++) {
        h ^= <u64>(s.charCodeAt(i) & 0xff);
        h *= 0x100000001b3;
    }
    let out = "";
    for (let k = 15; k >= 0; k--) out += HEX_DIGITS.charAt(<i32>((h >> <u64>(k * 4)) & 0xf));
    return out;
}

/// The shader asset name of `key`'s variant baked from the three.wgsl whose
/// hash is `sourceHash` (THREE_WGSL_HASH, the one this engine runs, by
/// default).
export function bakedShaderName(key: string, sourceHash: string = THREE_WGSL_HASH): string {
    return BAKED_SHADER_PREFIX + fnv1a64(sourceHash + "|" + key);
}

/// A draw's program key (GPURenderer.programKey), from what the shader's v_*
/// functions answer: the material block's share (`kind` ... `envBox`), the
/// frame's (`frameBits`: fog type in bits 0-1, 4 hemisphere light, 8
/// scene.environment, 16 linear output, 32 clustered lights), the light
/// types ("d", "p", "s", "r" each) and the entry points. Optional features
/// (clustered, box) are written only when on, so the keys of draws without
/// them keep the text (and the baked names) they had before the feature.
export function programKeyOf(kind: u32, present: u32, roles: u32, flags: u32, cutout: bool, flat: bool,
    ownEnv: bool, envBox: bool, frameBits: i32, lights: string, vs: string, fs: string): string {
    const fb = frameBits;
    return "kind=" + kind.toString() + ";present=" + present.toString() + ";roles=" + roles.toString()
        + ";flags=" + flags.toString() + ";cutout=" + (cutout ? "1" : "0") + ";flat=" + (flat ? "1" : "0")
        + ";env=" + (ownEnv ? "1" : "0") + ";scene=" + ((fb & 8) != 0 ? "1" : "0") + ";fog=" + (fb & 3).toString()
        + ";hemi=" + ((fb & 4) != 0 ? "1" : "0") + ";linear=" + ((fb & 16) != 0 ? "1" : "0")
        + ((fb & 32) != 0 ? ";clustered=1" : "")
        + (envBox ? ";box=1" : "")
        + ";lights=" + (lights.length > 0 ? lights : "-") + ";vs=" + vs + ";fs=" + fs;
}

const MRT_ENTRIES: StaticArray<string> = ["fs_mrt1", "fs_mrt2", "fs_mrt3", "fs_mrt4"];

/// A built-in material's fragment entry point: fs_mrt<n> while
/// renderer.setMRT writes `mrtCount` attachments (1 to 4; 0: no MRT), else
/// fs_main (fs_main_logdepth with a logarithmic depth buffer). A key's
/// `fs=` field; the MRT layout itself is a frame uniform, not a variant.
export function fragmentEntryOf(mrtCount: i32, logDepth: bool): string {
    if (mrtCount > 0) return unchecked(MRT_ENTRIES[min<i32>(4, mrtCount) - 1]);
    return logDepth ? "fs_main_logdepth" : "fs_main";
}
