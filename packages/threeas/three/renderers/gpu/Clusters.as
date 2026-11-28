// ClusteredLighting's CPU half (three.js's ClusteredLightsNode:
// _updateLightsTexture, _getBoundingSphereCenter / Radius, the depth
// slices' light ranges): the clustered lights in view-depth order, their
// bounds and shading data as floats for the input texture, each depth
// slice's range of lights, and the grid's size. GPURenderer uploads them and
// builds the clusters' light lists in a fragment pass
// (three/shaders/three_clusters.wgsl), which also copies the shading words
// after the lists in the cluster texture three.wgsl reads.
//
// Cluster texture words (rgba8 texels, r the lowest byte): first each
// cluster's list (`words` words: three 10-bit light indices a word, 1-based,
// 0 ends the list), then CLUSTER_LIGHT_WORDS a light. Clusters are numbered
// x + y * nx + z * nx * ny, tile (0, 0) at the viewport's top left.

import { Light } from "../../lights/Light";
import { PointLight } from "../../lights/PointLight";
import { SpotLight } from "../../lights/SpotLight";
import { PerspectiveCamera } from "../../cameras/PerspectiveCamera";
import { Vector3 } from "../../math/Vector3";

/// Light indices a list word holds (10 bits each).
export const CLUSTER_SLOTS_PER_WORD: i32 = 3;
/// Clustered lights at most (10-bit indices, 0 ends a list).
export const MAX_CLUSTERED_LIGHTS: i32 = 1023;
export const MAX_CLUSTER_Z_SLICES: i32 = 128;
/// A light's shading words: world position, distance; colour x intensity,
/// decay; spot direction x scale, cos(cone) x scale (three.js's rows).
export const CLUSTER_LIGHT_WORDS: i32 = 12;
/// A light's bounds words: view-space centre, radius (-1: unbounded).
export const CLUSTER_BOUND_WORDS: i32 = 4;
/// The input texture (rgba32float, four floats a texel): each light's
/// bounds (a texel), then each light's shading (three texels).
export const CLUSTER_INPUT_WIDTH: i32 = 1024;
export const CLUSTER_INPUT_ROWS: i32 = (MAX_CLUSTERED_LIGHTS * (CLUSTER_BOUND_WORDS + CLUSTER_LIGHT_WORDS)
    + CLUSTER_INPUT_WIDTH * 4 - 1) / (CLUSTER_INPUT_WIDTH * 4);
/// The cluster texture's width (narrower when the device's textures are).
export const CLUSTER_TEXTURE_WIDTH: i32 = 2048;
/// three_clusters.wgsl's BuildU: five vec4 headers, then the slices'
/// (first, end) light ranges, two slices a vec4.
export const CLUSTER_BUILD_BYTES: i32 = 80 + (MAX_CLUSTER_Z_SLICES / 2) * 16;

/// Values cached per light in ClusterGrid.update.
const CACHED: i32 = 10;

const _dir = new Vector3();
const _target = new Vector3();

/// Whether ClusteredLighting clusters `light` (three.js's
/// _isClusteredLight): point and spot lights that cast no shadow.
export function isClusteredLight(light: Light): bool {
    if (light.castShadow) return false;
    return light instanceof PointLight || light instanceof SpotLight;
}

export class ClusterGrid {
    maxLights: i32 = 1023;
    tileSize: i32 = 32;
    zSlices: i32 = 24;
    maxLightsPerCluster: i32 = 64;
    /// List words a cluster (maxLightsPerCluster / 3, rounded up).
    words: i32 = 22;
    nx: i32 = 0;
    ny: i32 = 0;
    /// The viewport, in pixels.
    width: i32 = 0;
    height: i32 = 0;
    /// The cluster texture's size, and where its light words start.
    textureWidth: i32 = 0;
    textureHeight: i32 = 0;
    listWords: i32 = 0;
    /// The lights to cluster (the renderer's, this render), and how many
    /// are (at most maxLights).
    lights: Array<Light> = [];
    count: i32 = 0;
    near: f64 = 0;
    far: f64 = 0;
    invFocalX: f64 = 1;
    invFocalY: f64 = 1;
    /// The input texture's floats: bounds (CLUSTER_BOUND_WORDS a light),
    /// then shading (CLUSTER_LIGHT_WORDS a light), both in view-depth order.
    input: Float32Array = new Float32Array(CLUSTER_INPUT_WIDTH * 4 * CLUSTER_INPUT_ROWS);
    /// Each depth slice's lights: [first, end) in view-depth order.
    zRanges: Int32Array = new Int32Array(MAX_CLUSTER_Z_SLICES * 2);
    private viewZ: Float64Array = new Float64Array(MAX_CLUSTERED_LIGHTS);
    private order: Int32Array = new Int32Array(MAX_CLUSTERED_LIGHTS);
    private scratch: Int32Array = new Int32Array(MAX_CLUSTERED_LIGHTS);
    // Per light (scene order): world position, spot direction, view-space
    // bounding centre, radius.
    private cached: Float64Array = new Float64Array(MAX_CLUSTERED_LIGHTS * CACHED);

