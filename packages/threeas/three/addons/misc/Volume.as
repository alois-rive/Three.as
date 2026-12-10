// three.js's examples/jsm/misc/Volume.js: a 3D volume of scalar data, as
// NRRDLoader returns it, with its IJK-to-RAS matrix and the slices cut
// from it (VolumeSlice).
//
//     const volume = new NRRDLoader(context).load("I")!;
//     const slice = volume.extractSlice("z", volume.RASDimensions[2] / 4);
//     scene.add(slice.mesh);
//
// `data` is a typed array (Uint8Array, Int8Array, Int16Array, Uint16Array,
// Int32Array, Uint32Array, Float32Array or Float64Array): read it with
// `getData(i, j, k)` or `getValue(index)`, or cast it. `matrix` and
// `inverseMatrix` are Matrix4s (three.js's constructor makes Matrix3s,
// which its loader replaces). `extractPerpendicularPlane` returns a typed
// `VolumePlane` whose `sliceAccess(i, j)` is a method (three.js: a closure);
// `map` takes no `context` (no closures: use module state).

import { Matrix4 } from "../../math/Matrix4";
import { Vector3 } from "../../math/Vector3";
import { VolumeSlice } from "./VolumeSlice";
import { NRRDHeader } from "../loaders/NRRDLoader";

// The typed array a volume's data is (three.js's array constructors).
export const VOLUME_UINT8: i32 = 0;
export const VOLUME_INT8: i32 = 1;
export const VOLUME_INT16: i32 = 2;
export const VOLUME_UINT16: i32 = 3;
export const VOLUME_INT32: i32 = 4;
export const VOLUME_UINT32: i32 = 5;
export const VOLUME_FLOAT32: i32 = 6;
export const VOLUME_FLOAT64: i32 = 7;

/// Bytes an element of `kind` (VOLUME_*) takes.
export function volumeElementSize(kind: i32): i32 {
    if (kind == VOLUME_INT16 || kind == VOLUME_UINT16) return 2;
    if (kind == VOLUME_INT32 || kind == VOLUME_UINT32 || kind == VOLUME_FLOAT32) return 4;
    if (kind == VOLUME_FLOAT64) return 8;
    return 1;
}

/// A typed array of `kind` over `count` elements of `buffer` from
/// `byteOffset` (which must be aligned to the element size).
export function volumeArray(kind: i32, buffer: ArrayBuffer, byteOffset: i32, count: i32): ArrayBufferView {
    if (kind == VOLUME_INT8) return Int8Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_INT16) return Int16Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_UINT16) return Uint16Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_INT32) return Int32Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_UINT32) return Uint32Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_FLOAT32) return Float32Array.wrap(buffer, byteOffset, count);
    if (kind == VOLUME_FLOAT64) return Float64Array.wrap(buffer, byteOffset, count);
    return Uint8Array.wrap(buffer, byteOffset, count);
}

/// A new zeroed typed array of `kind` and `count` elements.
export function newVolumeArray(kind: i32, count: i32): ArrayBufferView {
    return volumeArray(kind, new ArrayBuffer(count * volumeElementSize(kind)), 0, count);
}

/// The VOLUME_* kind of a typed array (VOLUME_UINT8 for anything else).
export function volumeArrayKind(data: ArrayBufferView): i32 {
    if (data instanceof Float32Array) return VOLUME_FLOAT32;
    if (data instanceof Int16Array) return VOLUME_INT16;
    if (data instanceof Uint16Array) return VOLUME_UINT16;
    if (data instanceof Int8Array) return VOLUME_INT8;
    if (data instanceof Int32Array) return VOLUME_INT32;
    if (data instanceof Uint32Array) return VOLUME_UINT32;
    if (data instanceof Float64Array) return VOLUME_FLOAT64;
    return VOLUME_UINT8;
}

/// Elements in a typed array.
export function volumeArrayLength(data: ArrayBufferView): i32 {
    return data.byteLength / volumeElementSize(volumeArrayKind(data));
}

