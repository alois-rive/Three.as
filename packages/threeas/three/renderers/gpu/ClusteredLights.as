// Clustered forward lighting (CPU frustum-grid light assignment + single
// rgba32float data texture upload). Works on WebGPU, WebGL2, Metal and Vulkan
// without compute shaders or storage buffers.
//
// Texture layout (rgba32float, width = CLUSTER_TEX_WIDTH = 256 texels,
// indexed by texel i -> (i & 255, i >> 8)):
//
//   [0 .. lightCount * 4 - 1]
//     4 texels (64 bytes) per clustered light:
//       +0: position.xyz (world), kind (LIGHT_POINT = 1, LIGHT_SPOT = 2)
//       +1: direction.xyz (unit vector towards light, spot), cos(angle)
//       +2: color.rgb * intensity (linear), cutoff distance (0: no cutoff)
//       +3: decay, cos(angle * (1 - penumbra)), 0, 0
//
//   [headerTexelOffset .. headerTexelOffset + ceil(totalClusters / 2) - 1]
//     2 clusters per texel:
//       even cluster 2k:   (offset, count) in (.x, .y)
//       odd  cluster 2k+1: (offset, count) in (.z, .w)
//
//   [listTexelOffset .. listTexelOffset + ceil(totalListEntries / 4) - 1]
//     4 light indices per texel (x, y, z, w as exact integer floats).
//
// The texture holds CLUSTER_BANDS such tables one above the other, written in
// turn, one a build: the offsets above are from the band's first texel, the
// uploaded light indices and firstHeaderTexel from the texture's.

import { GPUTexture, GPUTextureDesc, GPUTextureView } from "rive/gpu";
import { TextureFormat } from "rive/gpu_enums";
import { rive_gpu_texture_upload_v1 } from "rive/bindings";
import { Camera } from "../../cameras/Camera";
import { PerspectiveCamera } from "../../cameras/PerspectiveCamera";
import { OrthographicCamera } from "../../cameras/OrthographicCamera";
import { Light } from "../../lights/Light";
import { PointLight } from "../../lights/PointLight";
import { SpotLight } from "../../lights/SpotLight";
import { Vector3 } from "../../math/Vector3";
import { LIGHT_POINT, LIGHT_SPOT } from "./Layout";

export const CLUSTER_TEX_WIDTH: i32 = 256;
/// Bands of the texture, written in turn: an upload is not ordered with the
/// passes of frames the GPU has yet to draw, so what those read stays as it is.
export const CLUSTER_BANDS: i32 = 4;
export const DEFAULT_CLUSTER_NX: i32 = 16;
export const DEFAULT_CLUSTER_NY: i32 = 9;
export const DEFAULT_CLUSTER_NZ: i32 = 24;
export const DEFAULT_MAX_CLUSTER_LIGHTS: i32 = 1024;
export const DEFAULT_MAX_LIGHTS_PER_CLUSTER: i32 = 128;
export const DEFAULT_MAX_CLUSTER_LIST: i32 = 65536;
// Irradiance threshold used to bound infinite-range (distance == 0, decay > 0)
// lights when they spill into the clustered grid past MAX_LIGHTS.
const UNBOUNDED_IRRADIANCE_EPS: f64 = 0.005;

export class ClusteredLights {
    nx: i32 = DEFAULT_CLUSTER_NX;
    ny: i32 = DEFAULT_CLUSTER_NY;
    nz: i32 = DEFAULT_CLUSTER_NZ;
    maxLights: i32 = DEFAULT_MAX_CLUSTER_LIGHTS;
    maxLightsPerCluster: i32 = DEFAULT_MAX_LIGHTS_PER_CLUSTER;
    maxListEntries: i32 = DEFAULT_MAX_CLUSTER_LIST;

    // Last build's outputs (written into FrameU by GPURenderer).
    lightCount: i32 = 0;
    headerTexelOffset: i32 = 0;
    listTexelOffset: i32 = 0;
    totalListEntries: i32 = 0;
    zNear: f64 = 0.1;
    zFar: f64 = 1000;
    zScale: f64 = 0;
    zBias: f64 = 0;
    isOrtho: bool = false;

    // Cached view-space cluster AABBs (6 floats per cluster: minX..maxZ),
    // rebuilt only when grid dims or camera projection parameters change.
    private totalClusters: i32 = 0;
    private aabbs: Float32Array = new Float32Array(0);
    private sliceDepths: Float64Array = new Float64Array(0);
    private cachedNx: i32 = 0;
    private cachedNy: i32 = 0;
    private cachedNz: i32 = 0;
    private cachedOrtho: bool = false;
    private cachedP0: f32 = NaN;
    private cachedP5: f32 = NaN;
    private cachedP8: f32 = NaN;
    private cachedP9: f32 = NaN;
    private cachedP12: f32 = NaN;
    private cachedP13: f32 = NaN;
    private cachedNear: f64 = NaN;
    private cachedFar: f64 = NaN;

