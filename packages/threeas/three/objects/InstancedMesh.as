// three.js InstancedMesh: `count` copies of a mesh in one draw, each with
// its own matrix (setMatrixAt) and optional colour (setColorAt). Set
// `instanceMatrix.needsUpdate = true` (and instanceColor's) after changes.
// setMorphAt gives each instance its own morph target weights (in
// `morphTexture`, a row per instance; set `morphTexture.needsUpdate = true`
// after changes, as three.js).

import { Object3D } from "../core/Object3D";
import { Event } from "../core/EventDispatcher";
import { Mesh } from "./Mesh";
import { BufferGeometry } from "../core/BufferGeometry";
import { InstancedBufferAttribute } from "../core/InstancedBufferAttribute";
import { Material } from "../materials/Material";
import { MeshBasicMaterial } from "../materials/MeshBasicMaterial";
import { Matrix4 } from "../math/Matrix4";
import { Color } from "../math/Color";
import { Box3 } from "../math/Box3";
import { Sphere } from "../math/Sphere";
import { Raycaster, Intersection } from "../core/Raycaster";
import { raycastInstancedMesh } from "./raycasting";
import { Dynamic } from "rive/dynamic";
import { JSONMeta } from "../core/JSON";
import { DataTexture } from "../textures/DataTexture";
import { RedFormat, FloatType } from "../constants";

export class InstancedMesh extends Mesh {
    readonly isInstancedMesh: bool = true;
    instanceMatrix: InstancedBufferAttribute;
    instanceColor: InstancedBufferAttribute? = null;
    /// Instances drawn (at most the count given to the constructor).
    count: i32;
    /// Bounds of every instance (computeBoundingBox/Sphere), for culling.
    boundingBox: Box3? = null;
    boundingSphere: Sphere? = null;
    /// Per-instance morph weights: a FloatType RedFormat DataTexture,
    /// (targets + 1) x count texels, row i holding instance i's base
    /// influence then its weights (setMorphAt makes it).
    morphTexture: DataTexture? = null;
    /// Draws only the instances in view, and into a shadow map only those
    /// its light sees. BatchedMesh's name for it: three.js culls an
    /// InstancedMesh whole. Instances are drawn in runs of consecutive ones,
    /// so give neighbours in space neighbouring indices.
    perObjectFrustumCulled: bool = false;
    /// Added to each instance's radius then (world units), for a vertex
    /// shader that moves vertices.
    instanceCullMargin: f64 = 0;
    private spheres: Float32Array = new Float32Array(0);
    private spheresVersion: i32 = -1;

    constructor(geometry: BufferGeometry, material: Material = new MeshBasicMaterial(), count: i32 = 1) {
        super(geometry, material);
        this.type = "InstancedMesh";
        this.count = count;
        const m = new Float32Array(count * 16);
        for (let i = 0; i < count; i++) {
            m[i * 16] = 1; m[i * 16 + 5] = 1; m[i * 16 + 10] = 1; m[i * 16 + 15] = 1;
        }
        this.instanceMatrix = new InstancedBufferAttribute(m, 16);
        this.frustumCulled = true;
    }

    override toJSONObject(object: Dynamic, meta: JSONMeta): void {
        super.toJSONObject(object, meta);
        object.set("count", Dynamic.fromNumber(<f64>this.count));
        object.set("instanceMatrix", this.instanceMatrix.toJSON());
        const color = this.instanceColor;
        if (color != null) object.set("instanceColor", color.toJSON());
    }

    getMatrixAt(index: i32, matrix: Matrix4): void {
        const a = this.instanceMatrix.array, e = matrix.elements;
        for (let k = 0; k < 16; k++) e[k] = a[index * 16 + k];
    }

    setMatrixAt(index: i32, matrix: Matrix4): void {
        const a = this.instanceMatrix.array, e = matrix.elements;
        for (let k = 0; k < 16; k++) a[index * 16 + k] = e[k];
    }

    getColorAt(index: i32, color: Color): void {
        const c = this.instanceColor;
        if (c == null) return;
        color.setRGB(c.array[index * 3], c.array[index * 3 + 1], c.array[index * 3 + 2]);
    }

    /// Creates `instanceColor` (white) on first use.
    setColorAt(index: i32, color: Color): void {
        let c = this.instanceColor;
        if (c == null) {
            const a = new Float32Array(this.instanceMatrix.count * 3);
            a.fill(1);
            c = new InstancedBufferAttribute(a, 3);
            this.instanceColor = c;
        }
        c.array[index * 3] = <f32>color.r;
        c.array[index * 3 + 1] = <f32>color.g;
        c.array[index * 3 + 2] = <f32>color.b;
    }

    /// Copies instance `index`'s morph weights into `object`'s
    /// morphTargetInfluences.
    getMorphAt(index: i32, object: Mesh): void {
        const t = this.morphTexture;
        if (t == null) return;
        const objectInfluences = object.morphTargetInfluences;
        const array = t.data as Float32Array;
        const len = objectInfluences.length + 1;
        const dataIndex = index * len + 1;
        for (let i = 0; i < objectInfluences.length; i++) objectInfluences[i] = array[dataIndex + i];
    }