    /// Takes ClusteredLighting's settings, clamped to what the textures hold.
    configure(maxLights: i32, tileSize: i32, zSlices: i32, maxLightsPerCluster: i32): void {
        this.maxLights = max(0, min(maxLights, MAX_CLUSTERED_LIGHTS));
        this.tileSize = max(1, tileSize);
        this.zSlices = max(1, min(zSlices, MAX_CLUSTER_Z_SLICES));
        this.maxLightsPerCluster = max(1, maxLightsPerCluster);
        this.words = (this.maxLightsPerCluster + CLUSTER_SLOTS_PER_WORD - 1) / CLUSTER_SLOTS_PER_WORD;
    }

    /// Fits the grid to a `width` x `height` pixel viewport (tiles of
    /// tileSize, the last row and column partial). False when the cluster
    /// texture would not fit `maxSize`.
    fit(width: i32, height: i32, maxSize: i32): bool {
        const tile = this.tileSize;
        this.width = max(1, width);
        this.height = max(1, height);
        this.nx = (this.width + tile - 1) / tile;
        this.ny = (this.height + tile - 1) / tile;
        const lists = <i64>this.nx * <i64>this.ny * <i64>this.zSlices * <i64>this.words;
        const total = lists + <i64>this.maxLights * <i64>CLUSTER_LIGHT_WORDS;
        const w = <i64>min(CLUSTER_TEXTURE_WIDTH, maxSize);
        const h = (total + w - 1) / w;
        if (h > <i64>maxSize) return false;
        this.listWords = <i32>lists;
        this.textureWidth = <i32>w;
        this.textureHeight = max(1, <i32>h);
        return true;
    }

