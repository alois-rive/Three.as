// three.js's webgl_loader_nrrd, ported: a head scan loaded with NRRDLoader
// (in a Rive job), three orthogonal VolumeSlices through it and a BoxHelper
// around it, placed in RAS space by the volume's matrix, under
// TrackballControls.
//
// The volume is examples/loader_nrrd/head.nrrd: three.js's I.nrrd (256 x
// 256 x 113 shorts, 7.1 MB) at half resolution (128 x 128 x 56, 0.9 MB;
// tools/make_nrrd_head.py), the same size and place in space. Not ported:
// the VTK mesh three.js's example loads beside it (no VTKLoader), the stats
// and the lil-gui panel (its sliders are the inputs below and these
// `--arg`s).
//
// Until the first press the slices sweep through the head (x, y and z in
// turn) and the camera turns slowly around it; then drag to rotate, scroll
// to zoom. A tap (a press without a drag) cycles windows: the full range,
// soft tissue, bone (three.js's Window Low / High sliders).
//
// `--arg indexX=N`, `--arg indexY=N`, `--arg indexZ=N` (RAS indices),
// `--arg lowerThreshold=V`, `--arg upperThreshold=V`, `--arg windowLow=V`,
// `--arg windowHigh=V` (data values) set the panel; `--arg sweep=0` holds
// the slices at three.js's starting indices.

import * as THREE from "lib:threeas/three/Three";
import { TrackballControls } from "lib:threeas/three/addons/controls/TrackballControls";
import { NRRDLoader } from "lib:threeas/three/addons/loaders/NRRDLoader";
import { Volume } from "lib:threeas/three/addons/misc/Volume";
import { VolumeSlice } from "lib:threeas/three/addons/misc/VolumeSlice";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";
import { Promise } from "rive/promise";

// The tap cycle: [windowLow, windowHigh] as fractions of the data's range.
const WINDOWS: Array<f64> = [0, 1, 0.05, 0.35, 0.3, 0.9];