/// data[index] as a number.
export function volumeValue(data: ArrayBufferView, index: i32): f64 {
    if (data instanceof Float32Array) return <f64>(data as Float32Array)[index];
    if (data instanceof Int16Array) return <f64>(data as Int16Array)[index];
    if (data instanceof Uint16Array) return <f64>(data as Uint16Array)[index];
    if (data instanceof Uint8Array) return <f64>(data as Uint8Array)[index];
    if (data instanceof Int8Array) return <f64>(data as Int8Array)[index];
    if (data instanceof Int32Array) return <f64>(data as Int32Array)[index];
    if (data instanceof Uint32Array) return <f64>(data as Uint32Array)[index];
    if (data instanceof Float64Array) return (data as Float64Array)[index];
    return 0;
}

/// data[index] = value, converted as a JavaScript typed array would
/// (integers wrap, floats round).
export function setVolumeValue(data: ArrayBufferView, index: i32, value: f64): void {
    if (data instanceof Float32Array) { (data as Float32Array)[index] = <f32>value; return; }
    if (data instanceof Float64Array) { (data as Float64Array)[index] = value; return; }
    const v: i64 = isFinite(value) ? <i64>value : 0;
    if (data instanceof Int16Array) (data as Int16Array)[index] = <i16>v;
    else if (data instanceof Uint16Array) (data as Uint16Array)[index] = <u16>v;
    else if (data instanceof Uint8Array) (data as Uint8Array)[index] = <u8>v;
    else if (data instanceof Int8Array) (data as Int8Array)[index] = <i8>v;
    else if (data instanceof Int32Array) (data as Int32Array)[index] = <i32>v;
    else if (data instanceof Uint32Array) (data as Uint32Array)[index] = <u32>v;
}

/// The VOLUME_* kind of Volume's constructor `type` (three.js's switch:
/// unknown names are Uint8; 64-bit integers are not supported, -1).
export function volumeTypeKind(type: string): i32 {
    if (type == "Int8" || type == "int8" || type == "signed char" || type == "int8_t") return VOLUME_INT8;
    if (type == "Int16" || type == "int16" || type == "short" || type == "short int" || type == "signed short"
        || type == "signed short int" || type == "int16_t") return VOLUME_INT16;
    if (type == "Uint16" || type == "uint16" || type == "ushort" || type == "unsigned short"
        || type == "unsigned short int" || type == "uint16_t") return VOLUME_UINT16;
    if (type == "Int32" || type == "int32" || type == "int" || type == "signed int" || type == "int32_t") return VOLUME_INT32;
    if (type == "Uint32" || type == "uint32" || type == "uint" || type == "unsigned int" || type == "uint32_t") return VOLUME_UINT32;
    if (type == "longlong" || type == "long long" || type == "long long int" || type == "signed long long"
        || type == "signed long long int" || type == "int64" || type == "int64_t" || type == "ulonglong"
        || type == "unsigned long long" || type == "unsigned long long int" || type == "uint64"
        || type == "uint64_t") return -1;
    if (type == "Float32" || type == "float32" || type == "float") return VOLUME_FLOAT32;
    if (type == "Float64" || type == "float64" || type == "double") return VOLUME_FLOAT64;
    return VOLUME_UINT8;
}

function minMaxOf<T>(a: T, out: Float64Array): void {
    let min = Infinity;
    let max = -Infinity;
    const n = a.length;
    for (let i = 0; i < n; i++) {
        const v = <f64>unchecked(a[i]);
        if (!isNaN(v)) {
            if (v < min) min = v;
            if (v > max) max = v;
        }
    }
    out[0] = min;
    out[1] = max;
}

/// [min, max] of `data`, NaNs skipped ([Infinity, -Infinity] when empty).
export function volumeMinMax(data: ArrayBufferView): Float64Array {
    const out = new Float64Array(2);
    if (data instanceof Float32Array) minMaxOf<Float32Array>(data as Float32Array, out);
    else if (data instanceof Int16Array) minMaxOf<Int16Array>(data as Int16Array, out);
    else if (data instanceof Uint16Array) minMaxOf<Uint16Array>(data as Uint16Array, out);
    else if (data instanceof Uint8Array) minMaxOf<Uint8Array>(data as Uint8Array, out);
    else if (data instanceof Int8Array) minMaxOf<Int8Array>(data as Int8Array, out);
    else if (data instanceof Int32Array) minMaxOf<Int32Array>(data as Int32Array, out);
    else if (data instanceof Uint32Array) minMaxOf<Uint32Array>(data as Uint32Array, out);
    else if (data instanceof Float64Array) minMaxOf<Float64Array>(data as Float64Array, out);
    else { out[0] = Infinity; out[1] = -Infinity; }
    return out;
}

