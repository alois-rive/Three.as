// three.js's examples/jsm/loaders/NRRDLoader.js: NRRD volumes (the
// "nearly raw raster data" format, http://teem.sourceforge.net/nrrd/) to a
// Volume. Encodings raw, gzip (gz), ascii / text / txt and hex (as three.js
// reads it: whitespace-separated hexadecimal numbers); bzip2 and detached
// data files are not supported. Types: (un)signed char, short, int, float,
// double under NRRD's names (three.js's list).
//
//     const volume = new NRRDLoader(context).load("stent");   // a BlobAsset
//     // or, decoded in a Rive job off the main lane:
//     new NRRDLoader(context).loadAsync("stent").then<void>(...);
//
// Differences: `parse` returns null and sets `error` where three.js throws;
// `endian: big` data is byte-swapped (three.js ignores the field and reads
// little-endian); the header is a typed NRRDHeader (three.js's plain
// object: other fields are in `fields`).

import { Context } from "rive/host";
import { Jobs } from "rive/jobs";
import { Promise } from "rive/promise";
import { Blob } from "rive/shared";
import { Loader } from "../../loaders/Loader";
import { LoadingManager } from "../../loaders/LoadingManager";
import { fetchBytes } from "../../loaders/FileLoader";
import { Matrix4 } from "../../math/Matrix4";
import { Vector3 } from "../../math/Vector3";
import { gunzipSync } from "../libs/fflate";
import {
    Volume, volumeArray, newVolumeArray, volumeElementSize, volumeArrayLength, volumeArrayKind, volumeMinMax,
    setVolumeValue, VOLUME_UINT8, VOLUME_INT8, VOLUME_INT16, VOLUME_UINT16, VOLUME_INT32, VOLUME_UINT32,
    VOLUME_FLOAT32, VOLUME_FLOAT64,
} from "../misc/Volume";

/// The parsed NRRD header (three.js's headerObject).
export class NRRDHeader {
    isNrrd: bool = false;
    /// The `type` field as written, and the typed array it reads as
    /// (VOLUME_* from misc/Volume; three.js's `__array`).
    type: string = "";
    arrayType: i32 = -1;
    endian: string = "";
    encoding: string = "";
    /// `dimension`.
    dim: i32 = 0;
    sizes: Array<i32> = [];
    space: string = "";
    /// `space origin`'s components, as strings (as three.js keeps them).
    space_origin: Array<string> = [];
    /// `space directions` (or the identity scaled by `spacings`).
    vectors: Array<Array<f64>> = [];
    spacings: Array<f64> = [];
    /// Every other field, by name.
    fields: Map<string, string> = new Map<string, string>();
}

/// The typed array kind of an NRRD `type` (three.js's list), -1 unknown.
export function nrrdArrayType(type: string): i32 {
    if (type == "uchar" || type == "unsigned char" || type == "uint8" || type == "uint8_t") return VOLUME_UINT8;
    if (type == "signed char" || type == "int8" || type == "int8_t") return VOLUME_INT8;
    if (type == "short" || type == "short int" || type == "signed short" || type == "signed short int"
        || type == "int16" || type == "int16_t") return VOLUME_INT16;
    if (type == "ushort" || type == "unsigned short" || type == "unsigned short int" || type == "uint16"
        || type == "uint16_t") return VOLUME_UINT16;
    if (type == "int" || type == "signed int" || type == "int32" || type == "int32_t") return VOLUME_INT32;
    if (type == "uint" || type == "unsigned int" || type == "uint32" || type == "uint32_t") return VOLUME_UINT32;
    if (type == "float") return VOLUME_FLOAT32;
    if (type == "double") return VOLUME_FLOAT64;
    return -1;
}

function splitWhitespace(s: string): Array<string> {
    const out: Array<string> = [];
    let cur = "";
    for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i);
        if (c == 32 || (c >= 9 && c <= 13)) {
            if (cur.length > 0) { out.push(cur); cur = ""; }
        } else {
            cur += s.charAt(i);
        }
    }
    if (cur.length > 0) out.push(cur);
    return out;
}