function argNumber(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

export class LoaderNrrd extends THREE.ThreeLayout {
    @input sweep: bool = true;

    volume: Volume? = null;
    sliceX: VolumeSlice? = null;
    sliceY: VolumeSlice? = null;
    sliceZ: VolumeSlice? = null;
    window: i32 = 0;
    time: f64 = 0;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        const camera = new THREE.PerspectiveCamera(60, 1, 0.01, 1e10);
        camera.position.z = 300;
        this.camera = camera;

        const scene = this.scene;
        scene.add(camera);

        // light

        const hemiLight = new THREE.HemisphereLight(0xffffff, 0x000000, 3);
        scene.add(hemiLight);

        const dirLight = new THREE.DirectionalLight(0xffffff, 1.5);
        dirLight.position.set(200, 200, 200);
        scene.add(dirLight);

        const controls = new TrackballControls(camera, this.renderer);
        controls.minDistance = 100;
        controls.maxDistance = 500;
        controls.rotateSpeed = 5.0;
        controls.zoomSpeed = 5;
        controls.panSpeed = 2;
        this.controls = controls;   // its size follows the renderer's (no handleResize)

        const sweep = context.arg("sweep");
        if (sweep != null) this.sweep = sweep! != "0" && sweep! != "false";

        this.loadVolume(new NRRDLoader(context));
        return true;
    }

    async loadVolume(loader: NRRDLoader): Promise<void> {
        const settled = await loader.loadAsync("head").settled();
        if (!settled.ok) {
            this.context!.log("head.nrrd: " + settled.error);
            return;
        }
        const volume = settled.value;
        const context = this.context!;
        const scene = this.scene;

        //box helper to see the extend of the volume
        const geometry = new THREE.BoxGeometry(<f64>volume.xLength, <f64>volume.yLength, <f64>volume.zLength);
        const material = new THREE.MeshBasicMaterial({ color: 0x00ff00 });
        const cube = new THREE.Mesh(geometry, material);
        cube.visible = false;
        const box = new THREE.BoxHelper(cube);
        scene.add(box);
        box.applyMatrix4(volume.matrix);
        scene.add(cube);

        // The panel's values (three.js's defaults: the data's range).
        volume.lowerThreshold = argNumber(context, "lowerThreshold", volume.lowerThreshold);
        volume.upperThreshold = argNumber(context, "upperThreshold", volume.upperThreshold);
        volume.windowLow = argNumber(context, "windowLow", volume.windowLow);
        volume.windowHigh = argNumber(context, "windowHigh", volume.windowHigh);

        //z plane
        const ras = volume.RASDimensions;
        const sliceZ = volume.extractSlice("z", <i32>argNumber(context, "indexZ", Math.floor(<f64>ras[2] / 4)));
        scene.add(sliceZ.mesh);

        //y plane
        const sliceY = volume.extractSlice("y", <i32>argNumber(context, "indexY", Math.floor(<f64>ras[1] / 2)));
        scene.add(sliceY.mesh);

        //x plane
        const sliceX = volume.extractSlice("x", <i32>argNumber(context, "indexX", Math.floor(<f64>ras[0] / 2)));
        scene.add(sliceX.mesh);

        this.volume = volume;
        this.sliceX = sliceX;
        this.sliceY = sliceY;
        this.sliceZ = sliceZ;
    }

    override animate(seconds: f64): void {
        const volume = this.volume;
        if (volume == null || !this.sweep) return;
        // The slices sweep through the head in turn (a slider each), 4 s a
        // sweep, and the camera turns slowly about the volume's y axis.
        this.time += seconds;
        const phase = this.time / 4;
        const which = (<i32>Math.floor(phase)) % 3;
        const f = 0.5 - 0.5 * Math.cos((phase - Math.floor(phase)) * Math.PI * 2);
        const ras = volume.RASDimensions;
        const slice = which == 0 ? this.sliceZ : which == 1 ? this.sliceX : this.sliceY;
        const axis = which == 0 ? 2 : which == 1 ? 0 : 1;
        if (slice != null) {
            const start = axis == 2 ? Math.floor(<f64>ras[2] / 4) : Math.floor(<f64>ras[axis] / 2);
            const lo = 0.1 * <f64>ras[axis], hi = 0.9 * <f64>ras[axis];
            // From the start index out to hi, down to lo and back.
            const t = f < 0.5 ? f * 2 : (f - 0.5) * 2;
            const target = f < 0.5 ? start + (hi - start) * t : hi + (lo - hi) * t;
            const index = <i32>Math.round(target);
            if (index != slice.index) {
                slice.index = index;
                slice.repaint();
            }
        }
        const camera = this.camera;
        const a = seconds * 0.15;
        const x = camera.position.x, z = camera.position.z;
        camera.position.x = x * Math.cos(a) + z * Math.sin(a);
        camera.position.z = -x * Math.sin(a) + z * Math.cos(a);
        camera.lookAt<THREE.Vector3>(new THREE.Vector3(0, 0, 0));
    }

    override onPointerDown(event: PointerEvent): void {
        if (this.sweep) {
            this.sweep = false;
            // Back to three.js's starting indices.
            const volume = this.volume;
            if (volume != null) {
                const ras = volume.RASDimensions;
                this.setIndex(this.sliceZ, <i32>Math.floor(<f64>ras[2] / 4));
                this.setIndex(this.sliceY, <i32>Math.floor(<f64>ras[1] / 2));
                this.setIndex(this.sliceX, <i32>Math.floor(<f64>ras[0] / 2));
            }
        }
        this.downX = <f64>event.position.x;
        this.downY = <f64>event.position.y;
        this.moved = false;
    }

    setIndex(slice: VolumeSlice?, index: i32): void {
        if (slice == null || slice.index == index) return;
        slice.index = index;
        slice.repaint();
    }

    override onPointerMove(event: PointerEvent): void {
        const dx = <f64>event.position.x - this.downX, dy = <f64>event.position.y - this.downY;
        if (dx * dx + dy * dy > 16) this.moved = true;
    }

    override onPointerUp(event: PointerEvent): void {
        const volume = this.volume;
        if (this.moved || volume == null) return;
        this.window = (this.window + 1) % (WINDOWS.length / 2);
        const range = volume.max - volume.min;
        volume.windowLow = volume.min + range * WINDOWS[this.window * 2];
        volume.windowHigh = volume.min + range * WINDOWS[this.window * 2 + 1];
        volume.repaintAllSlices();
    }
}
