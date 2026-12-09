// three.js's webgl_texture3d (formerly webgl2_materials_texture3d), ported:
// a float volume (examples/materials_texture3d/stent.nrrd, three.js's
// stent CT scan, 128 x 128 x 256) loaded with NRRDLoader, held in a
// Data3DTexture and ray-cast by VolumeRenderShader1 on the back faces of a
// box, through a colormap (cm_viridis / cm_gray), under an orthographic
// camera with OrbitControls (z up).
//
// The file is decoded in a Rive job (NRRDLoader.loadAsync: gzip, 16 MB of
// floats) and the floats are converted to half floats in a second job, so
// the texture uploads as r16float without a per-voxel conversion on the
// main lane (three.js uploads R32F; WebGPU filters 32-bit floats only with
// an optional feature). The volume appears about 0.7 s after the start
// (interpreted; the decode is most of it).
//
// The camera turns slowly around the volume until the first press; then
// drag to orbit, scroll to zoom. A tap (a press without a drag) cycles
// three.js's panel: ISO viridis, MIP viridis, ISO gray, MIP gray.
// Not ported: the lil-gui panel (its options are the inputs below and
// these `--arg`s).
//
// `--arg renderstyle=mip|iso`, `--arg colormap=viridis|gray`,
// `--arg isothreshold=T`, `--arg clim1=A`, `--arg clim2=B` (0..1, three.js's
// defaults iso, viridis, 0.15, 0, 1); `--arg angle=A` turns the camera A
// radians around the volume first; `--arg autoRotate=0` holds it still.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { NRRDLoader } from "lib:threeas/three/addons/loaders/NRRDLoader";
import { Volume } from "lib:threeas/three/addons/misc/Volume";
import { VolumeRenderShader1 } from "lib:threeas/three/addons/shaders/VolumeShader";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";
import { Promise } from "rive/promise";
import { Jobs } from "rive/jobs";
import { Blob } from "rive/shared";

/// The volume's floats as half floats (a Rive job: 4M conversions).
@job export function stentHalves(data: Float32Array): Blob {
    const n = data.length;
    const out = new Uint16Array(n);
    for (let i = 0; i < n; i++) unchecked(out[i] = THREE.toHalf(unchecked(data[i])));
    return Blob.fromArray(out);
}

// The tap cycle: [renderstyle, colormap] (0 MIP / 1 ISO, 0 viridis / 1 gray).
const PRESETS: Array<i32> = [1, 0, 0, 0, 1, 1, 0, 1];

