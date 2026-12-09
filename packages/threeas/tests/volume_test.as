// NRRDLoader, Volume, VolumeSlice and VolumeRenderShader1: rive . --test
// (fixtures from tools/make_nrrd_samples.py).

import { Tests } from "rive/test";
import * as THREE from "../three/Three";
import {
    NRRDLoader, NRRDHeader, parseNRRDHeader, decodeNRRD, buildNRRDFromDecoded,
} from "../three/addons/loaders/NRRDLoader";
import { Volume, VolumePlane } from "../three/addons/misc/Volume";
import { VolumeSlice } from "../three/addons/misc/VolumeSlice";
import { VolumeRenderShader1 } from "../three/addons/shaders/VolumeShader";
import { gunzipSync, decompressSync } from "../three/addons/libs/fflate";
import { ShaderMaterial } from "../three/materials/ShaderMaterial";

function near(a: f64, b: f64): bool { return Math.abs(a - b) < 1e-9; }

/// The matrix's elements (column-major) against `rowMajor` (as `set` takes them).
function matrixIs(m: THREE.Matrix4, rowMajor: Array<f64>): bool {
    const e = m.elements;
    for (let r = 0; r < 4; r++) {
        for (let c = 0; c < 4; c++) {
            if (!near(e[c * 4 + r], rowMajor[r * 4 + c])) return false;
        }
    }
    return true;
}

function offsetOf(m: ShaderMaterial, name: string): i32 {
    const keys = m.uniforms.keys();
    let size = 0;
    for (let i = 0; i < keys.length; i++) {
        const u = m.uniforms.get(keys[i]);
        if (u.size() == 0) continue;
        const a = u.align();
        size = (size + a - 1) / a * a;
        if (keys[i] == name) return size;
        size += u.size();
    }
    return -1;
}

function doubled(value: f64, _index: i32, _data: ArrayBufferView): f64 { return value * 2; }

/// A 4 x 3 x 2 uchar volume, voxel i = i, spacing (2, 1, 0.5).
function rawUchar(bytes: ArrayBuffer?): Volume? {
    if (bytes == null) return null;
    return new NRRDLoader().parse(bytes!);
}

