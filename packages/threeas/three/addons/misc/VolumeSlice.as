// three.js's examples/jsm/misc/VolumeSlice.js: a slice of a Volume, as a
// plane mesh whose texture holds the voxels it cuts, thresholded and
// windowed to grey levels.
//
//     const sliceZ = volume.extractSlice("z", 30);
//     scene.add(sliceZ.mesh);
//     sliceZ.index = 40;
//     sliceZ.repaint();
//
// three.js paints a canvas (one texel a voxel, then scaled into a canvas
// the plane's size in RAS units); here `texture` is a DataTexture of
// iLength x jLength RGBA texels written by `repaint` (no canvases: `canvas`,
// `canvasBuffer`, `ctx` and `ctxBuffer` are not ported), linearly
// filtered, sRGB, top row first.

import { Volume, VolumePlane } from "./Volume";
import { Matrix4 } from "../../math/Matrix4";
import { Mesh } from "../../objects/Mesh";
import { PlaneGeometry } from "../../geometries/PlaneGeometry";
import { MeshBasicMaterial } from "../../materials/MeshBasicMaterial";
import { DataTexture } from "../../textures/DataTexture";
import {
    ClampToEdgeWrapping, DoubleSide, LinearFilter, RGBAFormat, UnsignedByteType, SRGBColorSpace,
} from "../../constants";

// Fills `out` (RGBA, rows of `iLength`) with the slice's voxels: index
// base + i * di + j * dj (sliceAccess is affine in i and j).
function paintSlice<T>(src: T, out: Uint8Array, iLength: i32, jLength: i32, base: i32, di: i32, dj: i32,
                       lower: f64, upper: f64, windowLow: f64, windowHigh: f64): void {
    const range = windowHigh - windowLow;
    const n = src.length;
    let p = 0;
    for (let j = 0; j < jLength; j++) {
        let index = base + j * dj;
        for (let i = 0; i < iLength; i++) {
            // Outside the data three.js reads undefined (NaN): transparent black.
            const raw = index >= 0 && index < n ? <f64>unchecked(src[index]) : NaN;
            index += di;
            // Threshold.
            const alpha: u8 = upper >= raw ? (lower <= raw ? <u8>255 : <u8>0) : <u8>0;
            // Window level (JavaScript's `| 0` makes NaN 0).
            const value = Math.floor(255 * (raw - windowLow) / range);
            const level: u8 = value > 255 ? <u8>255 : (value < 0 || isNaN(value) ? <u8>0 : <u8>value);
            unchecked(out[p] = level);
            unchecked(out[p + 1] = level);
            unchecked(out[p + 2] = level);
            unchecked(out[p + 3] = alpha);
            p += 4;
        }
    }
}

export class VolumeSlice {
    readonly isVolumeSlice: bool = true;
    /// The associated volume.
    volume: Volume;
    /// The normal axis: "x", "y" or "z".
    axis: string;
    /// Width and height of the slice in voxels (the texture's size).
    iLength: i32 = 0;
    jLength: i32 = 0;
    /// The plane's placement in RAS space.
    matrix: Matrix4 = new Matrix4();
    geometry: PlaneGeometry = new PlaneGeometry(1, 1);
    /// The slice's texels (three.js's canvas texture).
    texture: DataTexture;
    /// The mesh to add to a scene (matrixAutoUpdate false).
    mesh: Mesh;
    /// When true, `repaint` calls `updateGeometry` first.
    geometryNeedsUpdate: bool = true;
    /// The extracted plane `sliceAccess` reads through.
    plane: VolumePlane? = null;

    private _index: i32;

    constructor(volume: Volume, index: i32 = 0, axis: string = "z") {
        this.volume = volume;
        this._index = index;
        this.axis = axis;
        const texture = new DataTexture(new Uint8Array(4), 1, 1, RGBAFormat, UnsignedByteType);
        texture.minFilter = LinearFilter;
        texture.magFilter = LinearFilter;
        texture.generateMipmaps = false;
        texture.wrapS = ClampToEdgeWrapping;
        texture.wrapT = ClampToEdgeWrapping;
        texture.colorSpace = SRGBColorSpace;
        texture.flipY = true;   // rows top first, as a canvas
        this.texture = texture;
        this.mesh = new Mesh();
        this.updateGeometry();
        const material = new MeshBasicMaterial({ map: texture, side: DoubleSide, transparent: true });
        const mesh = new Mesh(this.geometry, material);
        mesh.matrixAutoUpdate = false;
        this.mesh = mesh;
        this.geometryNeedsUpdate = true;
        this.repaint();
    }

    /// The index of the slice; setting it updates the geometry at the next
    /// repaint.
    get index(): i32 { return this._index; }
    set index(value: i32) {
        this._index = value;
        this.geometryNeedsUpdate = true;
    }

    /// The data index of the slice's texel (i, j) (three.js's sliceAccess
    /// function).
    sliceAccess(i: i32, j: i32): i32 {
        const plane = this.plane;
        return plane != null ? plane.sliceAccess(i, j) : 0;
    }

    /// Refreshes the texture, and the geometry when geometryNeedsUpdate.
    repaint(): void {
        if (this.geometryNeedsUpdate) this.updateGeometry();
        const iLength = this.iLength, jLength = this.jLength;
        const volume = this.volume;
        if (volume.dataType == "label") {
            // three.js logs "label are not supported yet" and paints nothing.
            return;
        }
        const count = iLength * jLength * 4;
        const texture = this.texture;
        let out = texture.data as Uint8Array;
        if (out.length != count || texture.dataWidth != <u32>iLength || texture.dataHeight != <u32>jLength) {
            out = new Uint8Array(count);
            texture.data = out;
            texture.dataWidth = <u32>iLength;
            texture.dataHeight = <u32>jLength;
        }
        if (count > 0) {
            const base = this.sliceAccess(0, 0);
            const di = this.sliceAccess(1, 0) - base;
            const dj = this.sliceAccess(0, 1) - base;
            const lower = volume.lowerThreshold, upper = volume.upperThreshold;
            const low = volume.windowLow, high = volume.windowHigh;
            const d = volume.data;
            if (d instanceof Float32Array) paintSlice<Float32Array>(d as Float32Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Int16Array) paintSlice<Int16Array>(d as Int16Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Uint16Array) paintSlice<Uint16Array>(d as Uint16Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Uint8Array) paintSlice<Uint8Array>(d as Uint8Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Int8Array) paintSlice<Int8Array>(d as Int8Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Int32Array) paintSlice<Int32Array>(d as Int32Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Uint32Array) paintSlice<Uint32Array>(d as Uint32Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
            else if (d instanceof Float64Array) paintSlice<Float64Array>(d as Float64Array, out, iLength, jLength, base, di, dj, lower, upper, low, high);
        }
        texture.needsUpdate = true;
    }

    /// Re-extracts the plane for `axis` and `index`: a new geometry the
    /// plane's size, placed by its matrix.
    updateGeometry(): void {
        const extracted = this.volume.extractPerpendicularPlane(this.axis, this._index);
        this.plane = extracted;
        this.jLength = extracted.jLength;
        this.iLength = extracted.iLength;
        this.matrix = extracted.matrix;
        this.geometry.dispose();
        this.geometry = new PlaneGeometry(extracted.planeWidth, extracted.planeHeight);
        const mesh = this.mesh;
        mesh.geometry = this.geometry;
        // Reset the mesh's matrix.
        mesh.matrix.identity();
        mesh.applyMatrix4(this.matrix);
        this.geometryNeedsUpdate = false;
    }
}
