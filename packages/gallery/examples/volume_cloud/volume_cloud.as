// VolumeCloud: three.js's webgl_volume_cloud. A 128^3 Data3DTexture
// (RedFormat, UnsignedByte, linear filtering) of ImprovedNoise, stretched
// 1.5x across x and z and faded with the distance from the centre
// (`(128 + 128 * noise) * d * d`), is ray-marched in a unit BoxGeometry
// drawn from its back faces (BackSide, transparent): a ShaderMaterial
// running examples/volume_cloud/cloud.wgsl, three.js's GLSL in WGSL, with
// its uniforms (base 0x798aa0, cameraPos, threshold 0.25, opacity 0.25,
// range 0.1, steps 100, frame) in three.js's order. cameraPos is the
// camera's world position; the vertex shader takes it into the box's space
// through the inverse model matrix, as three.js's. The sky is a sphere of
// radius 10 seen from inside, mapped with three.js's 1 x 32 gradient
// (#014a84, #0561a0, #437ab6), drawn on a Rive Canvas into a
// CanvasTexture. The box turns (rotation.y = -ms / 7500); OrbitControls.
//
// The texture is 2M ImprovedNoise calls: seconds of work interpreted,
// far over a script's frame budget, so it is made over the first frames,
// ~20 ms of work a frame (three.js makes it in its init). The volume
// uploads as its slices fill (every 16 of the 128), so the cloud builds up
// meanwhile, over the sky.
//
// A tap (a press without a drag) cycles the threshold (0.25, 0.35, 0.45,
// 0.15). Not ported: the lil-gui panel; its options are the inputs below
// and `--arg threshold=T`, `opacity=O`, `range=R`, `steps=N`.
// `--arg cloudTrace=1` logs the generation's frames and seconds.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { ImprovedNoise } from "lib:threeas/three/addons/math/ImprovedNoise";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";
import { Path } from "rive/path";
import { Paint, PaintStyle, Gradient, GradientStop } from "rive/paint";
import { Vector } from "rive/vector";
import { Canvas } from "rive/canvas";
import { clock } from "rive/os";

const size = 128;
// Work a frame while the texture is made, in seconds.
const BUDGET: f64 = 0.02;
// Slices between uploads while it is made.
const UPLOAD_SLICES = 16;
const THRESHOLDS: Array<f64> = [0.25, 0.35, 0.45, 0.15];

function flag(context: Context, name: string, fallback: bool): bool {
    const v = context.arg(name);
    if (v == null) return fallback;
    return v! != "0" && v! != "false";
}

