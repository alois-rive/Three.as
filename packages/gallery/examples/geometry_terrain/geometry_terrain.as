// GeometryTerrain: three.js's webgl_geometry_terrain. A 256 x 256
// heightmap of ImprovedNoise (four octaves, quality 1, 5, 25, 125, summed
// into bytes as three.js's Uint8Array sums them) displaces a 7500 x 7500
// PlaneGeometry; its texture is the heightmap shaded by a sun at (1, 1, 1),
// scaled 4x with bilinear filtering and grained with random values, as
// three.js draws it on canvases (here into a 1024 x 1024 DataTexture,
// mipmapped as a CanvasTexture). three.js's seeded Math.random
// (`sin(seed++) * 10000`, from PI / 4) gives the noise's z and the grain.
// FogExp2, a MeshBasicMaterial, FirstPersonControls (movementSpeed 150,
// lookSpeed 0.2).
//
// The heightmap and texture take about half a second of work interpreted,
// more than a script's frame budget, so they are made over the first
// frames, ~20 ms of work a frame (three.js makes them in its init); the
// terrain appears when they are done (after 16-21 frames interpreted).
//
// Input: FirstPersonControls after the first press or key: the camera
// turns towards the pointer (relative to the centre), a press walks
// forward, WASD / arrows move, R / F rise and fall (a FocusData child takes
// the keys). Until then the camera glides by itself on a wide circle,
// rising over the ground ahead.
//
// `--arg noise=simplex` makes the heightmap of SimplexNoise.noise3d (from
// the same seeded random) instead of ImprovedNoise. `--arg autoplay=0`
// starts still at three.js's view; `--arg fog=0` drops the fog;
// `--arg terrainTrace=1` logs the generation's frames and seconds (and
// the heights, to compare with three.js's), then the gliding camera.

import * as THREE from "lib:threeas/three/Three";
import { FirstPersonControls } from "lib:threeas/three/addons/controls/FirstPersonControls";
import { ImprovedNoise } from "lib:threeas/three/addons/math/ImprovedNoise";
import { SimplexNoise } from "lib:threeas/three/addons/math/SimplexNoise";
import { Context } from "rive/host";
import { PointerEvent, KeyboardEvent } from "rive/events";
import { clock } from "rive/os";

const worldWidth = 256, worldDepth = 256;
// Work a frame while the terrain is made, in seconds.
const BUDGET: f64 = 0.02;
// The autoplay camera's speed, units a second.
const GLIDE_SPEED: f64 = 120;
const GLIDE_RADIUS: f64 = 1100;

// three.js's example replaces Math.random with this.
let _seed: f64 = Math.PI / 4;
function seededRandom(): f64 {
    const x = Math.sin(_seed++) * 10000;
    return x - Math.floor(x);
}

// A Uint8ClampedArray store: clamped, rounded half to even.
function clampByte(v: f64): u8 {
    if (!(v > 0)) return 0;   // NaN too
    if (v >= 255) return 255;
    const f = Math.floor(v), d = v - f;
    if (d < 0.5) return <u8>f;
    if (d > 0.5) return <u8>(f + 1);
    return <u8>(<i32>f % 2 == 0 ? f : f + 1);
}

function flag(context: Context, name: string, fallback: bool): bool {
    const v = context.arg(name);
    if (v == null) return fallback;
    return v! != "0" && v! != "false";
}

export class GeometryTerrain extends THREE.ThreeLayout {
    @input autoplay: bool = true;

    trace: bool = false;
    useSimplex: bool = false;
    perlin: ImprovedNoise = new ImprovedNoise();
    simplex: SimplexNoise? = null;
    z: f64 = 0;

