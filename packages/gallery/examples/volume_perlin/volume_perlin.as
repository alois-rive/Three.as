// VolumePerlin: three.js's webgl_volume_perlin. A 128^3 Data3DTexture
// (RedFormat, UnsignedByte, linear filtering) of ImprovedNoise at 6.5
// periods across the volume (`noise * 128 + 128`) is ray-marched in a
// unit BoxGeometry drawn from its back faces (BackSide): a ShaderMaterial
// running examples/volume_perlin/perlin.wgsl, three.js's GLSL in WGSL. The
// first sample above `threshold` is the isosurface, bisected 4 times when
// `refine` is set, and coloured by its normal (the density's gradient) and
// its position. Its uniforms (cameraPos, threshold 0.6, steps 200, refine)
// are three.js's, in its order; cameraPos is the camera's world position,
// taken into the box's space through the inverse model matrix in the
// vertex shader, as three.js's. OrbitControls.
//
// The texture is 2M ImprovedNoise calls, about half a second of work
// interpreted, over a script's frame budget: it is made over the first
// frames, ~20 ms of work a frame (three.js makes it in its init), and
// uploads as its slices fill (every 16 of the 128), so the surface builds
// up meanwhile.
//
// Until the first press the camera orbits slowly (OrbitControls'
// autoRotate); then drag to orbit. A tap (a press without a drag) cycles
// the threshold (0.6, 0.5, 0.4, 0.7). Not ported: the lil-gui panel; its
// options are the inputs below and `--arg threshold=T`, `steps=N`,
// `refine=0`; `--arg autoplay=0` starts still at three.js's view.
// `--arg perlinTrace=1` logs the generation's frames and seconds.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { ImprovedNoise } from "lib:threeas/three/addons/math/ImprovedNoise";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";
import { clock } from "rive/os";

const size = 128;
// Work a frame while the texture is made, in seconds.
const BUDGET: f64 = 0.02;
// Slices between uploads while it is made.
const UPLOAD_SLICES = 16;
const THRESHOLDS: Array<f64> = [0.6, 0.5, 0.4, 0.7];

function flag(context: Context, name: string, fallback: bool): bool {
    const v = context.arg(name);
    if (v == null) return fallback;
    return v! != "0" && v! != "false";
}