    /// The lights' words for `camera`: their order by view depth, bounds
    /// and shading, and the slices' ranges. Reads world matrices as they
    /// are (the renderer updated them; three.js's setFromMatrixPosition).
    update(camera: PerspectiveCamera): void {
        const count = min(this.lights.length, this.maxLights);
        this.count = count;
        this.near = camera.near;
        this.far = camera.far;
        const p = camera.projectionMatrix.elements;
        this.invFocalX = p[0] != 0 ? 1 / p[0] : 1;
        this.invFocalY = p[5] != 0 ? 1 / p[5] : 1;
        const v = camera.matrixWorldInverse.elements;
        const v0 = <f64>v[0], v1 = <f64>v[1], v2 = <f64>v[2], v4 = <f64>v[4], v5 = <f64>v[5], v6 = <f64>v[6];
        const v8 = <f64>v[8], v9 = <f64>v[9], v10 = <f64>v[10];
        const v12 = <f64>v[12], v13 = <f64>v[13], v14 = <f64>v[14];
        const viewZ = this.viewZ;
        const order = this.order;
        const cached = this.cached;
        // Each light once: world position, spot direction (from its target
        // to it), view-space bounding sphere.
        for (let i = 0; i < count; i++) {
            const light = this.lights[i];
            const m = light.matrixWorld.elements;
            const px = <f64>m[12], py = <f64>m[13], pz = <f64>m[14];
            let dx: f64 = 0, dy: f64 = 0, dz: f64 = 0;
            let cx: f64 = px, cy: f64 = py, cz: f64 = pz;
            let radius: f64 = -1;
            if (light instanceof SpotLight) {
                const s = light as SpotLight;
                const t = s.target.matrixWorld.elements;
                dx = px - <f64>t[12]; dy = py - <f64>t[13]; dz = pz - <f64>t[14];
                const len = Math.sqrt(dx * dx + dy * dy + dz * dz);
                if (len > 0) { dx /= len; dy /= len; dz /= len; }
                if (s.distance > 0) {
                    // The smallest sphere around the cone (three.js's
                    // _getBoundingSphereCenter / Radius).
                    const angle = Math.min(s.angle, Math.PI / 2);
                    const wide = angle > Math.PI / 4;
                    const offset = wide ? s.distance * Math.cos(angle) : s.distance / (2 * Math.cos(angle));
                    radius = wide ? s.distance * Math.sin(angle) : s.distance / (2 * Math.cos(angle));
                    cx -= dx * offset; cy -= dy * offset; cz -= dz * offset;
                }
            } else {
                const d = (light as PointLight).distance;
                if (d > 0) radius = d;
            }
            const c = i * CACHED;
            unchecked(cached[c] = px); unchecked(cached[c + 1] = py); unchecked(cached[c + 2] = pz);
            unchecked(cached[c + 3] = dx); unchecked(cached[c + 4] = dy); unchecked(cached[c + 5] = dz);
            unchecked(cached[c + 6] = v0 * cx + v4 * cy + v8 * cz + v12);
            unchecked(cached[c + 7] = v1 * cx + v5 * cy + v9 * cz + v13);
            const vz = v2 * cx + v6 * cy + v10 * cz + v14;
            unchecked(cached[c + 8] = vz);
            unchecked(cached[c + 9] = radius);
            unchecked(viewZ[i] = vz);
            unchecked(order[i] = i);
        }
        // By view depth (three.js: viewZ ascending, the farthest first).
        sortByKey(order, this.scratch, viewZ, count);

        const f = this.input;
        const shading = count * CLUSTER_BOUND_WORDS;
        for (let i = 0; i < count; i++) {
            const index = unchecked(order[i]);
            const light = this.lights[index];
            const c = index * CACHED;
            const b = i * CLUSTER_BOUND_WORDS;
            f[b] = <f32>unchecked(cached[c + 6]); f[b + 1] = <f32>unchecked(cached[c + 7]);
            f[b + 2] = <f32>unchecked(cached[c + 8]); f[b + 3] = <f32>unchecked(cached[c + 9]);

            const s = shading + i * CLUSTER_LIGHT_WORDS;
            const k = light.intensity;
            const spot = light instanceof SpotLight;
            f[s] = <f32>unchecked(cached[c]); f[s + 1] = <f32>unchecked(cached[c + 1]); f[s + 2] = <f32>unchecked(cached[c + 2]);
            f[s + 3] = <f32>(spot ? (light as SpotLight).distance : (light as PointLight).distance);
            f[s + 4] = <f32>(light.color.r * k); f[s + 5] = <f32>(light.color.g * k); f[s + 6] = <f32>(light.color.b * k);
            f[s + 7] = <f32>(spot ? (light as SpotLight).decay : (light as PointLight).decay);
            if (spot) {
                // smoothstep(coneCos, penumbraCos, dot(L, direction)) as
                // smoothstep(0, 1, dot(L, direction x scale) - coneCos x
                // scale), scale = 1 / (penumbraCos - coneCos).
                const sl = light as SpotLight;
                const coneCos = Math.cos(sl.angle);
                const penumbraCos = Math.cos(sl.angle * (1 - sl.penumbra));
                const scale = 1 / Math.max(penumbraCos - coneCos, 1e-4);
                f[s + 8] = <f32>(unchecked(cached[c + 3]) * scale);
                f[s + 9] = <f32>(unchecked(cached[c + 4]) * scale);
                f[s + 10] = <f32>(unchecked(cached[c + 5]) * scale);
                f[s + 11] = <f32>(coneCos * scale);
            } else {
                f[s + 8] = 0; f[s + 9] = 0; f[s + 10] = 0; f[s + 11] = -1;
            }
        }

        // Each slice's lights: those whose depth range meets it (three.js:
        // the first and last such light in depth order). The slices' bounds
        // shrink in depth order, as the lights do: one pass over the lights,
        // each marking the slices it meets.
        const near = this.near, far = this.far;
        const nz = this.zSlices;
        const ranges = this.zRanges;
        for (let z = 0; z < nz; z++) {
            unchecked(ranges[z * 2] = count);
            unchecked(ranges[z * 2 + 1] = 0);
        }
        const logRatio = Math.log(far / near);
        for (let i = 0; i < count; i++) {
            const b = i * CLUSTER_BOUND_WORDS;
            const vz = <f64>f[b + 2];
            const r = <f64>f[b + 3];
            const radius = r >= 0 ? r : far;
            // Depths (positive) the sphere spans, and the slices they fall in
            // (slice z spans near (far / near)^(z / nz) to ^((z + 1) / nz)).
            const d0 = -vz - radius, d1 = -vz + radius;
            if (d1 < near || d0 > far) continue;
            let z0 = d0 <= near ? 0 : <i32>Math.floor(Math.log(d0 / near) / logRatio * <f64>nz);
            let z1 = d1 >= far ? nz - 1 : <i32>Math.floor(Math.log(d1 / near) / logRatio * <f64>nz);
            z0 = max(0, min(z0, nz - 1));
            z1 = max(0, min(z1, nz - 1));
            for (let z = z0; z <= z1; z++) {
                if (i < unchecked(ranges[z * 2])) unchecked(ranges[z * 2] = i);
                if (i + 1 > unchecked(ranges[z * 2 + 1])) unchecked(ranges[z * 2 + 1] = i + 1);
            }
        }
        for (let z = 0; z < nz; z++) {
            if (unchecked(ranges[z * 2]) >= count) { unchecked(ranges[z * 2] = 0); unchecked(ranges[z * 2 + 1] = 0); }
        }
    }