    // Per-cluster assignment buffers (reused across frames).
    private counts: Int32Array = new Int32Array(0);
    private offsets: Int32Array = new Int32Array(0);
    private cursors: Int32Array = new Int32Array(0);

    // Per-light view-space culling data & projected cluster bounds (reused).
    // viewSpheres: (cx, cy, cz, r) + spot cone (dx, dy, dz, cosAngle) = 8 floats/light.
    private viewSpheres: Float64Array = new Float64Array(0);
    // spotApices: exact f64 view-space cone apex (ax, ay, az) = 3 floats/light
    // so pass 1 and pass 2 evaluate identical half-space tests.
    private spotApices: Float64Array = new Float64Array(0);
    // bounds: (x0, x1, y0, y1, z0, z1) = 6 ints/light; x0 < 0 means culled.
    private lightBounds: Int32Array = new Int32Array(0);
    // Flat staging buffer for the rgba32float texture (4 floats per texel).
    private texData: Float32Array = new Float32Array(0);
    /// Rows of one band.
    private texHeight: i32 = 0;
    private band: i32 = 0;
    /// The last upload's band of the texture: its first texel.
    private bandTexel: i32 = 0;

    // GPU handles (created lazily on first upload / idle view request).
    private texture: GPUTexture? = null;
    private texView: GPUTextureView? = null;
    private dummyTex: GPUTexture? = null;
    private dummyView: GPUTextureView? = null;

    /// Configures grid dimensions (clamped to >= 1).
    setGrid(nx: i32, ny: i32, nz: i32): void {
        this.nx = max<i32>(1, nx);
        this.ny = max<i32>(1, ny);
        this.nz = max<i32>(1, nz);
    }

    /// Total number of clusters in the grid.
    get clusterCount(): i32 { return this.nx * this.ny * this.nz; }

    /// The view-space slice index for a positive view depth `d`.
    sliceOfDepth(d: f64): i32 {
        const nz = this.nz;
        let s: f64;
        if (this.isOrtho) {
            s = (d - this.zNear) * this.zScale;
        } else {
            s = Math.log(Math.max(d, this.zNear)) * this.zScale + this.zBias;
        }
        if (s <= 0) return 0;
        const i = <i32>Math.floor(s);
        return i >= nz ? nz - 1 : i;
    }