    // Generation state: stage 0 heights (octave `octave`, row `row`),
    // 1 the shaded 256 x 256 image, 2 the 4x image (row `row`), 3 done.
    stage: i32 = 0;
    octave: i32 = 0;
    quality: f64 = 1;
    row: i32 = 0;
    frames: i32 = 0;
    seconds: f64 = 0;
    data: Uint8Array = new Uint8Array(worldWidth * worldDepth);
    small: Uint8Array = new Uint8Array(worldWidth * worldDepth * 4);
    big: Uint8Array = new Uint8Array(worldWidth * 4 * worldDepth * 4 * 4);

    mesh: THREE.Mesh? = null;
    texture: THREE.DataTexture? = null;
    fpControls: FirstPersonControls? = null;
    time: f64 = 0;
    // The autoplay camera's heading (PI / 2: three.js's, along -x) and time.
    yaw: f64 = Math.PI / 2;
    glide: f64 = 0;

    override setup(context: Context): bool {
        this.trace = flag(context, "terrainTrace", false);
        this.autoplay = flag(context, "autoplay", this.autoplay);
        const noise = context.arg("noise");
        this.useSimplex = noise != null && noise! == "simplex";

        const camera = new THREE.PerspectiveCamera(60, 1, 1, 10000);
        this.camera = camera;

        const scene = this.scene;
        scene.background = new THREE.Color(0xefd1b5);
        if (flag(context, "fog", true)) scene.fog = new THREE.FogExp2(0xefd1b5, 0.0025);

        camera.position.set(100, 800, -800);
        camera.lookAt<f64>(-100, 810, -800);

        // generateHeight's seeded random and z.
        _seed = Math.PI / 4;
        this.z = seededRandom() * 100;
        if (this.useSimplex) this.simplex = new SimplexNoise(seededRandom);

        const controls = new FirstPersonControls(camera, this.renderer);
        controls.movementSpeed = 150;
        controls.lookSpeed = 0.2;
        this.fpControls = controls;
        if (!this.autoplay) this.controls = controls;
        return true;
    }

    // ------------------------------------------------------------ generation

    /// One octave's rows of generateHeight.
    private heightRows(rows: i32): void {
        const width = worldWidth, data = this.data, quality = this.quality, z = this.z;
        const perlin = this.perlin, simplex = this.simplex;
        const end = <i32>Math.min(<f64>worldDepth, <f64>(this.row + rows));
        for (let y = this.row; y < end; y++) {
            for (let x = 0; x < width; x++) {
                const i = y * width + x;
                const n = simplex != null
                    ? simplex.noise3d(<f64>x / quality, <f64>y / quality, z)
                    : perlin.noise(<f64>x / quality, <f64>y / quality, z);
                // A Uint8Array's +=: the sum truncated, modulo 256.
                data[i] = <u8>(<i32>(<f64>data[i] + Math.abs(n * quality * 1.75)));
            }
        }
        this.row = end;
    }

    /// generateTexture's first canvas: the heights shaded by the sun.
    private shade(): void {
        const width = worldWidth, data = this.data, image = this.small;
        const size = worldWidth * worldDepth;
        const sun = new THREE.Vector3(1, 1, 1).normalize();
        const v = new THREE.Vector3();
        for (let j = 0; j < size; j++) {
            const i = j * 4;
            image[i + 3] = 255;
            // three.js reads past the array there (undefined): NaN, stored as 0.
            if (j - width * 2 < 0 || j + width * 2 >= size) continue;
            v.x = <f64>data[j - 2] - <f64>data[j + 2];
            v.y = 2;
            v.z = <f64>data[j - width * 2] - <f64>data[j + width * 2];
            v.normalize();
            const shade = v.dot(sun);
            const k = 0.5 + <f64>data[j] * 0.007;
            image[i] = clampByte((96 + shade * 128) * k);
            image[i + 1] = clampByte((32 + shade * 96) * k);
            image[i + 2] = clampByte((shade * 96) * k);
        }
    }

