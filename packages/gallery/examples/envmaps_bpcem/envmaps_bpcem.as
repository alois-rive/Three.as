// three.js's webgpu_materials_envmaps_bpcem, ported: box-projected cube
// environment mapping (BPCEM). A room of brick walls lit by two
// RectAreaLights, a CubeCamera capturing it at the floor, and a metal floor
// reflecting the capture. A cube map is an infinitely distant environment,
// so plain reflections of the walls slide over the floor as the camera
// moves; with the material's `envMapBox` (three.js's
// `getParallaxCorrectNormal(reflectVector, cubeSize, cubePos)` as the
// envNode's lookup) each reflected ray is intersected with the room's box,
// and the walls sit where they are. Tap (or click without dragging) to turn
// the box projection off and on; `--arg box=0` starts with it off.
//
// The box: three.js's example passes size (200, 100, 100) and position
// (0, -50, 0), which only looks right through r170's bounds bug
// (±(cubeSize - cubePos) / 2: y -75..75). The room built here (and there)
// has its walls at x ±100, z ±50 and y -50..50 (100 x 100 planes at y 0),
// so the box is size (200, 100, 100) at the origin, and the cube is
// captured at the floor, (0, -49, 0): `capturePosition` (three.js assumes
// the capture at the box's centre).
//
// The cube is captured once (and again only after `recapture()`), not every
// frame as three.js's example does: nothing in the room moves, and a 256
// cube becomes a 1024 x 512 prefiltered (PMREM) chain, about 17 million GGX
// samples a refresh. No textures ship with the example: the bricks, their
// bump map and the floor's tiled roughness map are made here (DataTexture)
// in place of three.js's brick_diffuse, brick_bump and lava/lavatile
// images. Not ported: the lil-gui panel (box projection is the tap, the
// roughness an input).

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { RectAreaLightHelper } from "lib:threeas/three/addons/helpers/RectAreaLightHelper";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";

const BRICK_SIZE: i32 = 512;
const TILE_SIZE: i32 = 256;
const TILE_CELLS: i32 = 6;

/// A hash of two integers to [0, 1).
function hash2(x: i32, y: i32): f64 {
    let h: u32 = <u32>x * 374761393 + <u32>y * 668265263;
    h = (h ^ (h >> 13)) * 1274126177;
    h = h ^ (h >> 16);
    return <f64>(h & 0xffffff) / 16777216.0;
}

/// Smooth value noise at (x, y), in cells of `cell` pixels, tiling every
/// `period` cells.
function valueNoise(x: f64, y: f64, cell: f64, period: i32): f64 {
    const fx = x / cell, fy = y / cell;
    const ix = <i32>Math.floor(fx), iy = <i32>Math.floor(fy);
    const tx = fx - <f64>ix, ty = fy - <f64>iy;
    const sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty);
    const x0 = ((ix % period) + period) % period, y0 = ((iy % period) + period) % period;
    const x1 = (x0 + 1) % period, y1 = (y0 + 1) % period;
    const a = hash2(x0, y0), b = hash2(x1, y0), c = hash2(x0, y1), d = hash2(x1, y1);
    return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy;
}

