// Which instances of an InstancedMesh a view sees, for its
// perObjectFrustumCulled (not in three.js, where only BatchedMesh has it):
// the renderer draws runs of consecutive instances, for the main view and
// for each shadow map layer.

import { Frustum } from "../../math/Frustum";
import { InstancedMesh } from "../../objects/InstancedMesh";

/// The most runs a mesh is split into for one view: each is a draw.
export const MAX_RUNS: i32 = 6;
/// Runs with no more triangles than this between them are joined: a draw
/// costs more than those.
export const RUN_GAP_TRIANGLES: i32 = 800;

const _planes: StaticArray<f64> = new StaticArray<f64>(24);

/// Appends to `runs` the first instance and the count of every run of
/// `im`'s instances that `frustum` sees; returns how many runs (0: it sees
/// none). `triangles` is the geometry's. Instances scaled to nothing are
/// not seen.
export function instanceRuns(im: InstancedMesh, frustum: Frustum, triangles: i32, runs: Array<i32>): i32 {
    const from = runs.length;
    // The planes before matrixWorld, still measuring world distances.
    const e = im.matrixWorld.elements;
    const p = _planes;
    for (let k = 0; k < 6; k++) {
        const plane = frustum.planes[k];
        const n = plane.normal;
        unchecked(p[k * 4] = n.x * e[0] + n.y * e[1] + n.z * e[2]);
        unchecked(p[k * 4 + 1] = n.x * e[4] + n.y * e[5] + n.z * e[6]);
        unchecked(p[k * 4 + 2] = n.x * e[8] + n.y * e[9] + n.z * e[10]);
        unchecked(p[k * 4 + 3] = n.x * e[12] + n.y * e[13] + n.z * e[14] + plane.constant);
    }
    const scale = im.matrixWorld.getMaxScaleOnAxis();
    const margin = im.instanceCullMargin;
    const spheres = im.instanceSpheres();
    const count = im.count;
    let gap = RUN_GAP_TRIANGLES / max<i32>(1, triangles);
    let end = -1;
    for (let i = 0; i < count; i++) {
        const r0 = <f64>unchecked(spheres[i * 4 + 3]);
        if (r0 < 0) continue;
        const x = <f64>unchecked(spheres[i * 4]), y = <f64>unchecked(spheres[i * 4 + 1]), z = <f64>unchecked(spheres[i * 4 + 2]);
        const r = -(r0 * scale + margin);
        let seen = true;
        for (let k = 0; k < 24 && seen; k += 4) {
            seen = unchecked(p[k]) * x + unchecked(p[k + 1]) * y + unchecked(p[k + 2]) * z + unchecked(p[k + 3]) >= r;
        }
        if (!seen) continue;
        const last = runs.length - 1;
        if (end >= 0 && i - end <= gap) runs[last] = i + 1 - runs[last - 1];
        else { runs.push(i); runs.push(1); }
        end = i + 1;
    }
    // Too many draws: join across wider gaps.
    while ((runs.length - from) / 2 > MAX_RUNS) {
        gap = gap * 2 + 1;
        let to = from;
        for (let i = from + 2; i < runs.length; i += 2) {
            if (runs[i] - (runs[to] + runs[to + 1]) <= gap) runs[to + 1] = runs[i] + runs[i + 1] - runs[to];
            else { to += 2; runs[to] = runs[i]; runs[to + 1] = runs[i + 1]; }
        }
        runs.length = to + 2;
    }
    return (runs.length - from) / 2;
}