    /// generateTexture's 4x canvas, `rows` rows of it: the shaded image
    /// drawn scaled with bilinear filtering (clamped at the edges), plus
    /// ~~(random * 5) on each channel.
    private scaleRows(rows: i32): void {
        const sw = worldWidth, sh = worldDepth, src = this.small, dst = this.big;
        const W = sw * 4, H = sh * 4;
        const end = <i32>Math.min(<f64>H, <f64>(this.row + rows));
        for (let y = this.row; y < end; y++) {
            const fy = Math.max(0, Math.min(<f64>(sh - 1), (<f64>y + 0.5) / 4 - 0.5));
            const y0 = <i32>fy, y1 = <i32>Math.min(<f64>(sh - 1), <f64>(y0 + 1));
            const ty = fy - <f64>y0;
            for (let x = 0; x < W; x++) {
                const fx = Math.max(0, Math.min(<f64>(sw - 1), (<f64>x + 0.5) / 4 - 0.5));
                const x0 = <i32>fx, x1 = <i32>Math.min(<f64>(sw - 1), <f64>(x0 + 1));
                const tx = fx - <f64>x0;
                const a = (y0 * sw + x0) * 4, b = (y0 * sw + x1) * 4, c = (y1 * sw + x0) * 4, d = (y1 * sw + x1) * 4;
                const o = (y * W + x) * 4;
                const grain = Math.floor(seededRandom() * 5);
                for (let ch = 0; ch < 3; ch++) {
                    const top = <f64>src[a + ch] + (<f64>src[b + ch] - <f64>src[a + ch]) * tx;
                    const bottom = <f64>src[c + ch] + (<f64>src[d + ch] - <f64>src[c + ch]) * tx;
                    const value = <f64>clampByte(top + (bottom - top) * ty);
                    dst[o + ch] = clampByte(value + grain);
                }
                dst[o + 3] = 255;
            }
        }
        this.row = end;
    }

    /// The plane, displaced, and its texture.
    private finish(): void {
        const geometry = new THREE.PlaneGeometry(7500, 7500, worldWidth - 1, worldDepth - 1);
        geometry.rotateX(-Math.PI / 2);

        const position = geometry.getAttribute("position")!;
        const vertices = position.array;
        const data = this.data;
        for (let i = 0, j = 0, l = vertices.length; i < l; i++, j += 3) {
            if (i >= data.length) break;
            vertices[j + 1] = <f32>(<f64>data[i] * 10);
        }
        position.needsUpdate = true;
        geometry.computeBoundingBox();
        geometry.computeBoundingSphere();

        // The canvas's rows are top first: flipY puts row 0 at v = 1, as a CanvasTexture.
        const texture = new THREE.DataTexture(this.big, <u32>(worldWidth * 4), <u32>(worldDepth * 4));
        texture.flipY = true;
        texture.wrapS = THREE.ClampToEdgeWrapping;
        texture.wrapT = THREE.ClampToEdgeWrapping;
        texture.colorSpace = THREE.SRGBColorSpace;
        texture.magFilter = THREE.LinearFilter;
        texture.minFilter = THREE.LinearMipmapLinearFilter;
        texture.generateMipmaps = true;
        texture.needsUpdate = true;
        this.texture = texture;

        const mesh = new THREE.Mesh(geometry, new THREE.MeshBasicMaterial({ map: texture }));
        this.scene.add(mesh);
        this.mesh = mesh;
    }

    /// Generation work for one frame: rows until the budget is spent.
    private generate(): void {
        const t0 = clock();
        this.frames++;
        while (this.stage < 3 && clock() - t0 < BUDGET) {
            if (this.stage == 0) {
                this.heightRows(8);
                if (this.row >= worldDepth) {
                    this.row = 0;
                    this.quality *= 5;
                    this.octave++;
                    if (this.octave == 4) this.stage = 1;
                }
            } else if (this.stage == 1) {
                this.shade();
                this.stage = 2;
            } else {
                this.scaleRows(16);
                if (this.row >= worldDepth * 4) {
                    this.finish();
                    this.stage = 3;
                }
            }
        }
        this.seconds += clock() - t0;
        if (this.trace && this.stage == 3) {
            let sum = 0;
            for (let i = 0; i < this.data.length; i++) sum += <i32>this.data[i];
            this.context!.log("GeometryTerrain: " + this.frames.toString() + " frames, " + this.seconds.toString() + " s, z "
                + this.z.toString() + ", data[0..4] " + this.data[0].toString() + " " + this.data[1].toString()
                + " " + this.data[2].toString() + " " + this.data[3].toString() + ", sum " + sum.toString());
        }
    }