/// Bricks: the colour map (sRGB) and the bump map, 8 courses of 4 bricks,
/// alternate courses offset by half a brick, in mortar.
function makeBricks(): StaticArray<THREE.DataTexture> {
    const n = BRICK_SIZE;
    const color = new Uint8Array(n * n * 4);
    const bump = new Uint8Array(n * n * 4);
    const courseH = n / 8, brickW = n / 4;
    const mortar: f64 = 5;
    for (let y = 0; y < n; y++) {
        const course = y / courseH;
        const offset = (course & 1) * (brickW / 2);
        const vy = <f64>(y % courseH);
        for (let x = 0; x < n; x++) {
            const bx = (x + offset) % n;
            const brick = bx / brickW;
            const vx = <f64>(bx % brickW);
            // Distance into the brick from its nearest mortar line.
            const edge = Math.min(Math.min(vx, <f64>brickW - 1 - vx), Math.min(vy, <f64>courseH - 1 - vy));
            const grain = valueNoise(<f64>x, <f64>y, 8, n / 8) * 0.6 + hash2(x, y) * 0.4;
            const o = (y * n + x) * 4;
            let r: f64, g: f64, b: f64, h: f64;
            if (edge < mortar) {
                const m = 0.62 + grain * 0.12;
                r = m; g = m * 0.97; b = m * 0.92;
                h = 0.15 + grain * 0.1;
            } else {
                const tone = hash2(brick + 17, course + 31);
                const shade = 0.75 + tone * 0.35 + (grain - 0.5) * 0.18;
                r = 0.56 * shade; g = 0.24 * shade * (0.9 + tone * 0.2); b = 0.16 * shade;
                // A rounded edge, a slightly pitted face.
                h = 0.55 + 0.35 * Math.min(1, (edge - mortar) / 4) + (grain - 0.5) * 0.15;
            }
            color[o] = <u8>Math.round(Math.min(1, r) * 255);
            color[o + 1] = <u8>Math.round(Math.min(1, g) * 255);
            color[o + 2] = <u8>Math.round(Math.min(1, b) * 255);
            color[o + 3] = 255;
            const hv = <u8>Math.round(Math.max(0, Math.min(1, h)) * 255);
            bump[o] = hv; bump[o + 1] = hv; bump[o + 2] = hv; bump[o + 3] = 255;
        }
    }
    const colorMap = new THREE.DataTexture(color, <u32>n, <u32>n);
    colorMap.colorSpace = THREE.SRGBColorSpace;
    colorMap.generateMipmaps = true;
    colorMap.minFilter = THREE.LinearMipmapLinearFilter;
    colorMap.needsUpdate = true;
    const bumpMap = new THREE.DataTexture(bump, <u32>n, <u32>n);
    bumpMap.generateMipmaps = true;
    bumpMap.minFilter = THREE.LinearMipmapLinearFilter;
    bumpMap.needsUpdate = true;
    return [colorMap, bumpMap];
}

/// The floor's roughness map (green channel): irregular stone tiles, worn
/// and rough on top, polished in the joints (a tileable Voronoi pattern in
/// place of three.js's lavatile.jpg).
function makeTiles(): THREE.DataTexture {
    const n = TILE_SIZE, cells = TILE_CELLS;
    const cell = <f64>n / <f64>cells;
    // One jittered point a cell.
    const px = new Float64Array(cells * cells), py = new Float64Array(cells * cells);
    for (let j = 0; j < cells; j++) {
        for (let i = 0; i < cells; i++) {
            px[j * cells + i] = (<f64>i + 0.15 + 0.7 * hash2(i, j + 101)) * cell;
            py[j * cells + i] = (<f64>j + 0.15 + 0.7 * hash2(i + 211, j)) * cell;
        }
    }
    const data = new Uint8Array(n * n * 4);
    for (let y = 0; y < n; y++) {
        const cj = <i32>(<f64>y / cell);
        for (let x = 0; x < n; x++) {
            const ci = <i32>(<f64>x / cell);
            let d1: f64 = 1e9, d2: f64 = 1e9, nearest = 0;
            for (let dj = -1; dj <= 1; dj++) {
                for (let di = -1; di <= 1; di++) {
                    const i = ci + di, j = cj + dj;
                    const wi = ((i % cells) + cells) % cells, wj = ((j % cells) + cells) % cells;
                    // The neighbour's point, moved by the wrap so the pattern tiles.
                    const qx = px[wj * cells + wi] + <f64>(i - wi) * cell;
                    const qy = py[wj * cells + wi] + <f64>(j - wj) * cell;
                    const dx = <f64>x - qx, dy = <f64>y - qy;
                    const d = Math.sqrt(dx * dx + dy * dy);
                    if (d < d1) { d2 = d1; d1 = d; nearest = wj * cells + wi; }
                    else if (d < d2) d2 = d;
                }
            }
            const joint = Math.min(1, (d2 - d1) / 6);   // 0 in the joint, 1 on the tile
            const tone = hash2(nearest, 7);
            const grain = valueNoise(<f64>x, <f64>y, 6, n / 6);
            const rough = 0.12 + joint * (0.45 + 0.35 * tone + 0.25 * grain);
            const v = <u8>Math.round(Math.min(1, rough) * 255);
            const o = (y * n + x) * 4;
            data[o] = v; data[o + 1] = v; data[o + 2] = v; data[o + 3] = 255;
        }
    }
    const t = new THREE.DataTexture(data, <u32>n, <u32>n);
    t.wrapS = THREE.RepeatWrapping;
    t.wrapT = THREE.RepeatWrapping;
    t.repeat.set(2, 1);
    t.generateMipmaps = true;
    t.minFilter = THREE.LinearMipmapLinearFilter;
    t.needsUpdate = true;
    return t;
}