/// What `extractPerpendicularPlane` returns (three.js's object literal):
/// the slice's size in voxels and in RAS units, its matrix, and
/// `sliceAccess(i, j)`, the data index of the slice's texel (i, j).
export class VolumePlane {
    iLength: i32 = 0;
    jLength: i32 = 0;
    matrix: Matrix4 = new Matrix4();
    planeWidth: f64 = 0;
    planeHeight: f64 = 0;

    volume: Volume;
    /// For each IJK axis: which of (i, j, the slice's index) it reads
    /// (0, 1, 2) and whether it runs backwards.
    readonly select: Int32Array = new Int32Array(3);
    readonly reverse: Int32Array = new Int32Array(3);
    /// The slice's index along its axis, in IJK.
    IJKIndex: i32 = 0;

    constructor(volume: Volume) {
        this.volume = volume;
    }

    /// The index in `volume.data` of the slice's texel (i, j).
    sliceAccess(i: i32, j: i32): i32 {
        const v = this.volume;
        let si = 0, sj = 0, sk = 0;
        for (let a = 0; a < 3; a++) {
            const s = this.select[a];
            let c = s == 2 ? this.IJKIndex : (s == 0 ? i : j);
            if (this.reverse[a] != 0) c = (a == 0 ? v.xLength : a == 1 ? v.yLength : v.zLength) - 1 - c;
            if (a == 0) si = c; else if (a == 1) sj = c; else sk = c;
        }
        return v.access(si, sj, sk);
    }
}

export class Volume {
    readonly isVolume: bool = true;
    /// Width, height and depth of the volume in the IJK coordinate system.
    xLength: i32 = 1;
    yLength: i32 = 1;
    zLength: i32 = 1;
    /// The order of the axes dictated by the NRRD header.
    axisOrder: Array<string> = ["x", "y", "z"];
    /// The data of the volume (a typed array, see the module comment).
    data: ArrayBufferView = new Uint8Array(0);
    /// Spacing to apply to the volume from IJK to RAS coordinates.
    spacing: Array<f64> = [1, 1, 1];
    /// Offset of the volume in RAS coordinates.
    offset: Array<f64> = [0, 0, 0];
    /// The IJK to RAS matrix.
    matrix: Matrix4 = new Matrix4();
    /// The RAS to IJK matrix.
    inverseMatrix: Matrix4 = new Matrix4();
    /// The slices extracted from this volume.
    sliceList: Array<VolumeSlice> = [];
    /// Segmentation mode (slices index the data without the matrix).
    segmentation: bool = false;
    /// The dimensions of the volume in RAS space.
    RASDimensions: Array<i32> = [];
    /// The NRRD sizes (the loader sets them: x, y and z lengths).
    dimensions: Array<i32> = [];
    /// The window the slices map to 0..255 (the loader sets the data's range).
    windowLow: f64 = 0;
    windowHigh: f64 = 0;
    /// computeMinMax's answer.
    min: f64 = 0;
    max: f64 = 0;
    /// The NRRD header the loader read (null for a volume made otherwise).
    header: NRRDHeader? = null;
    /// "label" is reported unsupported by VolumeSlice, as three.js.
    dataType: string = "";
    /// Set when the constructor's data does not match its lengths (three.js
    /// throws); empty otherwise.
    error: string = "";

    private _lowerThreshold: f64 = -Infinity;
    private _upperThreshold: f64 = Infinity;