    /// Builds the cluster table and staging buffer for `lights` (all PointLight
    /// or SpotLight) viewed by `camera`. Returns the number of clustered lights
    /// written (0 when none are visible or `lights` is empty).
    build(lights: Array<Light>, camera: Camera): i32 {
        const rawCount = min<i32>(lights.length, this.maxLights);
        if (rawCount <= 0) {
            this.lightCount = 0;
            this.headerTexelOffset = 0;
            this.listTexelOffset = 0;
            this.totalListEntries = 0;
            return 0;
        }
        this.ensureGrid(camera);
        const nx = this.nx, ny = this.ny, nz = this.nz;
        const total = this.totalClusters;
        if (this.viewSpheres.length < rawCount * 8) {
            this.viewSpheres = new Float64Array(rawCount * 8);
            this.spotApices = new Float64Array(rawCount * 3);
            this.lightBounds = new Int32Array(rawCount * 6);
        }

        const counts = this.counts;
        counts.fill(0, 0, total);

        const viewM = camera.matrixWorldInverse.elements;
        const v00: f64 = viewM[0], v01: f64 = viewM[4], v02: f64 = viewM[8], v03: f64 = viewM[12];
        const v10: f64 = viewM[1], v11: f64 = viewM[5], v12: f64 = viewM[9], v13: f64 = viewM[13];
        const v20: f64 = viewM[2], v21: f64 = viewM[6], v22: f64 = viewM[10], v23: f64 = viewM[14];

        const projM = camera.projectionMatrix.elements;
        const p0: f64 = projM[0], p5: f64 = projM[5];
        const p8: f64 = projM[8], p9: f64 = projM[9];
        const p12: f64 = projM[12], p13: f64 = projM[13];
        const ortho = this.isOrtho;
        const zNear = this.zNear, zFar = this.zFar;
        const maxPerCluster = this.maxLightsPerCluster;

        // First ensure staging buffer can hold the light records (updated again
        // once totalListEntries is known).
        const headerTexels = (total + 1) >> 1;
        const aabbs = this.aabbs;
        const spheres = this.viewSpheres;
        const apices = this.spotApices;
        const bounds = this.lightBounds;

        // Pass 1: transform active lights into view space, compute tight cluster
        // ranges, and count lights per cluster.
        let kept = 0;
        // Temporary compact light table (written directly to staging after pass 1).
        if (this.texData.length < rawCount * 16) {
            this.texData = new Float32Array(max<i32>(CLUSTER_TEX_WIDTH * 4, rawCount * 16));
        }
        const td = this.texData;

        for (let i = 0; i < rawCount; i++) {
            const light = unchecked(lights[i]);
            const k = light.intensity;
            if (k <= 0) continue;
            const cr = light.color.r * k, cg = light.color.g * k, cb = light.color.b * k;
            const maxC = Math.max(cr, Math.max(cg, cb));
            if (maxC <= 0) continue;

            const isSpot = light instanceof SpotLight;
            const dist = isSpot ? (light as SpotLight).distance : (light as PointLight).distance;
            const decay = isSpot ? (light as SpotLight).decay : (light as PointLight).decay;
            let cullRadius: f64;
            if (dist > 0) {
                cullRadius = dist;
            } else if (decay > 0) {
                cullRadius = Math.pow(maxC / UNBOUNDED_IRRADIANCE_EPS, 1.0 / decay);
                if (!isFinite(cullRadius) || cullRadius > zFar * 2) cullRadius = Infinity;
            } else {
                cullRadius = Infinity;
            }

            light.getWorldPosition(_pos);
            const wx = _pos.x, wy = _pos.y, wz = _pos.z;
            // View-space light apex position.
            let sx = v00 * wx + v01 * wy + v02 * wz + v03;
            let sy = v10 * wx + v11 * wy + v12 * wz + v13;
            let sz = v20 * wx + v21 * wy + v22 * wz + v23;

            let dirX: f64 = 0, dirY: f64 = 0, dirZ: f64 = 0;
            let cosAngle: f64 = -1, cosPenumbra: f64 = -1;
            let vSpotX: f64 = 0, vSpotY: f64 = 0, vSpotZ: f64 = 0;
            let spotConeTest = false;
            let sphereRadius = cullRadius;
            // Cone apex in view space (kept for spot culling when sphere center shifts).
            const apexX = sx, apexY = sy, apexZ = sz;

            if (isSpot) {
                const s = light as SpotLight;
                s.target.getWorldPosition(_dir);
                // World direction *towards* the light (shader convention).
                _dir.subVectors(_pos, _dir).normalize();
                dirX = _dir.x; dirY = _dir.y; dirZ = _dir.z;
                const angle = Math.min(Math.max(s.angle, 0), Math.PI * 0.5);
                cosAngle = Math.cos(angle);
                cosPenumbra = Math.cos(angle * (1 - s.penumbra));
                // Direction *from* the light along the cone axis in view space.
                vSpotX = -(v00 * dirX + v01 * dirY + v02 * dirZ);
                vSpotY = -(v10 * dirX + v11 * dirY + v12 * dirZ);
                vSpotZ = -(v20 * dirX + v21 * dirY + v22 * dirZ);
                if (isFinite(cullRadius)) {
                    // Tight bounding sphere of the spotlight cone.
                    if (angle > Math.PI * 0.25) {
                        const sc = cullRadius * cosAngle;
                        sx += vSpotX * sc;
                        sy += vSpotY * sc;
                        sz += vSpotZ * sc;
                        sphereRadius = cullRadius * Math.sin(angle);
                    } else {
                        const denom = 2.0 * cosAngle;
                        const sr = denom > 1e-6 ? cullRadius / denom : cullRadius;
                        sx += vSpotX * sr;
                        sy += vSpotY * sr;
                        sz += vSpotZ * sr;
                        sphereRadius = sr;
                    }
                    spotConeTest = true;
                }
            }

            // Positive view depth of bounding sphere center.
            const d = -sz;
            if (isFinite(sphereRadius) && (d + sphereRadius < zNear || d - sphereRadius > zFar)) continue;

            // Project bounding sphere to cluster range [x0..x1] x [y0..y1] x [z0..z1].
            let x0: i32 = 0, x1: i32 = nx - 1;
            let y0: i32 = 0, y1: i32 = ny - 1;
            let z0: i32 = 0, z1: i32 = nz - 1;

            if (isFinite(sphereRadius)) {
                z0 = this.sliceOfDepth(Math.max(zNear, d - sphereRadius));
                z1 = this.sliceOfDepth(Math.min(zFar, d + sphereRadius));
                if (ortho) {
                    const ndcXA = p0 * (sx - sphereRadius) + p12;
                    const ndcXB = p0 * (sx + sphereRadius) + p12;
                    const ndcXMin = Math.min(ndcXA, ndcXB);
                    const ndcXMax = Math.max(ndcXA, ndcXB);
                    if (ndcXMax < -1 || ndcXMin > 1) continue;
                    x0 = clampTile(ndcXMin, nx);
                    x1 = clampTile(ndcXMax, nx);

                    const ndcYA = p5 * (sy - sphereRadius) + p13;
                    const ndcYB = p5 * (sy + sphereRadius) + p13;
                    const ndcYMin = Math.min(ndcYA, ndcYB);
                    const ndcYMax = Math.max(ndcYA, ndcYB);
                    if (ndcYMax < -1 || ndcYMin > 1) continue;
                    y0 = clampTile(ndcYMin, ny);
                    y1 = clampTile(ndcYMax, ny);
                } else {
                    const r2 = sphereRadius * sphereRadius;
                    // X tangent projection in X-D plane.
                    const distXSq = sx * sx + d * d;
                    if (distXSq > r2) {
                        const s = Math.sqrt(distXSq - r2);
                        const inv = 1.0 / distXSq;
                        const tdLo = (d * s + sx * sphereRadius) * inv;
                        const tdHi = (d * s - sx * sphereRadius) * inv;
                        if (tdLo > 0 || tdHi > 0) {
                            const txLo = (sx * s - d * sphereRadius) * inv;
                            const txHi = (sx * s + d * sphereRadius) * inv;
                            const nA = tdLo > 0 ? p0 * (txLo / tdLo) - p8 : (p0 >= 0 ? -1.0 : 1.0);
                            const nB = tdHi > 0 ? p0 * (txHi / tdHi) - p8 : (p0 >= 0 ? 1.0 : -1.0);
                            const ndcXMin = Math.min(nA, nB);
                            const ndcXMax = Math.max(nA, nB);
                            if (ndcXMax < -1 || ndcXMin > 1) continue;
                            x0 = clampTile(ndcXMin, nx);
                            x1 = clampTile(ndcXMax, nx);
                        }
                    }
                    // Y tangent projection in Y-D plane.
                    const distYSq = sy * sy + d * d;
                    if (distYSq > r2) {
                        const s = Math.sqrt(distYSq - r2);
                        const inv = 1.0 / distYSq;
                        const tdLo = (d * s + sy * sphereRadius) * inv;
                        const tdHi = (d * s - sy * sphereRadius) * inv;
                        if (tdLo > 0 || tdHi > 0) {
                            const tyLo = (sy * s - d * sphereRadius) * inv;
                            const tyHi = (sy * s + d * sphereRadius) * inv;
                            const nA = tdLo > 0 ? p5 * (tyLo / tdLo) - p9 : (p5 >= 0 ? -1.0 : 1.0);
                            const nB = tdHi > 0 ? p5 * (tyHi / tdHi) - p9 : (p5 >= 0 ? 1.0 : -1.0);
                            const ndcYMin = Math.min(nA, nB);
                            const ndcYMax = Math.max(nA, nB);
                            if (ndcYMax < -1 || ndcYMin > 1) continue;
                            y0 = clampTile(ndcYMin, ny);
                            y1 = clampTile(ndcYMax, ny);
                        }
                    }
                }
            }

            // Record kept light's 4 texels (16 floats) into staging buffer.
            const lo = kept * 16;
            unchecked(td[lo] = <f32>wx);
            unchecked(td[lo + 1] = <f32>wy);
            unchecked(td[lo + 2] = <f32>wz);
            unchecked(td[lo + 3] = isSpot ? LIGHT_SPOT : LIGHT_POINT);
            unchecked(td[lo + 4] = <f32>dirX);
            unchecked(td[lo + 5] = <f32>dirY);
            unchecked(td[lo + 6] = <f32>dirZ);
            unchecked(td[lo + 7] = <f32>cosAngle);
            unchecked(td[lo + 8] = <f32>cr);
            unchecked(td[lo + 9] = <f32>cg);
            unchecked(td[lo + 10] = <f32>cb);
            unchecked(td[lo + 11] = <f32>dist);
            unchecked(td[lo + 12] = <f32>decay);
            unchecked(td[lo + 13] = <f32>cosPenumbra);
            unchecked(td[lo + 14] = 0);
            unchecked(td[lo + 15] = 0);

            const so = kept * 8;
            unchecked(spheres[so] = sx);
            unchecked(spheres[so + 1] = sy);
            unchecked(spheres[so + 2] = sz);
            unchecked(spheres[so + 3] = sphereRadius);
            // Store apex & spot cone info only when spot cone culling is active.
            unchecked(spheres[so + 4] = spotConeTest ? vSpotX : 0);
            unchecked(spheres[so + 5] = spotConeTest ? vSpotY : 0);
            unchecked(spheres[so + 6] = spotConeTest ? vSpotZ : 0);
            unchecked(spheres[so + 7] = spotConeTest ? cosAngle : -2);
            if (spotConeTest) {
                const ao = kept * 3;
                unchecked(apices[ao] = apexX);
                unchecked(apices[ao + 1] = apexY);
                unchecked(apices[ao + 2] = apexZ);
            }

            const bo = kept * 6;
            unchecked(bounds[bo] = x0);
            unchecked(bounds[bo + 1] = x1);
            unchecked(bounds[bo + 2] = y0);
            unchecked(bounds[bo + 3] = y1);
            unchecked(bounds[bo + 4] = z0);
            unchecked(bounds[bo + 5] = z1);

            // Count hits per cluster (exact sphere-vs-AABB test).
            const finite = isFinite(sphereRadius);
            const r2 = finite ? sphereRadius * sphereRadius : Infinity;
            for (let z = z0; z <= z1; z++) {
                const zBase = z * ny;
                for (let y = y0; y <= y1; y++) {
                    const rowBase = (zBase + y) * nx;
                    for (let x = x0; x <= x1; x++) {
                        const c = rowBase + x;
                        if (finite && !sphereIntersectsAABB(sx, sy, sz, r2, aabbs, c * 6)) continue;
                        if (spotConeTest && !coneNearAABB(apexX, apexY, apexZ, vSpotX, vSpotY, vSpotZ, aabbs, c * 6)) continue;
                        const cnt = unchecked(counts[c]);
                        if (cnt < maxPerCluster) unchecked(counts[c] = cnt + 1);
                    }
                }
            }
            kept++;
        }

        if (kept == 0) {
            this.lightCount = 0;
            this.headerTexelOffset = 0;
            this.listTexelOffset = 0;
            this.totalListEntries = 0;
            return 0;
        }

        // Prefix sum for cluster list offsets (respecting maxListEntries cap).
        const offsets = this.offsets;
        const cursors = this.cursors;
        const maxEntries = this.maxListEntries;
        let sum = 0;
        for (let c = 0; c < total; c++) {
            let cnt = unchecked(counts[c]);
            if (sum + cnt > maxEntries) cnt = max<i32>(0, maxEntries - sum);
            unchecked(counts[c] = cnt);
            unchecked(offsets[c] = sum);
            unchecked(cursors[c] = sum);
            sum += cnt;
        }

        const headerTexel = kept * 4;
        const listTexel = headerTexel + headerTexels;
        const listTexels = (sum + 3) >> 2;
        const totalTexels = listTexel + listTexels;
        const neededHeight = max<i32>(1, (totalTexels + CLUSTER_TEX_WIDTH - 1) >> 8);
        const neededFloats = neededHeight * CLUSTER_TEX_WIDTH * 4;
        if (this.texData.length < neededFloats) {
            const grown = new Float32Array(neededFloats);
            grown.set(this.texData.subarray(0, kept * 16));
            this.texData = grown;
        }
        const out = this.texData;
        const bandTexel = this.nextBand(neededHeight);

        // Pass 2: scatter light indices directly into the staging list region.
        const lFloat = listTexel * 4;
        for (let i = 0; i < kept; i++) {
            const bo = i * 6;
            const x0 = unchecked(bounds[bo]), x1 = unchecked(bounds[bo + 1]);
            const y0 = unchecked(bounds[bo + 2]), y1 = unchecked(bounds[bo + 3]);
            const z0 = unchecked(bounds[bo + 4]), z1 = unchecked(bounds[bo + 5]);
            const so = i * 8;
            const sx = unchecked(spheres[so]), sy = unchecked(spheres[so + 1]), sz = unchecked(spheres[so + 2]);
            const sr = unchecked(spheres[so + 3]);
            const finite = isFinite(sr);
            const r2 = finite ? sr * sr : Infinity;
            const spotConeTest = unchecked(spheres[so + 7]) >= -1;
            const vSpotX = unchecked(spheres[so + 4]);
            const vSpotY = unchecked(spheres[so + 5]);
            const vSpotZ = unchecked(spheres[so + 6]);
            let apexX: f64 = 0, apexY: f64 = 0, apexZ: f64 = 0;
            if (spotConeTest) {
                const ao = i * 3;
                apexX = unchecked(apices[ao]);
                apexY = unchecked(apices[ao + 1]);
                apexZ = unchecked(apices[ao + 2]);
            }
            // Four texels a light.
            const fIdx = <f32>(i + (bandTexel >> 2));
            for (let z = z0; z <= z1; z++) {
                const zBase = z * ny;
                for (let y = y0; y <= y1; y++) {
                    const rowBase = (zBase + y) * nx;
                    for (let x = x0; x <= x1; x++) {
                        const c = rowBase + x;
                        const limit = unchecked(offsets[c]) + unchecked(counts[c]);
                        const cur = unchecked(cursors[c]);
                        if (cur >= limit) continue;
                        if (finite && !sphereIntersectsAABB(sx, sy, sz, r2, aabbs, c * 6)) continue;
                        if (spotConeTest && !coneNearAABB(apexX, apexY, apexZ, vSpotX, vSpotY, vSpotZ, aabbs, c * 6)) continue;
                        unchecked(out[lFloat + cur] = fIdx);
                        unchecked(cursors[c] = cur + 1);
                    }
                }
            }
        }

        // Write cluster headers (2 clusters per rgba32float texel) from the
        // actual counts written by Pass 2 so headers never expose unwritten slots.
        const hFloat = headerTexel * 4;
        for (let c = 0; c < total; c++) {
            const off = unchecked(offsets[c]);
            const actual = unchecked(cursors[c]) - off;
            unchecked(counts[c] = actual);
            unchecked(out[hFloat + c * 2] = <f32>off);
            unchecked(out[hFloat + c * 2 + 1] = <f32>actual);
        }
        if ((total & 1) != 0) {
            unchecked(out[hFloat + total * 2] = 0);
            unchecked(out[hFloat + total * 2 + 1] = 0);
        }

        this.lightCount = kept;
        this.headerTexelOffset = headerTexel;
        this.listTexelOffset = listTexel;
        this.totalListEntries = sum;
        return kept;
    }