export class EnvmapsBpcem extends THREE.ThreeLayout {
    /// The floor's roughness (three.js's roughness slider), times its map.
    @input roughness: f64 = 0.25;

    cubeCamera: THREE.CubeCamera = new THREE.CubeCamera(1, 1000, new THREE.WebGLCubeRenderTarget(1));
    groundPlane: THREE.Mesh = new THREE.Mesh();
    floorMaterial: THREE.MeshStandardMaterial = new THREE.MeshStandardMaterial();
    wallMaterial: THREE.MeshStandardMaterial = new THREE.MeshStandardMaterial();
    /// The room's box (see the header) and whether the floor uses it.
    box: THREE.EnvMapBox = new THREE.EnvMapBox(new THREE.Vector3(200, 100, 100), new THREE.Vector3(0, 0, 0),
        new THREE.Vector3(0, -49, 0));
    boxProjected: bool = true;
    /// Set once the room is built (the first frame), and by recapture().
    captureNeeded: bool = false;
    downX: f64 = 0;
    downY: f64 = 0;

    override setup(context: Context): bool {
        const boxArg = context.arg("box");
        if (boxArg != null && boxArg! == "0") this.boxProjected = false;
        const scene = this.scene;
        const renderer = this.renderer!;

        // camera

        const camera = new THREE.PerspectiveCamera(45, 1, 0.1, 1000);
        camera.position.set(0, 200, -200);
        this.camera = camera;

        // cube camera for the environment map

        const renderTarget = new THREE.WebGLCubeRenderTarget(256);
        this.cubeCamera = new THREE.CubeCamera(1, 1000, renderTarget);
        this.cubeCamera.position.set(0, -100, 0);

        // ground floor (with box projected environment mapping)

        const rMap = makeTiles();
        const floor = this.floorMaterial;
        floor.roughnessMap = rMap;
        floor.roughness = this.roughness;
        floor.metalness = 1;
        floor.envMap = renderTarget.texture;
        floor.envMapBox = this.boxProjected ? this.box : null;

        const groundPlane = new THREE.Mesh(new THREE.PlaneGeometry(200, 100, 100), floor);
        groundPlane.rotateX(-Math.PI / 2);
        groundPlane.position.set(0, -49, 0);
        scene.add(groundPlane);
        this.groundPlane = groundPlane;

        // walls

        // The brick maps are made at the first frame (see animate).
        const wallMat = this.wallMaterial;
        wallMat.bumpScale = 5;

        const planeGeo = new THREE.PlaneGeometry(100, 100);

        const planeBack1 = new THREE.Mesh(planeGeo, wallMat);
        planeBack1.position.z = -50;
        planeBack1.position.x = -50;
        scene.add(planeBack1);

        const planeBack2 = new THREE.Mesh(planeGeo, wallMat);
        planeBack2.position.z = -50;
        planeBack2.position.x = 50;
        scene.add(planeBack2);

        const planeFront1 = new THREE.Mesh(planeGeo, wallMat);
        planeFront1.position.z = 50;
        planeFront1.position.x = -50;
        planeFront1.rotateY(Math.PI);
        scene.add(planeFront1);

        const planeFront2 = new THREE.Mesh(planeGeo, wallMat);
        planeFront2.position.z = 50;
        planeFront2.position.x = 50;
        planeFront2.rotateY(Math.PI);
        scene.add(planeFront2);

        const planeRight = new THREE.Mesh(planeGeo, wallMat);
        planeRight.position.x = 100;
        planeRight.rotateY(-Math.PI / 2);
        scene.add(planeRight);

        const planeLeft = new THREE.Mesh(planeGeo, wallMat);
        planeLeft.position.x = -100;
        planeLeft.rotateY(Math.PI / 2);
        scene.add(planeLeft);

        // area lights

        const width: f64 = 50;
        const height: f64 = 50;
        const intensity: f64 = 5;

        const blueRectLight = new THREE.RectAreaLight(0x9aaeff, intensity, width, height);
        blueRectLight.position.set(-99, 5, 0);
        blueRectLight.lookAt<f64>(0, 5, 0);
        scene.add(blueRectLight);

        const blueRectLightHelper = new RectAreaLightHelper(blueRectLight, 0xffffff);
        blueRectLight.add(blueRectLightHelper);

        const redRectLight = new THREE.RectAreaLight(0xf3aaaa, intensity, width, height);
        redRectLight.position.set(99, 5, 0);
        redRectLight.lookAt<f64>(0, 5, 0);
        scene.add(redRectLight);

        const redRectLightHelper = new RectAreaLightHelper(redRectLight, 0xffffff);
        redRectLight.add(redRectLightHelper);

        // controls

        const controls = new OrbitControls(camera, renderer);
        controls.target.set(0, -10, 0);
        controls.maxDistance = 400;
        controls.minDistance = 10;
        controls.update();
        this.controls = controls;
        return true;
    }