/// JavaScript's parseInt(s, 10) / parseFloat(s): NaN when nothing parses.
function jsParseInt(s: string): f64 {
    const v = parseFloat(s);
    return isNaN(v) ? NaN : (v < 0 ? Math.ceil(v) : Math.floor(v));
}

/// Parses the header text into `h` (three.js's parseHeader); an error
/// message, or "".
export function parseNRRDHeader(header: string, h: NRRDHeader): string {
    const lines = header.split("\n");
    for (let li = 0; li < lines.length; li++) {
        let l = lines[li];
        if (l.length > 0 && l.charCodeAt(l.length - 1) == 13) l = l.substring(0, l.length - 1);
        if (isNrrdMagic(l)) {
            h.isNrrd = true;
            continue;
        }
        if (l.startsWith("#")) continue;
        // /^(.*):(.*)/: the last colon splits (the first group is greedy).
        const colon = l.lastIndexOf(":");
        if (colon < 0) continue;
        const field = l.substring(0, colon).trim();
        const data = l.substring(colon + 1).trim();
        if (field == "type") {
            h.arrayType = nrrdArrayType(data);
            if (h.arrayType < 0) return "THREE.NRRDLoader: Unsupported NRRD data type: " + data;
            h.type = data;
        } else if (field == "endian") {
            h.endian = data;
        } else if (field == "encoding") {
            h.encoding = data;
        } else if (field == "dimension") {
            h.dim = <i32>jsParseInt(data);
        } else if (field == "sizes") {
            const parts = splitWhitespace(data);
            h.sizes = [];
            for (let i = 0; i < parts.length; i++) {
                const v = jsParseInt(parts[i]);
                h.sizes.push(isNaN(v) ? 0 : <i32>v);
            }
        } else if (field == "space") {
            h.space = data;
        } else if (field == "space origin") {
            const open = data.indexOf("(");
            const close = data.indexOf(")", open + 1);
            h.space_origin = open >= 0 ? data.substring(open + 1, close >= 0 ? close : data.length).split(",") : [];
        } else if (field == "space directions") {
            h.vectors = [];
            let p = 0;
            while (true) {
                const open = data.indexOf("(", p);
                if (open < 0) break;
                const close = data.indexOf(")", open + 1);
                if (close < 0) break;
                const comps = data.substring(open + 1, close).split(",");
                const v: Array<f64> = [];
                for (let i = 0; i < comps.length; i++) v.push(parseFloat(comps[i].trim()));
                h.vectors.push(v);
                p = close + 1;
            }
        } else if (field == "spacings") {
            const parts = splitWhitespace(data);
            h.spacings = [];
            for (let i = 0; i < parts.length; i++) h.spacings.push(parseFloat(parts[i]));
        } else {
            h.fields.set(field, data);
        }
    }
    if (!h.isNrrd) return "THREE.NRRDLoader: Not an NRRD file";
    if (h.encoding == "bz2" || h.encoding == "bzip2") return "THREE.NRRDLoader: Bzip is not supported";
    if (h.vectors.length == 0) {
        // No space directions: the identity, scaled by the spacings.
        h.vectors = [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
        if (h.spacings.length > 0) {
            for (let i = 0; i <= 2 && i < h.spacings.length; i++) {
                if (!isNaN(h.spacings[i])) {
                    for (let j = 0; j <= 2; j++) h.vectors[i][j] *= h.spacings[i];
                }
            }
        }
    }
    return "";
}

/// /NRRD\d+/ somewhere in the line.
function isNrrdMagic(l: string): bool {
    let p = l.indexOf("NRRD");
    while (p >= 0) {
        const c = p + 4 < l.length ? l.charCodeAt(p + 4) : 0;
        if (c >= 48 && c <= 57) return true;
        p = l.indexOf("NRRD", p + 1);
    }
    return false;
}

/// three.js's parseDataAsText: whitespace-separated numbers (base 16 for
/// the hex encoding), as many as the sizes' product.
function parseDataAsText(h: NRRDHeader, data: Uint8Array): ArrayBufferView {
    let length = 1;
    for (let i = 0; i < h.sizes.length; i++) length *= h.sizes[i];
    const base = h.encoding == "hex" ? 16 : 10;
    const isFloat = h.arrayType == VOLUME_FLOAT32 || h.arrayType == VOLUME_FLOAT64;
    const result = newVolumeArray(h.arrayType, length);
    let resultIndex = 0;
    let start = -1;
    const n = data.length;
    for (let i = 0; i <= n; i++) {
        const c = i < n ? <i32>data[i] : 32;
        const space = (c >= 9 && c <= 13) || c == 32;
        if (!space) {
            if (start < 0) start = i;
        } else if (start >= 0) {
            if (resultIndex < length) {
                let s = "";
                for (let k = start; k < i; k++) s += String.fromCharCode(<i32>data[k]);
                const v = isFloat ? parseFloat(s) : (base == 16 ? <f64>parseInt(s, 16) : jsParseInt(s));
                setVolumeValue(result, resultIndex, v);
            }
            resultIndex++;
            start = -1;
        }
    }
    return result;
}

/// The header and data of an NRRD file, or an error.
export class NRRDParsed {
    header: NRRDHeader = new NRRDHeader();
    headerText: string = "";
    data: ArrayBufferView = new Uint8Array(0);
    error: string = "";
}

/// Splits the header off, parses it and decodes the data (decompressed,
/// byte-swapped when big-endian) as the header's typed array.
export function parseNRRDData(bytes: Uint8Array): NRRDParsed {
    const out = new NRRDParsed();
    const length = bytes.length;
    let dataStart = -1;
    for (let i = 1; i < length; i++) {
        if (bytes[i - 1] == 10 && bytes[i] == 10) {
            // Two line breaks in a row: the header ends here.
            let s = "";
            for (let k = 0; k < i - 1; k++) s += String.fromCharCode(<i32>bytes[k]);
            out.headerText = s;
            dataStart = i + 1;
            break;
        }
    }
    if (dataStart < 0) {
        out.error = "THREE.NRRDLoader: Not an NRRD file";
        return out;
    }
    const h = out.header;
    const err = parseNRRDHeader(out.headerText, h);
    if (err.length > 0) {
        out.error = err;
        return out;
    }
    if (h.arrayType < 0) {
        out.error = "THREE.NRRDLoader: no data type";
        return out;
    }
    const raw = bytes.subarray(dataStart);
    const enc = h.encoding;
    let decoded: Uint8Array;
    if (enc.startsWith("gz")) {
        decoded = gunzipSync(raw);
        if (decoded.length == 0 && raw.length > 0) {
            out.error = "THREE.NRRDLoader: invalid gzip data";
            return out;
        }
    } else if (enc == "ascii" || enc == "text" || enc == "txt" || enc == "hex") {
        out.data = parseDataAsText(h, raw);
        return out;
    } else if (enc == "raw") {
        decoded = raw.slice(0);
    } else {
        out.error = "THREE.NRRDLoader: Unsupported encoding: " + enc;
        return out;
    }
    const size = volumeElementSize(h.arrayType);
    if (h.endian == "big" && size > 1) {
        // NRRD's big-endian data: swap each element's bytes.
        const n = decoded.length - decoded.length % size;
        for (let i = 0; i < n; i += size) {
            for (let j = i + size - 1, k = i; j > k; j--, k++) {
                const t = decoded[k];
                decoded[k] = decoded[j];
                decoded[j] = t;
            }
        }
    }
    out.data = volumeArray(h.arrayType, decoded.buffer, decoded.byteOffset, decoded.length / size);
    return out;
}

/// A Volume of `data` described by `header`, with its range `min`..`max`
/// (the rest of three.js's parse: windows, dimensions, axis order,
/// spacing, the IJK-to-RAS matrix and thresholds).
export function buildNRRDVolume(header: NRRDHeader, data: ArrayBufferView, min: f64, max: f64,
                                segmentation: bool): Volume {
    const volume = new Volume();
    volume.header = header;
    volume.segmentation = segmentation;
    volume.data = data;
    volume.min = min;
    volume.max = max;
    // The scalar range.
    volume.windowLow = min;
    volume.windowHigh = max;

    // The image dimensions.
    const sizes = header.sizes;
    volume.xLength = sizes.length > 0 ? sizes[0] : 1;
    volume.yLength = sizes.length > 1 ? sizes[1] : 1;
    volume.zLength = sizes.length > 2 ? sizes[2] : 1;
    volume.dimensions = [volume.xLength, volume.yLength, volume.zLength];

    // The axis order in the space directions, when it is a permutation.
    const v = header.vectors;
    let xIndex = -1, yIndex = -1, zIndex = -1;
    for (let i = 0; i < v.length; i++) {
        if (xIndex < 0 && v[i].length > 0 && v[i][0] != 0) xIndex = i;
        if (yIndex < 0 && v[i].length > 1 && v[i][1] != 0) yIndex = i;
        if (zIndex < 0 && v[i].length > 2 && v[i][2] != 0) zIndex = i;
    }
    if (xIndex != yIndex && xIndex != zIndex && yIndex != zIndex && xIndex >= 0 && yIndex >= 0 && zIndex >= 0
        && xIndex < 3 && yIndex < 3 && zIndex < 3) {
        const order: Array<string> = ["x", "y", "z"];
        order[xIndex] = "x";
        order[yIndex] = "y";
        order[zIndex] = "z";
        volume.axisOrder = order;
    } else {
        volume.axisOrder = ["x", "y", "z"];
    }

    // Spacing.
    const spacingX = vectorLength(v, 0);
    const spacingY = vectorLength(v, 1);
    const spacingZ = vectorLength(v, 2);
    volume.spacing = [spacingX, spacingY, spacingZ];

    // The IJK to RAS matrix.
    const transitionMatrix = new Matrix4();
    if (header.space == "left-posterior-superior") {
        transitionMatrix.set(
            -1, 0, 0, 0,
            0, -1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        );
    } else if (header.space == "left-anterior-superior") {
        transitionMatrix.set(
            -1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        );
    }
    const ijkToTransition = new Matrix4().set(
        comp(v, 0, 0), comp(v, 1, 0), comp(v, 2, 0), 0,
        comp(v, 0, 1), comp(v, 1, 1), comp(v, 2, 1), 0,
        comp(v, 0, 2), comp(v, 1, 2), comp(v, 2, 2), 0,
        0, 0, 0, 1,
    );
    volume.matrix = new Matrix4().multiplyMatrices(transitionMatrix, ijkToTransition);
    volume.inverseMatrix = new Matrix4();
    volume.inverseMatrix.copy(volume.matrix).invert();

    const IJKDimensions: Array<i32> = [
        <i32>Math.floor(<f64>volume.xLength * spacingX),
        <i32>Math.floor(<f64>volume.yLength * spacingY),
        <i32>Math.floor(<f64>volume.zLength * spacingZ),
    ];
    const axes: Array<string> = ["x", "y", "z"];
    const ras: Array<i32> = [];
    for (let a = 0; a < 3; a++) {
        const k = volume.axisOrder.indexOf(axes[a]);
        ras.push(k >= 0 ? IJKDimensions[k] : 0);
    }
    volume.RASDimensions = ras;

    // The default thresholds, unless already set.
    if (volume.lowerThreshold == -Infinity) volume.lowerThreshold = min;
    if (volume.upperThreshold == Infinity) volume.upperThreshold = max;
    return volume;
}

function comp(v: Array<Array<f64>>, i: i32, j: i32): f64 {
    return i < v.length && j < v[i].length ? v[i][j] : 0;
}

function vectorLength(v: Array<Array<f64>>, i: i32): f64 {
    return new Vector3(comp(v, i, 0), comp(v, i, 1), comp(v, i, 2)).length();
}

/// What `decodeNRRD` hands back from a Rive job: the header text, the data
/// (its typed array kind and length) in a shared Blob, and its range.
export class NRRDDecoded {
    headerText: string = "";
    arrayType: i32 = -1;
    count: i32 = 0;
    min: f64 = 0;
    max: f64 = 0;
    blob: Blob? = null;
    error: string = "";
}

/// Decodes an NRRD file off the main lane (the job behind loadAsync /
/// parseAsync): decompression, byte order and the data's range.
@job export function decodeNRRD(data: ArrayBuffer): NRRDDecoded {
    const out = new NRRDDecoded();
    const p = parseNRRDData(Uint8Array.wrap(data));
    if (p.error.length > 0) {
        out.error = p.error;
        return out;
    }
    out.headerText = p.headerText;
    out.arrayType = volumeArrayKind(p.data);
    out.count = volumeArrayLength(p.data);
    const mm = volumeMinMax(p.data);
    out.min = mm[0];
    out.max = mm[1];
    if (p.data.byteLength > 0) out.blob = Blob.from(p.data.buffer, p.data.byteOffset, p.data.byteLength);
    return out;
}

/// The Volume a `decodeNRRD` result describes (on the main lane).
export function buildNRRDFromDecoded(decoded: NRRDDecoded, segmentation: bool = false): Volume? {
    if (decoded.error.length > 0) return null;
    const header = new NRRDHeader();
    if (parseNRRDHeader(decoded.headerText, header).length > 0) return null;
    const data = newVolumeArray(decoded.arrayType, decoded.count);
    const blob = decoded.blob;
    if (blob != null && blob.id != 0 && decoded.count > 0) blob.readInto(0, data.buffer);
    return buildNRRDVolume(header, data, decoded.min, decoded.max, segmentation);
}

export class NRRDLoader extends Loader {
    /// Segmentation mode (see Volume.segmentation).
    segmentation: bool = false;
    /// Why the last parse failed ("" when it did not); three.js throws.
    error: string = "";

    constructor(context: Context? = null, manager: LoadingManager? = null) {
        super(context, manager);
    }

    /// The NRRD BlobAsset `name` as a Volume; null (and a log line) when it
    /// is missing or does not parse. Decodes on the main lane: a large
    /// volume belongs in `loadAsync`.
    load(name: string): Volume? {
        const context = this.context;
        const bytesAsset = context != null ? context.blob(this.path + name) : null;
        const bytes = bytesAsset != null ? bytesAsset!.toArrayBuffer() : null;
        if (bytes == null) {
            if (context != null) context.log("three: NRRDLoader: no blob asset named '" + this.path + name + "'");
            return null;
        }
        const volume = this.parse(bytes!);
        if (volume == null && context != null) context.log("three: NRRDLoader: " + this.error);
        return volume;
    }

    /// An https: url or a blob asset name, decoded in a Rive job.
    loadAsync(url: string): Promise<Volume> {
        return loadNRRDAsync(this, url);
    }

    /// As `parse`, decoding in a Rive job off the main lane.
    parseAsync(data: ArrayBuffer): Promise<Volume> {
        return parseNRRDAsync(this, data);
    }

    /// Toggles the segmentation mode.
    setSegmentation(segmentation: bool): void {
        this.segmentation = segmentation;
    }

    /// The Volume in NRRD `data`; null (with `error`) when it does not parse.
    parse(data: ArrayBuffer): Volume? {
        const p = parseNRRDData(Uint8Array.wrap(data));
        this.error = p.error;
        if (p.error.length > 0) return null;
        const mm = volumeMinMax(p.data);
        return buildNRRDVolume(p.header, p.data, mm[0], mm[1], this.segmentation);
    }
}

async function loadNRRDAsync(loader: NRRDLoader, url: string): Promise<Volume> {
    const bytes = await fetchBytes(loader, url);
    return await parseNRRDAsync(loader, bytes);
}

async function parseNRRDAsync(loader: NRRDLoader, data: ArrayBuffer): Promise<Volume> {
    const job = Jobs.run(decodeNRRD, data);
    const settled = await job.promise().settled();
    job.release();
    if (!settled.ok) return await Promise.reject<Volume>(settled.error);
    const decoded = settled.value;
    loader.error = decoded.error;
    const volume = buildNRRDFromDecoded(decoded, loader.segmentation);
    if (volume == null) return await Promise.reject<Volume>("NRRDLoader: " + decoded.error);
    return volume!;
}