function num(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

export class VolumePerlin extends THREE.ThreeLayout {
    @input threshold: f64 = 0.6;
    @input steps: f64 = 200;
    @input refine: bool = true;
    @input autoplay: bool = true;

    mesh: THREE.Mesh? = null;
    material: THREE.ShaderMaterial = new THREE.ShaderMaterial({ shader: "examples/volume_perlin/perlin" });
    data: Uint8Array = new Uint8Array(size * size * size);
    texture: THREE.Data3DTexture? = null;
    perlin: ImprovedNoise = new ImprovedNoise();
    orbit: OrbitControls? = null;

    // Generation: the next voxel row (z * size + y), frames and seconds.
    row: i32 = 0;
    uploadedSlices: i32 = 0;
    frames: i32 = 0;
    seconds: f64 = 0;
    trace: bool = false;

    thresholdIndex: i32 = 0;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        this.trace = flag(context, "perlinTrace", false);
        this.autoplay = flag(context, "autoplay", this.autoplay);
        const scene = this.scene;

        const camera = new THREE.PerspectiveCamera(60, 1, 0.1, 100);
        camera.position.set(0, 0, 2);
        this.camera = camera;

        const controls = new OrbitControls(camera, this.renderer);
        // Autoplay: a slow turn until the first press.
        controls.autoRotate = this.autoplay;
        controls.autoRotateSpeed = 1;
        this.controls = controls;
        this.orbit = controls;

        // Texture (filled over the first frames, see generate)

        const texture = new THREE.Data3DTexture(this.data, size, size, size);
        texture.format = THREE.RedFormat;
        texture.minFilter = THREE.LinearFilter;
        texture.magFilter = THREE.LinearFilter;
        // (unpackAlignment = 1: not ported; uploads are tightly packed)
        texture.needsUpdate = true;
        this.texture = texture;

        // Material

        this.threshold = num(context, "threshold", this.threshold);
        this.steps = num(context, "steps", this.steps);
        this.refine = flag(context, "refine", this.refine);

        const geometry = new THREE.BoxGeometry(1, 1, 1);
        const material = this.material;
        material.uniforms.set("map", new THREE.Uniform<THREE.Texture>(texture));
        material.uniforms.set("cameraPos", new THREE.Uniform<THREE.Vector3>(new THREE.Vector3()));
        material.uniforms.set("threshold", new THREE.Uniform<f64>(0.6));
        material.uniforms.set("steps", new THREE.Uniform<f64>(200));
        // three.js's bool uniform, as 1 or 0.
        material.uniforms.set("refine", new THREE.Uniform<f64>(1));
        material.side = THREE.BackSide;

        const mesh = new THREE.Mesh(geometry, material);
        scene.add(mesh);
        this.mesh = mesh;
        return true;
    }

    // ------------------------------------------------------------ generation

    /// Rows of three.js's loop (z, y, x), from `this.row`.
    private rows(count: i32): void {
        const data = this.data, perlin = this.perlin;
        const end = min<i32>(size * size, this.row + count);
        for (let r = this.row; r < end; r++) {
            const z = r / size, y = r % size;
            let i = r * size;
            for (let x = 0; x < size; x++) {
                // vector.set(x, y, z).divideScalar(size)
                const vx = <f64>x / <f64>size, vy = <f64>y / <f64>size, vz = <f64>z / <f64>size;
                const d = perlin.noise(vx * 6.5, vy * 6.5, vz * 6.5);
                // A Uint8Array store: truncated, modulo 256.
                data[i++] = <u8><i32>(d * 128 + 128);
            }
        }
        this.row = end;
    }

    /// Generation work for one frame: rows until the budget is spent; an
    /// upload every UPLOAD_SLICES slices and at the end.
    private generate(): void {
        const t0 = clock();
        this.frames++;
        const total = size * size;
        while (this.row < total && clock() - t0 < BUDGET) this.rows(16);
        const slices = this.row / size;
        if (this.row >= total || slices - this.uploadedSlices >= UPLOAD_SLICES) {
            this.uploadedSlices = slices;
            this.texture!.needsUpdate = true;
        }
        this.seconds += clock() - t0;
        if (this.trace && this.row >= total) {
            let sum = 0;
            for (let i = 0; i < this.data.length; i++) sum += <i32>this.data[i];
            this.context!.log("VolumePerlin: " + this.frames.toString() + " frames, " + this.seconds.toString()
                + " s, sum " + sum.toString() + ", data[64^3 + ...] " + this.data[(64 * size + 64) * size + 64].toString());
        }
    }

    // ------------------------------------------------------------ frames

    override animate(seconds: f64): void {
        if (this.row < size * size) this.generate();

        const material = this.material;
        material.uniform<f64>("threshold").value = this.threshold;
        material.uniform<f64>("steps").value = this.steps;
        material.uniform<f64>("refine").value = this.refine ? 1 : 0;

        material.uniform<THREE.Vector3>("cameraPos").value.copy(this.camera.position);
    }

    override onPointerDown(event: PointerEvent): void {
        this.orbit!.autoRotate = false;
        this.downX = <f64>event.position.x;
        this.downY = <f64>event.position.y;
        this.moved = false;
    }

    override onPointerMove(event: PointerEvent): void {
        const dx = <f64>event.position.x - this.downX, dy = <f64>event.position.y - this.downY;
        if (dx * dx + dy * dy > 16) this.moved = true;
    }

    override onPointerUp(event: PointerEvent): void {
        if (this.moved) return;
        this.thresholdIndex = (this.thresholdIndex + 1) % THRESHOLDS.length;
        this.threshold = THRESHOLDS[this.thresholdIndex];
    }
}