export class VolumeTests extends Tests {
    override run(): void {
        group("NRRDLoader", () => {
            test("raw uchar: header, sizes, spacings, matrices, range", (expect) => {
                const v = rawUchar(this.blob("nrrd_raw_uchar"));
                if (v == null) return;
                const h = v.header!;
                expect.that(h.isNrrd).is(true);
                expect.that(h.type).is("unsigned char");
                expect.that(h.encoding).is("raw");
                expect.that(h.dim).is(3);
                expect.that(h.fields.get("kinds")).is("domain domain domain");
                expect.that(v.data instanceof Uint8Array).is(true);
                expect.that(v.data.byteLength).is(24);
                expect.that(v.xLength).is(4);
                expect.that(v.yLength).is(3);
                expect.that(v.zLength).is(2);
                expect.that(v.dimensions.join(",")).is("4,3,2");
                // No space directions: the identity scaled by the spacings.
                expect.that(v.spacing[0]).is(2);
                expect.that(v.spacing[1]).is(1);
                expect.that(v.spacing[2]).is(0.5);
                expect.that(v.axisOrder.join(",")).is("x,y,z");
                expect.that(matrixIs(v.matrix, [2, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0.5, 0, 0, 0, 0, 1])).is(true);
                expect.that(matrixIs(v.inverseMatrix, [0.5, 0, 0, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1])).is(true);
                expect.that(v.RASDimensions.join(",")).is("8,3,1");
                expect.that(v.min).is(0);
                expect.that(v.max).is(23);
                expect.that(v.windowLow).is(0);
                expect.that(v.windowHigh).is(23);
                expect.that(v.lowerThreshold).is(0);
                expect.that(v.upperThreshold).is(23);
                expect.that(v.getData(1, 2, 1)).is(21);
            });
            test("gzip float, left-posterior-superior directions", (expect) => {
                const bytes = this.blob("nrrd_gzip_float");
                if (bytes == null) return;
                const v = new NRRDLoader().parse(bytes!)!;
                expect.that(v.data instanceof Float32Array).is(true);
                expect.that(v.getValue(0)).is(-3);
                expect.that(v.getData(2, 2, 2)).is(10);
                expect.that(v.min).is(-3);
                expect.that(v.max).is(10);
                expect.that(v.spacing[0]).is(2);
                expect.that(v.spacing[1]).is(3);
                expect.that(v.spacing[2]).is(1);
                // LPS flips x and y: diag(-1, -1, 1) x (2, -3, 1).
                expect.that(matrixIs(v.matrix, [-2, 0, 0, 0, 0, 3, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])).is(true);
                expect.that(v.RASDimensions.join(",")).is("6,9,3");
                expect.that(v.header!.space).is("left-posterior-superior");
                expect.that(v.header!.space_origin.join("|")).is("-10.5|20|30.25");
            });
            test("gzip big-endian short (byte-swapped)", (expect) => {
                const bytes = this.blob("nrrd_gzip_short_be");
                if (bytes == null) return;
                const v = new NRRDLoader().parse(bytes!)!;
                expect.that(v.data instanceof Int16Array).is(true);
                expect.that(v.getValue(0)).is(-4000);
                expect.that(v.getData(1, 1, 1)).is(3000);
                expect.that(v.min).is(-4000);
                expect.that(v.max).is(3000);
            });
            test("raw ushort with permuted axes, left-anterior-superior", (expect) => {
                const bytes = this.blob("nrrd_raw_ushort_perm");
                if (bytes == null) return;
                const v = new NRRDLoader().parse(bytes!)!;
                expect.that(v.data instanceof Uint16Array).is(true);
                expect.that(v.axisOrder.join(",")).is("y,z,x");
                expect.that(v.spacing[0]).is(2);
                expect.that(v.spacing[1]).is(3);
                expect.that(v.spacing[2]).is(1);
                expect.that(matrixIs(v.matrix, [0, 0, -1, 0, 2, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 1])).is(true);
                expect.that(v.RASDimensions.join(",")).is("2,6,6");
                expect.that(v.min).is(100);
                expect.that(v.max).is(111);
            });
            test("ascii double", (expect) => {
                const bytes = this.blob("nrrd_ascii_double");
                if (bytes == null) return;
                const v = new NRRDLoader().parse(bytes!)!;
                expect.that(v.data instanceof Float64Array).is(true);
                expect.that(v.getValue(0)).is(1.5);
                expect.that(v.getValue(1)).is(-2.25);
                expect.that(v.getValue(2)).is(1000);
                expect.that(v.getValue(3)).is(4);
                expect.that(v.zLength).is(1);
                expect.that(v.min).is(-2.25);
            });
            test("errors: bzip2, not NRRD, unknown type", (expect) => {
                const loader = new NRRDLoader();
                const bytes = this.blob("nrrd_bz2");
                if (bytes != null) {
                    expect.that(loader.parse(bytes!) == null).is(true);
                    expect.that(loader.error).is("THREE.NRRDLoader: Bzip is not supported");
                }
                expect.that(loader.parse(String.UTF8.encode("hello\n\nworld")) == null).is(true);
                expect.that(loader.error).is("THREE.NRRDLoader: Not an NRRD file");
                const h = new NRRDHeader();
                expect.that(parseNRRDHeader("NRRD0004\ntype: block\n", h)).is("THREE.NRRDLoader: Unsupported NRRD data type: block");
                // Header parsing: the magic anywhere, comments skipped, the last colon splits.
                const g = new NRRDHeader();
                expect.that(parseNRRDHeader("xNRRD0001\r\n#type: float\nsizes: 1  2\t3\nkey:=a:b\n", g)).is("");
                expect.that(g.isNrrd).is(true);
                expect.that(g.type).is("");
                expect.that(g.sizes.join(",")).is("1,2,3");
                expect.that(g.fields.get("key:=a")).is("b");
            });
            test("decodeNRRD (job path) matches parse; segmentation", (expect) => {
                const bytes = this.blob("nrrd_gzip_float");
                if (bytes == null) return;
                const a = new NRRDLoader().parse(bytes!)!;
                const decoded = decodeNRRD(bytes!);
                expect.that(decoded.error).is("");
                expect.that(decoded.blob != null).is(true);
                expect.that(decoded.count).is(27);
                const loader = new NRRDLoader();
                loader.setSegmentation(true);
                const b = buildNRRDFromDecoded(decoded, loader.segmentation)!;
                expect.that(b.segmentation).is(true);
                expect.that(b.min).is(a.min);
                expect.that(b.max).is(a.max);
                expect.that(b.RASDimensions.join(",")).is(a.RASDimensions.join(","));
                for (let i = 0; i < 27; i++) expect.that(b.getValue(i)).is(a.getValue(i));
            });
            test("fflate gunzipSync and decompressSync read gzip", (expect) => {
                // gzip of "hello" with a file name (FNAME).
                const gz: Array<u8> = [0x1f, 0x8b, 0x08, 0x08, 0, 0, 0, 0, 0, 0x03, 0x61, 0x00,
                    0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x07, 0x00, 0x86, 0xa6, 0x10, 0x36, 0x05, 0, 0, 0];
                const bytes = new Uint8Array(gz.length);
                for (let i = 0; i < gz.length; i++) bytes[i] = gz[i];
                expect.that(String.UTF8.decode(gunzipSync(bytes).buffer)).is("hello");
                expect.that(String.UTF8.decode(decompressSync(bytes).buffer)).is("hello");
                expect.that(gunzipSync(new Uint8Array(4)).length).is(0);
            });
        });
        group("Volume", () => {
            test("constructor, access, reverseAccess, map, computeMinMax", (expect) => {
                const buffer = new ArrayBuffer(8);
                const bytes = Uint8Array.wrap(buffer);
                for (let i = 0; i < 8; i++) bytes[i] = <u8>(i * 3);
                const v = new Volume(2, 2, 2, "uint8", buffer);
                expect.that(v.error).is("");
                expect.that(v.data instanceof Uint8Array).is(true);
                expect.that(v.access(1, 0, 1)).is(5);
                expect.that(v.reverseAccess(5).join(",")).is("1,0,1");
                expect.that(v.reverseAccess(6).join(",")).is("0,1,1");
                expect.that(v.getData(1, 1, 1)).is(21);
                v.map(doubled);
                expect.that(v.getData(1, 1, 1)).is(42);
                const mm = v.computeMinMax();
                expect.that(mm[0]).is(0);
                expect.that(mm[1]).is(42);
                expect.that(v.max).is(42);
                expect.that(new Volume(3, 1, 1, "uint8", buffer).error).is("THREE.Volume: lengths are not matching arrayBuffer size.");
                expect.that(new Volume(1, 1, 1, "int64", buffer).error).is("THREE.Volume: type is not supported in JavaScript.");
                expect.that(new Volume(2, 1, 1, "Int32", buffer).data instanceof Int32Array).is(true);
                // Without lengths: an empty 1 x 1 x 1 volume, thresholds open.
                const e = new Volume();
                expect.that(e.xLength).is(1);
                expect.that(e.lowerThreshold).is(-Infinity);
                expect.that(e.upperThreshold).is(Infinity);
            });
            test("extractPerpendicularPlane: z and x planes of a scaled volume", (expect) => {
                const v = rawUchar(this.blob("nrrd_raw_uchar"));
                if (v == null) return;
                const z: VolumePlane = v.extractPerpendicularPlane("z", 0);
                expect.that(z.iLength).is(4);
                expect.that(z.jLength).is(3);
                expect.that(z.planeWidth).is(8);
                expect.that(z.planeHeight).is(3);
                // j runs down y: access(i, 2 - j, 0).
                expect.that(z.sliceAccess(0, 0)).is(8);
                expect.that(z.sliceAccess(3, 0)).is(11);
                expect.that(z.sliceAccess(1, 2)).is(1);
                expect.that(matrixIs(z.matrix, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])).is(true);

                const x = v.extractPerpendicularPlane("x", 4);
                expect.that(x.iLength).is(2);
                expect.that(x.jLength).is(3);
                expect.that(x.planeWidth).is(1);
                expect.that(x.planeHeight).is(3);
                expect.that(x.IJKIndex).is(2);
                // access(2, 2 - j, 1 - i).
                expect.that(x.sliceAccess(0, 0)).is(22);
                expect.that(x.sliceAccess(1, 2)).is(2);
                // Rotated a quarter turn about y, at x = 4 - (8 - 1) / 2.
                const s = Math.sin(Math.PI / 2), c = Math.cos(Math.PI / 2);
                expect.that(matrixIs(x.matrix, [c, 0, s, 0.5, 0, 1, 0, 0, -s, 0, c, 0, 0, 0, 0, 1])).is(true);

                const y = v.extractPerpendicularPlane("y", 1);
                expect.that(y.iLength).is(4);
                expect.that(y.jLength).is(2);
                // access(i, 1, j).
                expect.that(y.sliceAccess(3, 1)).is(12 + 4 + 3);
            });
        });
        group("VolumeSlice", () => {
            test("extractSlice: the mesh, geometry and repaint (window and thresholds)", (expect) => {
                const v = rawUchar(this.blob("nrrd_raw_uchar"));
                if (v == null) return;
                const slice: VolumeSlice = v.extractSlice("z", 0);
                expect.that(v.sliceList.length).is(1);
                expect.that(slice.iLength).is(4);
                expect.that(slice.jLength).is(3);
                expect.that(slice.mesh.matrixAutoUpdate).is(false);
                const params = slice.geometry.parameters;
                expect.that(params.width).is(8);
                expect.that(params.height).is(3);
                const tex = slice.texture;
                expect.that(<i32>tex.dataWidth).is(4);
                expect.that(<i32>tex.dataHeight).is(3);
                expect.that(tex.flipY).is(true);
                const material = slice.mesh.material as THREE.MeshBasicMaterial;
                expect.that(material.map == tex).is(true);
                expect.that(material.transparent).is(true);
                expect.that(material.side).is(THREE.DoubleSide);
                // Window 0..23: texel (0, 0) is voxel 8 -> floor(255 * 8 / 23).
                let d = tex.data as Uint8Array;
                expect.that(<i32>d[0]).is(88);
                expect.that(<i32>d[3]).is(255);
                // Thresholds 5..20, window 4..12.
                v.lowerThreshold = 5;
                v.upperThreshold = 20;
                expect.that(slice.geometryNeedsUpdate).is(true);
                v.windowLow = 4;
                v.windowHigh = 12;
                const version = tex.version;
                v.repaintAllSlices();
                expect.that(tex.version > version).is(true);
                d = tex.data as Uint8Array;
                expect.that(<i32>d[0]).is(127);              // (0, 0): 8
                expect.that(<i32>d[3 * 4]).is(223);          // (3, 0): 11
                expect.that(<i32>d[(2 * 4) * 4]).is(0);      // (0, 2): 0, under the window
                expect.that(<i32>d[(2 * 4) * 4 + 3]).is(0);  // and under the threshold
                expect.that(<i32>d[(1 * 4 + 1) * 4]).is(31); // (1, 1): 5
                expect.that(<i32>d[(1 * 4 + 1) * 4 + 3]).is(255);
                // A new index moves the plane at the next repaint; outside the
                // data the texels are transparent black.
                slice.index = 1;
                slice.repaint();
                d = tex.data as Uint8Array;
                expect.that(<i32>d[3]).is(0);
                expect.that(slice.mesh.position.z).is(1);
            });
        });
        group("VolumeRenderShader1", () => {
            test("uniforms, defaults and layout", (expect) => {
                expect.that(VolumeRenderShader1.name).is("VolumeRenderShader1");
                expect.that(VolumeRenderShader1.shader).is("three/shaders/misc/volume");
                const m = new ShaderMaterial({ shader: VolumeRenderShader1.shader, side: THREE.BackSide });
                m.uniforms = VolumeRenderShader1.uniforms();
                expect.that(m.side).is(THREE.BackSide);
                expect.that(m.uniforms.keys().join(",")).is("u_size,u_renderstyle,u_renderthreshold,u_clim,u_data,u_cmdata");
                const size = m.uniform<THREE.Vector3>("u_size").value;
                expect.that(size.x + size.y + size.z).is(3);
                expect.that(m.uniform<f64>("u_renderstyle").value).is(0);
                expect.that(m.uniform<f64>("u_renderthreshold").value).is(0.5);
                const clim = m.uniform<THREE.Vector2>("u_clim").value;
                expect.that(clim.x).is(1);
                expect.that(clim.y).is(1);
                expect.that(m.uniform<THREE.Texture>("u_data").value instanceof THREE.Data3DTexture).is(true);
                // The WGSL struct: u_size 0, u_renderstyle 12, u_renderthreshold 16, u_clim 24.
                expect.that(offsetOf(m, "u_renderstyle")).is(12);
                expect.that(offsetOf(m, "u_renderthreshold")).is(16);
                expect.that(offsetOf(m, "u_clim")).is(24);
                // Fresh uniforms each call (three.js clones them).
                const other = VolumeRenderShader1.uniforms();
                expect.that((other.get("u_clim") as THREE.Uniform<THREE.Vector2>).value != clim).is(true);
            });
        });
    }
}