    /// The first texel of the band this build goes into, `rows` high at least.
    private nextBand(rows: i32): i32 {
        if (rows > this.texHeight) this.texHeight = max<i32>(rows, this.texHeight * 2);
        this.band = (this.band + 1) % CLUSTER_BANDS;
        this.bandTexel = this.band * this.texHeight * CLUSTER_TEX_WIDTH;
        return this.bandTexel;
    }

    /// The headers' first texel in the texture (FrameU.cluster_meta.w).
    get firstHeaderTexel(): i32 { return this.bandTexel + this.headerTexelOffset; }

    /// Uploads the staging buffer to the GPU and returns its texture view
    /// (or the 1x1 dummy rgba32float view when lightCount == 0).
    upload(): GPUTextureView {
        if (this.lightCount == 0) return this.idleView();
        const totalTexels = this.listTexelOffset + ((this.totalListEntries + 3) >> 2);
        const neededHeight = max<i32>(1, (totalTexels + CLUSTER_TEX_WIDTH - 1) >> 8);
        let tex = this.texture;
        const h = this.texHeight * CLUSTER_BANDS;
        if (tex == null || tex.height != <u32>h) {
            if (this.texView != null) { this.texView!.release(); this.texView = null; }
            if (tex != null) { tex!.release(); }
            const d = new GPUTextureDesc();
            d.width = <u32>CLUSTER_TEX_WIDTH;
            d.height = <u32>h;
            d.format = TextureFormat.rgba32float;
            tex = new GPUTexture(d);
            this.texture = tex;
            this.texView = tex.view();
        }
        _uploadRegion.y = <u32>(this.bandTexel >> 8);
        _uploadRegion.width = <u32>CLUSTER_TEX_WIDTH;
        _uploadRegion.height = <u32>neededHeight;
        tex!.upload(_uploadRegion, this.texData.buffer);
        return this.texView!;
    }