function argNumber(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

export class MaterialsTexture3d extends THREE.ThreeLayout {
    /// three.js's volconfig.
    @input clim1: f64 = 0;
    @input clim2: f64 = 1;
    /// 0 MIP, 1 ISO.
    @input renderstyle: i32 = 1;
    @input isothreshold: f64 = 0.15;
    /// 0 viridis, 1 gray.
    @input colormap: i32 = 0;
    @input autoRotate: bool = true;

    material: THREE.ShaderMaterial? = null;
    cmtextures: Array<THREE.Texture> = [];
    ortho: THREE.OrthographicCamera = new THREE.OrthographicCamera(-256, 256, 256, -256, 1, 1000);
    preset: i32 = 0;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        const renderer = this.renderer!;
        // Create camera (frustum height 512, the aspect set in onResize).
        const camera = this.ortho;
        camera.position.set(-64, -64, 128);
        camera.up.set(0, 0, 1);   // In our data, z is up
        this.camera = camera;

        // Create controls.
        const controls = new OrbitControls(camera, renderer);
        controls.target.set(64, 64, 128);
        controls.minZoom = 0.5;
        controls.maxZoom = 4;
        controls.enablePan = false;
        controls.autoRotateSpeed = 1;   // a turn a minute until the first press
        const angle = argNumber(context, "angle", 0);
        if (angle != 0) {
            const dx = camera.position.x - 64, dy = camera.position.y - 64;
            const c = Math.cos(angle), s = Math.sin(angle);
            camera.position.set(64 + dx * c - dy * s, 64 + dx * s + dy * c, 128);
        }
        controls.update();
        this.controls = controls;

        // Lighting is baked into the shader a.t.m.

        // The panel's settings.
        const style = context.arg("renderstyle");
        if (style != null) this.renderstyle = style! == "mip" ? 0 : 1;
        const map = context.arg("colormap");
        if (map != null) this.colormap = map! == "gray" ? 1 : 0;
        this.isothreshold = argNumber(context, "isothreshold", this.isothreshold);
        this.clim1 = argNumber(context, "clim1", this.clim1);
        this.clim2 = argNumber(context, "clim2", this.clim2);
        const rotate = context.arg("autoRotate");
        if (rotate != null) this.autoRotate = rotate! != "0" && rotate! != "false";

        // Colormap textures.
        const textures = new THREE.TextureLoader(context);
        this.cmtextures = [textures.load("cm_viridis"), textures.load("cm_gray")];

        // Load the data ...
        this.loadVolume(new NRRDLoader(context));
        return true;
    }

    async loadVolume(loader: NRRDLoader): Promise<void> {
        const settled = await loader.loadAsync("stent").settled();
        if (!settled.ok) {
            this.context!.log("stent.nrrd: " + settled.error);
            return;
        }
        const volume: Volume = settled.value;
        const job = Jobs.run(stentHalves, volume.data as Float32Array);
        const halves = await job.promise().settled();
        job.release();
        if (!halves.ok) {
            this.context!.log("stent.nrrd halves: " + halves.error);
            return;
        }
        const half = new Uint16Array(volume.xLength * volume.yLength * volume.zLength);
        halves.value.readInto(0, half);

        // Texture to hold the volume. We have scalars, so we put our data in
        // the red channel (half floats: r16float).
        const texture = new THREE.Data3DTexture(half, <u32>volume.xLength, <u32>volume.yLength, <u32>volume.zLength);
        texture.format = THREE.RedFormat;
        texture.type = THREE.HalfFloatType;
        texture.minFilter = THREE.LinearFilter;
        texture.magFilter = THREE.LinearFilter;
        texture.needsUpdate = true;

        // Material.
        const shader = VolumeRenderShader1;
        const material = new THREE.ShaderMaterial({
            shader: shader.shader,
            side: THREE.BackSide,   // The volume shader uses the backface as its "reference point"
        });
        material.name = shader.name;
        material.uniforms = shader.uniforms();
        material.uniforms.set("u_data", new THREE.Uniform<THREE.Texture>(texture));
        material.uniform<THREE.Vector3>("u_size").value.set(<f64>volume.xLength, <f64>volume.yLength, <f64>volume.zLength);
        this.material = material;
        this.updateUniforms();

        // THREE.Mesh
        const geometry = new THREE.BoxGeometry(<f64>volume.xLength, <f64>volume.yLength, <f64>volume.zLength);
        geometry.translate(<f64>volume.xLength / 2 - 0.5, <f64>volume.yLength / 2 - 0.5, <f64>volume.zLength / 2 - 0.5);
        const mesh = new THREE.Mesh(geometry, material);
        this.scene.add(mesh);
    }

    updateUniforms(): void {
        const material = this.material;
        if (material == null) return;
        material.uniform<THREE.Vector2>("u_clim").value.set(this.clim1, this.clim2);
        material.uniform<f64>("u_renderstyle").value = this.renderstyle == 0 ? 0 : 1;   // 0: MIP, 1: ISO
        material.uniform<f64>("u_renderthreshold").value = this.isothreshold;   // For ISO renderstyle
        const cm = this.cmtextures[this.colormap == 1 ? 1 : 0];
        material.uniform<THREE.Texture>("u_cmdata").value = cm;
    }

    override onResize(width: f64, height: f64): void {
        if (height <= 0) return;
        const aspect = width / height;
        const camera = this.ortho;
        const frustumHeight = camera.top - camera.bottom;
        camera.left = -frustumHeight * aspect / 2;
        camera.right = frustumHeight * aspect / 2;
        camera.updateProjectionMatrix();
    }

    override animate(seconds: f64): void {
        const controls = this.controls;
        if (controls instanceof OrbitControls) (controls as OrbitControls).autoRotate = this.autoRotate;
        this.updateUniforms();
    }

    override onPointerDown(event: PointerEvent): void {
        this.autoRotate = false;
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
        this.preset = (this.preset + 1) % (PRESETS.length / 2);
        this.renderstyle = PRESETS[this.preset * 2];
        this.colormap = PRESETS[this.preset * 2 + 1];
    }
}