    /// three.js's constructor: with lengths (0 means none given) the data
    /// is `arrayBuffer` as the typed array `type` names.
    constructor(xLength: i32 = 0, yLength: i32 = 0, zLength: i32 = 0, type: string = "",
                arrayBuffer: ArrayBuffer? = null) {
        if (xLength != 0 || arrayBuffer != null) {
            this.xLength = xLength != 0 ? xLength : 1;
            this.yLength = yLength != 0 ? yLength : 1;
            this.zLength = zLength != 0 ? zLength : 1;
            const kind = volumeTypeKind(type);
            if (kind < 0) {
                this.error = "THREE.Volume: type is not supported in JavaScript.";
                return;
            }
            const buffer = arrayBuffer != null ? arrayBuffer! : new ArrayBuffer(0);
            const size = volumeElementSize(kind);
            this.data = volumeArray(kind, buffer, 0, buffer.byteLength / size);
            if (volumeArrayLength(this.data) != this.xLength * this.yLength * this.zLength) {
                this.error = "THREE.Volume: lengths are not matching arrayBuffer size.";
            }
        }
    }

    /// The voxels with values under this threshold do not appear in the
    /// slices; setting it marks every slice's geometry for update.
    get lowerThreshold(): f64 { return this._lowerThreshold; }
    set lowerThreshold(value: f64) {
        this._lowerThreshold = value;
        for (let i = 0; i < this.sliceList.length; i++) this.sliceList[i].geometryNeedsUpdate = true;
    }

    /// The voxels with values over this threshold do not appear in the slices.
    get upperThreshold(): f64 { return this._upperThreshold; }
    set upperThreshold(value: f64) {
        this._upperThreshold = value;
        for (let i = 0; i < this.sliceList.length; i++) this.sliceList[i].geometryNeedsUpdate = true;
    }

    /// Shortcut for data[access(i, j, k)].
    getData(i: i32, j: i32, k: i32): f64 {
        return volumeValue(this.data, k * this.xLength * this.yLength + j * this.xLength + i);
    }

    /// data[index] as a number (three.js reads `data[index]`).
    getValue(index: i32): f64 {
        return volumeValue(this.data, index);
    }

    /// The index in the data of the IJK coordinates.
    access(i: i32, j: i32, k: i32): i32 {
        return k * this.xLength * this.yLength + j * this.xLength + i;
    }

    /// The IJK coordinates of the voxel at `index`, as [x, y, z].
    reverseAccess(index: i32): Array<i32> {
        const z = index / (this.yLength * this.xLength);
        const y = (index - z * this.yLength * this.xLength) / this.xLength;
        const x = index - z * this.yLength * this.xLength - y * this.xLength;
        return [x, y, z];
    }

    /// Replaces every voxel by `functionToMap(value, index, data)`.
    map(functionToMap: (value: f64, index: i32, data: ArrayBufferView) => f64): Volume {
        const data = this.data;
        const length = volumeArrayLength(data);
        for (let i = 0; i < length; i++) {
            setVolumeValue(data, i, functionToMap(volumeValue(data, i), i, data));
        }
        return this;
    }