    // ------------------------------------------------------------ frames

    override animate(seconds: f64): void {
        if (this.stage < 3) this.generate();
        this.time += seconds;
        if (this.autoplay && this.controls == null && this.stage == 3) {
            // Glide forward on a wide circle, over the ground ahead, the
            // view tilting down from three.js's.
            this.glide += seconds;
            this.yaw += seconds * GLIDE_SPEED / GLIDE_RADIUS;
            const fx = -Math.sin(this.yaw), fz = -Math.cos(this.yaw);
            const camera = this.camera;
            const p = camera.position;
            p.x += fx * GLIDE_SPEED * seconds;
            p.z += fz * GLIDE_SPEED * seconds;
            const ground = Math.max(this.heightAt(p.x, p.z), this.heightAt(p.x + fx * 250, p.z + fz * 250));
            const target = ground + 120;
            p.y += (target - p.y) * Math.min(1, seconds * 1.2);
            const pitch = 0.05 + (-0.32 - 0.05) * Math.min(1, this.glide / 3);
            camera.lookAt<f64>(p.x + fx * 100, p.y + Math.tan(pitch) * 100, p.z + fz * 100);
            if (this.trace && Math.floor(this.glide) != Math.floor(this.glide - seconds)) {
                this.context!.log("GeometryTerrain: camera " + p.x.toString() + " " + p.y.toString() + " " + p.z.toString()
                    + ", ground " + this.heightAt(p.x, p.z).toString());
            }
        }
    }

    /// The terrain's height under (x, z), bilinear between its vertices.
    heightAt(x: f64, z: f64): f64 {
        const fx = Math.max(0, Math.min(<f64>(worldWidth - 1), (x / 7500 + 0.5) * <f64>(worldWidth - 1)));
        const fz = Math.max(0, Math.min(<f64>(worldDepth - 1), (z / 7500 + 0.5) * <f64>(worldDepth - 1)));
        const x0 = <i32>fx, z0 = <i32>fz;
        const x1 = x0 < worldWidth - 1 ? x0 + 1 : x0, z1 = z0 < worldDepth - 1 ? z0 + 1 : z0;
        const tx = fx - <f64>x0, tz = fz - <f64>z0;
        const d = this.data;
        const a = <f64>d[z0 * worldWidth + x0], b = <f64>d[z0 * worldWidth + x1];
        const c = <f64>d[z1 * worldWidth + x0], e = <f64>d[z1 * worldWidth + x1];
        return ((a + (b - a) * tx) * (1 - tz) + (c + (e - c) * tx) * tz) * 10;
    }

    /// The first press or key hands the camera to FirstPersonControls.
    private takeOver(): void {
        if (this.controls != null) return;
        const controls = this.fpControls!;
        controls.lookAt<THREE.Vector3>(camLook(this.camera));
        this.controls = controls;
    }

    override onPointerDown(event: PointerEvent): void {
        this.takeOver();
        event.hit();
    }

    override onPointerUp(event: PointerEvent): void {
        // Passed on: the state machine's "Focus on release" listener gives
        // the Scene keyboard focus back after a click elsewhere.
        event.hit(true);
    }

    override keyboardEvent(event: KeyboardEvent): bool {
        this.takeOver();
        return super.keyboardEvent(event);
    }
}

const _look = new THREE.Vector3();

/// A point straight ahead of the camera.
function camLook(camera: THREE.Camera): THREE.Vector3 {
    return _look.set(0, 0, -1).applyQuaternion(camera.quaternion).add(camera.position);
}