    /// Input texture rows holding floats this render.
    inputRows(): i32 {
        const floats = this.count * (CLUSTER_BOUND_WORDS + CLUSTER_LIGHT_WORDS);
        return max(1, (floats + CLUSTER_INPUT_WIDTH * 4 - 1) / (CLUSTER_INPUT_WIDTH * 4));
    }

    /// The build pass's uniforms (three_clusters.wgsl's BuildU) into `u`
    /// (u32 view) and `f` (f32 view) of one CLUSTER_BUILD_BYTES buffer.
    writeBuild(u: Uint32Array, f: Float32Array): void {
        u[0] = <u32>this.nx; u[1] = <u32>this.ny; u[2] = <u32>this.zSlices; u[3] = <u32>this.words;
        f[4] = <f32>this.near; f[5] = <f32>this.far; f[6] = <f32>this.invFocalX; f[7] = <f32>this.invFocalY;
        u[8] = <u32>this.textureWidth; u[9] = <u32>this.listWords; u[10] = <u32>this.listWords; u[11] = <u32>this.count;
        u[12] = <u32>CLUSTER_INPUT_WIDTH; u[13] = <u32>(this.count * CLUSTER_BOUND_WORDS); u[14] = 0; u[15] = 0;
        f[16] = <f32>this.width; f[17] = <f32>this.height; f[18] = <f32>this.tileSize; f[19] = 0;
        const ranges = this.zRanges;
        for (let z = 0; z < MAX_CLUSTER_Z_SLICES; z++) {
            const on = z < this.zSlices;
            u[20 + z * 2] = on ? <u32>unchecked(ranges[z * 2]) : 0;
            u[21 + z * 2] = on ? <u32>unchecked(ranges[z * 2 + 1]) : 0;
        }
    }
}

/// The direction from a spot light's target to the light, normalized.
function spotDirection(light: SpotLight, target: Vector3): Vector3 {
    light.target.getWorldPosition(_target);
    light.getWorldPosition(target);
    return target.sub(_target).normalize();
}

/// The world centre of a light's bounding sphere (a spot light's: of the
/// smallest sphere around its cone).
export function boundingSphereCenter(light: Light, target: Vector3): Vector3 {
    light.getWorldPosition(target);
    if (light instanceof SpotLight) {
        const s = light as SpotLight;
        if (s.distance > 0) {
            const angle = Math.min(s.angle, Math.PI / 2);
            const offset = angle > Math.PI / 4 ? s.distance * Math.cos(angle) : s.distance / (2 * Math.cos(angle));
            spotDirection(s, _dir);
            light.getWorldPosition(target);
            target.addScaledVector(_dir, -offset);
        }
    }
    return target;
}

/// The radius of a light's bounding sphere; -1 when it has no cut-off
/// distance.
export function boundingSphereRadius(light: Light): f64 {
    if (light instanceof SpotLight) {
        const s = light as SpotLight;
        if (s.distance <= 0) return -1;
        const angle = Math.min(s.angle, Math.PI / 2);
        return angle > Math.PI / 4 ? s.distance * Math.sin(angle) : s.distance / (2 * Math.cos(angle));
    }
    const d = (light as PointLight).distance;
    return d <= 0 ? -1 : d;
}

/// Sorts order[0, n) by keys[order[i]] ascending (stable merge sort).
function sortByKey(order: Int32Array, scratch: Int32Array, keys: Float64Array, n: i32): void {
    let src = order, dst = scratch;
    for (let width = 1; width < n; width *= 2) {
        for (let lo = 0; lo < n; lo += 2 * width) {
            const mid = min(lo + width, n), hi = min(lo + 2 * width, n);
            let i = lo, j = mid, k = lo;
            while (i < mid && j < hi) {
                if (unchecked(keys[unchecked(src[j])]) < unchecked(keys[unchecked(src[i])])) {
                    unchecked(dst[k++] = src[j++]);
                } else {
                    unchecked(dst[k++] = src[i++]);
                }
            }
            while (i < mid) unchecked(dst[k++] = src[i++]);
            while (j < hi) unchecked(dst[k++] = src[j++]);
        }
        const t = src; src = dst; dst = t;
    }
    if (src !== order) {
        for (let i = 0; i < n; i++) unchecked(order[i] = src[i]);
    }
}