    /// Sets instance `index`'s morph weights from `object`'s
    /// morphTargetInfluences (making `morphTexture` on first use).
    setMorphAt(index: i32, object: Mesh): void {
        const objectInfluences = object.morphTargetInfluences;
        const len = objectInfluences.length + 1;
        let t = this.morphTexture;
        if (t == null) {
            t = new DataTexture(new Float32Array(len * this.instanceMatrix.count), <u32>len,
                <u32>this.instanceMatrix.count, RedFormat, FloatType);
            this.morphTexture = t;
        }
        const array = t.data as Float32Array;
        let morphInfluencesSum: f64 = 0;
        for (let i = 0; i < objectInfluences.length; i++) morphInfluencesSum += objectInfluences[i];
        const morphBaseInfluence = this.geometry.morphTargetsRelative ? 1 : 1 - morphInfluencesSum;
        const dataIndex = len * index;
        array[dataIndex] = <f32>morphBaseInfluence;
        for (let i = 0; i < objectInfluences.length; i++) array[dataIndex + 1 + i] = <f32>objectInfluences[i];
    }

    computeBoundingBox(): void {
        let box = this.boundingBox;
        if (box == null) {
            box = new Box3();
            this.boundingBox = box;
        }
        const geometry = this.geometry;
        if (geometry.boundingBox == null) geometry.computeBoundingBox();
        box.makeEmpty();
        for (let i = 0; i < this.count; i++) {
            this.getMatrixAt(i, _m);
            _box.copy(geometry.boundingBox!).applyMatrix4(_m);
            box.union(_box);
        }
    }

    computeBoundingSphere(): void {
        let sphere = this.boundingSphere;
        if (sphere == null) {
            sphere = new Sphere();
            this.boundingSphere = sphere;
        }
        const geometry = this.geometry;
        if (geometry.boundingSphere == null) geometry.computeBoundingSphere();
        sphere.makeEmpty();
        for (let i = 0; i < this.count; i++) {
            this.getMatrixAt(i, _m);
            _sphere.copy(geometry.boundingSphere!).applyMatrix4(_m);
            sphere.union(_sphere);
        }
    }

    /// Every instance's bounding sphere before matrixWorld, x y z radius
    /// each (a radius below 0: scaled to nothing), kept until the matrices
    /// change.
    instanceSpheres(): Float32Array {
        const n = this.instanceMatrix.count;
        const version = this.instanceMatrix.version;
        if (this.spheres.length == n * 4 && this.spheresVersion == version) return this.spheres;
        if (this.spheres.length != n * 4) this.spheres = new Float32Array(n * 4);
        this.spheresVersion = version;
        const geometry = this.geometry;
        if (geometry.boundingSphere == null) geometry.computeBoundingSphere();
        const bounds = geometry.boundingSphere!;
        const out = this.spheres;
        for (let i = 0; i < n; i++) {
            this.getMatrixAt(i, _m);
            _sphere.copy(bounds).applyMatrix4(_m);
            const c = _sphere.center;
            out[i * 4] = <f32>c.x; out[i * 4 + 1] = <f32>c.y; out[i * 4 + 2] = <f32>c.z;
            out[i * 4 + 3] = _sphere.radius > 0 ? <f32>_sphere.radius : -1;
        }
        return out;
    }

    override raycast(raycaster: Raycaster, intersects: Array<Intersection>): bool {
        raycastInstancedMesh(this, raycaster, intersects);
        return true;
    }

    /// Dispatches "dispose" (the renderers free its instance buffers at
    /// their next render) and disposes its morphTexture, as three.js.
    dispose(): void {
        if (this.hasListeners("dispose")) this.dispatchEvent(new Event("dispose"));
        const t = this.morphTexture;
        if (t != null) {
            t.dispose();
            this.morphTexture = null;
        }
    }

    override copy(source: Object3D, recursive: bool = true): Object3D {
        super.copy(source, recursive);
        if (source instanceof InstancedMesh) {
            const s = source as InstancedMesh;
            this.instanceMatrix.copy(s.instanceMatrix);
            const ic = s.instanceColor;
            if (ic != null) this.instanceColor = ic.clone() as InstancedBufferAttribute;
            this.count = s.count;
            this.perObjectFrustumCulled = s.perObjectFrustumCulled;
            this.instanceCullMargin = s.instanceCullMargin;
            const mt = s.morphTexture;
            if (mt != null) this.morphTexture = new DataTexture((mt.data as Float32Array).slice(0), mt.dataWidth,
                mt.dataHeight, RedFormat, FloatType);
        }
        return this;
    }

    override clone(recursive: bool = true): Object3D {
        return new InstancedMesh(this.geometry, this.material, this.count).copy(this, recursive);
    }
}

const _m: Matrix4 = new Matrix4();
const _box: Box3 = new Box3();
const _sphere: Sphere = new Sphere();