    /// The orientation of the slice normal to `axis` ("x", "y" or "z") at
    /// `RASIndex`: its access, matrix and dimensions in both systems.
    extractPerpendicularPlane(axis: string, RASIndex: i32): VolumePlane {
        let firstSpacing: f64 = 0, secondSpacing: f64 = 0, positionOffset: f64 = 0;
        const axisInIJK = new Vector3();
        const firstDirection = new Vector3();
        const secondDirection = new Vector3();
        const planeMatrix = new Matrix4().identity();
        let IJKIndexV: Vector3;
        const dimensions = new Vector3(<f64>this.xLength, <f64>this.yLength, <f64>this.zLength);
        const ras = this.RASDimensions;

        if (axis == "x") {
            axisInIJK.set(1, 0, 0);
            firstDirection.set(0, 0, -1);
            secondDirection.set(0, -1, 0);
            firstSpacing = this.spacing[this.axisOrder.indexOf("z")];
            secondSpacing = this.spacing[this.axisOrder.indexOf("y")];
            IJKIndexV = new Vector3(<f64>RASIndex, 0, 0);
            planeMatrix.multiply(new Matrix4().makeRotationY(Math.PI / 2));
            positionOffset = (<f64>(ras.length > 0 ? ras[0] : 0) - 1) / 2;
            planeMatrix.setPosition(<f64>RASIndex - positionOffset, 0, 0);
        } else if (axis == "y") {
            axisInIJK.set(0, 1, 0);
            firstDirection.set(1, 0, 0);
            secondDirection.set(0, 0, 1);
            firstSpacing = this.spacing[this.axisOrder.indexOf("x")];
            secondSpacing = this.spacing[this.axisOrder.indexOf("z")];
            IJKIndexV = new Vector3(0, <f64>RASIndex, 0);
            planeMatrix.multiply(new Matrix4().makeRotationX(-Math.PI / 2));
            positionOffset = (<f64>(ras.length > 1 ? ras[1] : 0) - 1) / 2;
            planeMatrix.setPosition(0, <f64>RASIndex - positionOffset, 0);
        } else {
            axisInIJK.set(0, 0, 1);
            firstDirection.set(1, 0, 0);
            secondDirection.set(0, -1, 0);
            firstSpacing = this.spacing[this.axisOrder.indexOf("x")];
            secondSpacing = this.spacing[this.axisOrder.indexOf("y")];
            IJKIndexV = new Vector3(0, 0, <f64>RASIndex);
            positionOffset = (<f64>(ras.length > 2 ? ras[2] : 0) - 1) / 2;
            planeMatrix.setPosition(0, 0, <f64>RASIndex - positionOffset);
        }

        if (!this.segmentation) {
            firstDirection.applyMatrix4(this.inverseMatrix).normalize();
            secondDirection.applyMatrix4(this.inverseMatrix).normalize();
            axisInIJK.applyMatrix4(this.inverseMatrix).normalize();
        }

        const plane = new VolumePlane(this);
        plane.iLength = <i32>Math.floor(Math.abs(firstDirection.dot(dimensions)));
        plane.jLength = <i32>Math.floor(Math.abs(secondDirection.dot(dimensions)));
        plane.planeWidth = Math.abs(<f64>plane.iLength * firstSpacing);
        plane.planeHeight = Math.abs(<f64>plane.jLength * secondSpacing);
        plane.matrix = planeMatrix;
        plane.IJKIndex = <i32>Math.abs(Math.round(IJKIndexV.applyMatrix4(this.inverseMatrix).dot(axisInIJK)));

        // For each IJK base axis, the first of (first, second, axis)
        // directions along it (three.js's `find`); its sign says whether
        // the access runs backwards.
        const dirs: Array<Vector3> = [firstDirection, secondDirection, axisInIJK];
        for (let a = 0; a < 3; a++) {
            let found = -1;
            for (let d = 0; d < 3; d++) {
                const c = a == 0 ? dirs[d].x : a == 1 ? dirs[d].y : dirs[d].z;
                if (Math.abs(c) > 0.9) { found = d; break; }
            }
            if (found < 0) found = a == 0 ? 0 : a == 1 ? 1 : 2;   // oblique: three.js fails here
            plane.select[a] = found;
            const c = a == 0 ? dirs[found].x : a == 1 ? dirs[found].y : dirs[found].z;
            plane.reverse[a] = c > 0 ? 0 : 1;
        }
        return plane;
    }

    /// A slice normal to `axis` at `index` (RAS), kept in `sliceList`.
    extractSlice(axis: string, index: i32): VolumeSlice {
        const slice = new VolumeSlice(this, index, axis);
        this.sliceList.push(slice);
        return slice;
    }

    /// Repaints every slice extracted from this volume.
    repaintAllSlices(): Volume {
        for (let i = 0; i < this.sliceList.length; i++) this.sliceList[i].repaint();
        return this;
    }

    /// The minimum and maximum of the data (NaNs skipped), as [min, max];
    /// also sets `min` and `max`.
    computeMinMax(): Array<f64> {
        const mm = volumeMinMax(this.data);
        this.min = mm[0];
        this.max = mm[1];
        return [mm[0], mm[1]];
    }
}