    /// Captures the room again at the next frame (after it changes).
    recapture(): void {
        this.captureNeeded = true;
    }

    /// three.js's updateCubeMap: the room from the floor, without the floor.
    updateCubeMap(): void {
        const groundPlane = this.groundPlane;
        groundPlane.visible = false;
        this.cubeCamera.position.copy(groundPlane.position);
        this.cubeCamera.update(this.renderer!, this.scene);
        groundPlane.visible = true;
    }

    override animate(seconds: f64): void {
        // Making the textures takes tens of milliseconds interpreted: the
        // floor's in setup, the walls' here, each inside a call's time budget.
        const wallMat = this.wallMaterial;
        if (wallMat.map == null) {
            const bricks = makeBricks();
            wallMat.map = bricks[0];
            wallMat.bumpMap = bricks[1];
            wallMat.needsUpdate = true;
            this.recapture();
        }
        this.floorMaterial.roughness = this.roughness;
    }

    override renderFrame(): void {
        if (this.captureNeeded) {
            this.captureNeeded = false;
            this.updateCubeMap();
        }
        super.renderFrame();
    }

    // A tap (a press released where it began) toggles box projection; a
    // drag orbits.
    override onPointerDown(event: PointerEvent): void {
        this.downX = <f64>event.position.x;
        this.downY = <f64>event.position.y;
    }

    override onPointerUp(event: PointerEvent): void {
        const dx = <f64>event.position.x - this.downX, dy = <f64>event.position.y - this.downY;
        if (dx * dx + dy * dy >= 25) return;
        this.boxProjected = !this.boxProjected;
        this.floorMaterial.envMapBox = this.boxProjected ? this.box : null;
    }
}