    /// A 1x1 rgba32float texture view for passes with no clustered lights.
    idleView(): GPUTextureView {
        let v = this.dummyView;
        if (v == null) {
            const d = new GPUTextureDesc();
            d.width = 1;
            d.height = 1;
            d.format = TextureFormat.rgba32float;
            const t = new GPUTexture(d);
            const zero = new Float32Array(4);
            _uploadRegion.y = 0;
            _uploadRegion.width = 1;
            _uploadRegion.height = 1;
            t.upload(_uploadRegion, zero.buffer);
            this.dummyTex = t;
            v = t.view();
            this.dummyView = v;
        }
        return v!;
    }

    /// Inspection helpers (for unit tests and profiling).
    clusterLightCount(cx: i32, cy: i32, cz: i32): i32 {
        if (this.lightCount == 0) return 0;
        const c = (cz * this.ny + cy) * this.nx + cx;
        return c >= 0 && c < this.totalClusters ? unchecked(this.counts[c]) : 0;
    }

    clusterLightAt(cx: i32, cy: i32, cz: i32, k: i32): i32 {
        const c = (cz * this.ny + cy) * this.nx + cx;
        const offset = unchecked(this.offsets[c]);
        return <i32>unchecked(this.texData[this.listTexelOffset * 4 + offset + k]) - (this.bandTexel >> 2);
    }