function num(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

export class VolumeCloud extends THREE.ThreeLayout {
    @input threshold: f64 = 0.25;
    @input opacity: f64 = 0.25;
    @input range: f64 = 0.1;
    @input steps: f64 = 100;

    mesh: THREE.Mesh? = null;
    material: THREE.ShaderMaterial = new THREE.ShaderMaterial({ shader: "examples/volume_cloud/cloud" });
    data: Uint8Array = new Uint8Array(size * size * size);
    texture: THREE.Data3DTexture? = null;
    perlin: ImprovedNoise = new ImprovedNoise();

    sky: Canvas? = null;
    skyMap: THREE.CanvasTexture? = null;
    skyDrawn: bool = false;

    // Generation: the next voxel row (z * size + y), frames and seconds.
    row: i32 = 0;
    uploadedSlices: i32 = 0;
    frames: i32 = 0;
    seconds: f64 = 0;
    trace: bool = false;
    time: f64 = 0;

    thresholdIndex: i32 = 0;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        this.trace = flag(context, "cloudTrace", false);
        const scene = this.scene;

        const camera = new THREE.PerspectiveCamera(60, 1, 0.1, 100);
        camera.position.set(0, 0, 1.5);
        this.camera = camera;

        this.controls = new OrbitControls(camera, this.renderer);

        // Sky

        const canvas = context.canvas(1, 32);
        this.sky = canvas;
        const skyMap = new THREE.CanvasTexture(canvas!);
        skyMap.colorSpace = THREE.SRGBColorSpace;
        this.skyMap = skyMap;
        this.drawSky();

        const sky = new THREE.Mesh(
            new THREE.SphereGeometry(10),
            new THREE.MeshBasicMaterial({ map: skyMap, side: THREE.BackSide })
        );
        scene.add(sky);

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
        this.opacity = num(context, "opacity", this.opacity);
        this.range = num(context, "range", this.range);
        this.steps = num(context, "steps", this.steps);

        const geometry = new THREE.BoxGeometry(1, 1, 1);
        const material = this.material;
        material.uniforms.set("base", new THREE.Uniform<THREE.Color>(new THREE.Color(0x798aa0)));
        material.uniforms.set("map", new THREE.Uniform<THREE.Texture>(texture));
        material.uniforms.set("cameraPos", new THREE.Uniform<THREE.Vector3>(new THREE.Vector3()));
        material.uniforms.set("threshold", new THREE.Uniform<f64>(0.25));
        material.uniforms.set("opacity", new THREE.Uniform<f64>(0.25));
        material.uniforms.set("range", new THREE.Uniform<f64>(0.1));
        material.uniforms.set("steps", new THREE.Uniform<f64>(100));
        material.uniforms.set("frame", new THREE.Uniform<f64>(0));
        material.side = THREE.BackSide;
        material.transparent = true;

        const mesh = new THREE.Mesh(geometry, material);
        scene.add(mesh);
        this.mesh = mesh;
        return true;
    }

    /// three.js's sky canvas: a 1 x 32 vertical gradient.
    private drawSky(): void {
        const canvas = this.sky;
        if (canvas == null || this.skyDrawn) return;
        const r = canvas.beginFrame(0);
        if (r == null) return;
        const stops: Array<GradientStop> = [
            GradientStop(0.0, 0xff014a84),
            GradientStop(0.5, 0xff0561a0),
            GradientStop(1.0, 0xff437ab6),
        ];
        const gradient = Gradient.linear(Vector.xy(0, 0), Vector.xy(0, 32), stops);
        const paint = new Paint();
        paint.style = PaintStyle.fill;
        paint.gradient = gradient;
        const path = new Path();
        path.moveTo(Vector.xy(0, 0));
        path.lineTo(Vector.xy(1, 0));
        path.lineTo(Vector.xy(1, 32));
        path.lineTo(Vector.xy(0, 32));
        path.close();
        r.drawPath(path, paint);
        canvas.endFrame();
        path.release();
        paint.release();
        gradient.release();
        this.skyDrawn = true;
        this.skyMap!.needsUpdate = true;
    }

    // ------------------------------------------------------------ generation

    /// Rows of three.js's loop (z, y, x), from `this.row`.
    private rows(count: i32): void {
        const data = this.data, perlin = this.perlin;
        const scale = 0.05;
        const half = <f64>size / 2;
        const end = min<i32>(size * size, this.row + count);
        for (let r = this.row; r < end; r++) {
            const z = r / size, y = r % size;
            let i = r * size;
            for (let x = 0; x < size; x++) {
                // 1 - vector.set(x, y, z).subScalar(size / 2).divideScalar(size).length()
                const vx = (<f64>x - half) / <f64>size, vy = (<f64>y - half) / <f64>size, vz = (<f64>z - half) / <f64>size;
                const d = 1.0 - Math.sqrt(vx * vx + vy * vy + vz * vz);
                // A Uint8Array store: truncated, modulo 256.
                data[i] = <u8><i32>((128 + 128 * perlin.noise(<f64>x * scale / 1.5, <f64>y * scale, <f64>z * scale / 1.5)) * d * d);
                i++;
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
            this.context!.log("VolumeCloud: " + this.frames.toString() + " frames, " + this.seconds.toString()
                + " s, sum " + sum.toString() + ", data[64^3 + ...] " + this.data[(64 * size + 64) * size + 64].toString());
        }
    }

    // ------------------------------------------------------------ frames

    override animate(seconds: f64): void {
        if (!this.skyDrawn) this.drawSky();
        if (this.row < size * size) this.generate();
        this.time += seconds;

        const material = this.material;
        material.uniform<f64>("threshold").value = this.threshold;
        material.uniform<f64>("opacity").value = this.opacity;
        material.uniform<f64>("range").value = this.range;
        material.uniform<f64>("steps").value = this.steps;

        material.uniform<THREE.Vector3>("cameraPos").value.copy(this.camera.position);
        this.mesh!.rotation.y = -this.time * 1000 / 7500;

        material.uniform<f64>("frame").value++;
    }

    override onPointerDown(event: PointerEvent): void {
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
