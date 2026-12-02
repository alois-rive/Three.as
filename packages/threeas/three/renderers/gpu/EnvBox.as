// A material's envMapBox in its uniform block (internal): GPURenderer
// writes it with the material's other fields; three.wgsl's box_project
// reads it (ObjU's env_box, env_box_half, env_box_capture).

import { EnvMapBox } from "../../materials/EnvMapBox";
import { OBJ_ENV_BOX, OBJ_ENV_BOX_HALF, OBJ_ENV_BOX_CAPTURE } from "./Layout";

/// Writes `box` (or zeros, projection off) into the block `f` (its floats).
export function writeEnvMapBox(f: Float32Array, box: EnvMapBox?): void {
    let o = OBJ_ENV_BOX >> 2;
    if (box == null) {
        for (let k = 0; k < 12; k++) f[o + k] = 0;
        return;
    }
    const c = box.position, s = box.size;
    f[o] = <f32>c.x; f[o + 1] = <f32>c.y; f[o + 2] = <f32>c.z; f[o + 3] = 1;
    o = OBJ_ENV_BOX_HALF >> 2;
    f[o] = <f32>(Math.abs(s.x) * 0.5); f[o + 1] = <f32>(Math.abs(s.y) * 0.5); f[o + 2] = <f32>(Math.abs(s.z) * 0.5);
    f[o + 3] = 0;
    const cap = box.capturePosition;
    const p = cap != null ? cap : c;
    o = OBJ_ENV_BOX_CAPTURE >> 2;
    f[o] = <f32>p.x; f[o + 1] = <f32>p.y; f[o + 2] = <f32>p.z; f[o + 3] = 0;
}

/// Whether the block `f` turns box projection on (three.wgsl's v_env_box).
export function envBoxOn(f: Float32Array): bool {
    return f[(OBJ_ENV_BOX >> 2) + 3] > 0.5;
}