    /// Releases GPU resources.
    dispose(): void {
        if (this.texView != null) { this.texView!.release(); this.texView = null; }
        if (this.texture != null) { this.texture!.release(); this.texture = null; }
        if (this.dummyView != null) { this.dummyView!.release(); this.dummyView = null; }
        if (this.dummyTex != null) { this.dummyTex!.release(); this.dummyTex = null; }
        this.texHeight = 0;
        this.lightCount = 0;
        this.headerTexelOffset = 0;
        this.listTexelOffset = 0;
        this.totalListEntries = 0;
    }

    // Rebuilds cached view-space cluster AABBs when grid or projection changed.
    private ensureGrid(camera: Camera): void {
        const nx = this.nx, ny = this.ny, nz = this.nz;
        const total = nx * ny * nz;
        const ortho = camera instanceof OrthographicCamera;
        let zNear: f64, zFar: f64;
        if (ortho) {
            const oc = camera as OrthographicCamera;
            zNear = oc.near;
            zFar = oc.far > oc.near + 1e-4 ? oc.far : oc.near + 1;
        } else if (camera instanceof PerspectiveCamera) {
            const pc = camera as PerspectiveCamera;
            zNear = Math.max(1e-4, pc.near);
            zFar = Math.max(zNear + 1e-3, pc.far);
        } else {
            zNear = 0.1;
            zFar = 1000;
        }
        const pe = camera.projectionMatrix.elements;
        const p0 = pe[0], p5 = pe[5], p8 = pe[8], p9 = pe[9], p12 = pe[12], p13 = pe[13];

        if (this.cachedNx == nx && this.cachedNy == ny && this.cachedNz == nz
                && this.cachedOrtho == ortho && this.cachedNear == zNear && this.cachedFar == zFar
                && this.cachedP0 == p0 && this.cachedP5 == p5 && this.cachedP8 == p8 && this.cachedP9 == p9
                && this.cachedP12 == p12 && this.cachedP13 == p13) {
            return;
        }

        this.totalClusters = total;
        this.isOrtho = ortho;
        this.zNear = zNear;
        this.zFar = zFar;
        if (ortho) {
            this.zScale = <f64>nz / (zFar - zNear);
            this.zBias = -zNear * this.zScale;
        } else {
            this.zScale = <f64>nz / Math.log(zFar / zNear);
            this.zBias = -Math.log(zNear) * this.zScale;
        }

        if (this.counts.length < total) {
            this.counts = new Int32Array(total);
            this.offsets = new Int32Array(total);
            this.cursors = new Int32Array(total);
            this.aabbs = new Float32Array(total * 6);
        }
        if (this.sliceDepths.length < nz + 1) this.sliceDepths = new Float64Array(nz + 1);
        const depths = this.sliceDepths;
        if (ortho) {
            const step = (zFar - zNear) / <f64>nz;
            for (let z = 0; z <= nz; z++) depths[z] = zNear + step * <f64>z;
        } else {
            const ratio = zFar / zNear;
            for (let z = 0; z <= nz; z++) depths[z] = zNear * Math.pow(ratio, <f64>z / <f64>nz);
        }

        const invP0: f64 = p0 != 0 ? 1.0 / <f64>p0 : 1.0;
        const invP5: f64 = p5 != 0 ? 1.0 / <f64>p5 : 1.0;
        const p8d: f64 = p8, p9d: f64 = p9, p12d: f64 = p12, p13d: f64 = p13;
        const aabbs = this.aabbs;

        if (_rayX.length < nx + 1) _rayX = new Float64Array(nx + 1);
        if (_rayY.length < ny + 1) _rayY = new Float64Array(ny + 1);
        const rx = _rayX, ry = _rayY;
        const invNx = 2.0 / <f64>nx, invNy = 2.0 / <f64>ny;
        if (ortho) {
            for (let x = 0; x <= nx; x++) rx[x] = (-1.0 + <f64>x * invNx - p12d) * invP0;
            for (let y = 0; y <= ny; y++) ry[y] = (-1.0 + <f64>y * invNy - p13d) * invP5;
            for (let z = 0; z < nz; z++) {
                const minZ = <f32>(-depths[z + 1]);
                const maxZ = <f32>(-depths[z]);
                const zBase = z * ny;
                for (let y = 0; y < ny; y++) {
                    const yA = ry[y], yB = ry[y + 1];
                    const minY = <f32>Math.min(yA, yB), maxY = <f32>Math.max(yA, yB);
                    const rowBase = (zBase + y) * nx;
                    for (let x = 0; x < nx; x++) {
                        const xA = rx[x], xB = rx[x + 1];
                        const o = (rowBase + x) * 6;
                        unchecked(aabbs[o] = <f32>Math.min(xA, xB));
                        unchecked(aabbs[o + 1] = minY);
                        unchecked(aabbs[o + 2] = minZ);
                        unchecked(aabbs[o + 3] = <f32>Math.max(xA, xB));
                        unchecked(aabbs[o + 4] = maxY);
                        unchecked(aabbs[o + 5] = maxZ);
                    }
                }
            }
        } else {
            for (let x = 0; x <= nx; x++) rx[x] = (-1.0 + <f64>x * invNx + p8d) * invP0;
            for (let y = 0; y <= ny; y++) ry[y] = (-1.0 + <f64>y * invNy + p9d) * invP5;
            for (let z = 0; z < nz; z++) {
                const d0 = depths[z], d1 = depths[z + 1];
                const minZ = <f32>(-d1), maxZ = <f32>(-d0);
                const zBase = z * ny;
                for (let y = 0; y < ny; y++) {
                    const rY0 = ry[y], rY1 = ry[y + 1];
                    const loY = Math.min(rY0, rY1), hiY = Math.max(rY0, rY1);
                    const minY = <f32>Math.min(loY * d0, loY * d1);
                    const maxY = <f32>Math.max(hiY * d0, hiY * d1);
                    const rowBase = (zBase + y) * nx;
                    for (let x = 0; x < nx; x++) {
                        const rX0 = rx[x], rX1 = rx[x + 1];
                        const loX = Math.min(rX0, rX1), hiX = Math.max(rX0, rX1);
                        const o = (rowBase + x) * 6;
                        unchecked(aabbs[o] = <f32>Math.min(loX * d0, loX * d1));
                        unchecked(aabbs[o + 1] = minY);
                        unchecked(aabbs[o + 2] = minZ);
                        unchecked(aabbs[o + 3] = <f32>Math.max(hiX * d0, hiX * d1));
                        unchecked(aabbs[o + 4] = maxY);
                        unchecked(aabbs[o + 5] = maxZ);
                    }
                }
            }
        }

        this.cachedNx = nx; this.cachedNy = ny; this.cachedNz = nz;
        this.cachedOrtho = ortho;
        this.cachedNear = zNear; this.cachedFar = zFar;
        this.cachedP0 = p0; this.cachedP5 = p5; this.cachedP8 = p8; this.cachedP9 = p9;
        this.cachedP12 = p12; this.cachedP13 = p13;
    }
}

@inline
function clampTile(ndc: f64, n: i32): i32 {
    const u = ndc * 0.5 + 0.5;
    if (u <= 0) return 0;
    const i = <i32>Math.floor(u * <f64>n);
    return i >= n ? n - 1 : i;
}

@inline
function sphereIntersectsAABB(sx: f64, sy: f64, sz: f64, r2: f64, aabbs: Float32Array, o: i32): bool {
    const minX: f64 = unchecked(aabbs[o]), minY: f64 = unchecked(aabbs[o + 1]), minZ: f64 = unchecked(aabbs[o + 2]);
    const maxX: f64 = unchecked(aabbs[o + 3]), maxY: f64 = unchecked(aabbs[o + 4]), maxZ: f64 = unchecked(aabbs[o + 5]);
    const cx = sx < minX ? minX : sx > maxX ? maxX : sx;
    const cy = sy < minY ? minY : sy > maxY ? maxY : sy;
    const cz = sz < minZ ? minZ : sz > maxZ ? maxZ : sz;
    const dx = sx - cx, dy = sy - cy, dz = sz - cz;
    return dx * dx + dy * dy + dz * dz <= r2;
}

// Half-space test for spotlights: rejects clusters completely behind the apex
// plane (dot(p - apex, spotDir) < 0 for every corner of the AABB).
@inline
function coneNearAABB(ax: f64, ay: f64, az: f64, dx: f64, dy: f64, dz: f64, aabbs: Float32Array, o: i32): bool {
    // Support point of the AABB in direction (dx, dy, dz).
    const px: f64 = dx >= 0 ? unchecked(aabbs[o + 3]) : unchecked(aabbs[o]);
    const py: f64 = dy >= 0 ? unchecked(aabbs[o + 4]) : unchecked(aabbs[o + 1]);
    const pz: f64 = dz >= 0 ? unchecked(aabbs[o + 5]) : unchecked(aabbs[o + 2]);
    return (px - ax) * dx + (py - ay) * dy + (pz - az) * dz >= 0;
}

const _pos: Vector3 = new Vector3();
const _dir: Vector3 = new Vector3();
const _uploadRegion: rive_gpu_texture_upload_v1 = new rive_gpu_texture_upload_v1();
let _rayX: Float64Array = new Float64Array(0);
let _rayY: Float64Array = new Float64Array(0);
