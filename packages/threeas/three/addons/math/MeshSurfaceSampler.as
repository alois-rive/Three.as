// three.js examples/jsm/math/MeshSurfaceSampler.js: weighted random points
// on the surface of a mesh. `build()` is a one-time O(n) pass over the
// faces (a cumulative distribution of their areas, times an optional
// weight attribute); each `sample` is then O(log n). Indexed geometries
// are read through their index, as three.js dev.
//
//     const sampler = new MeshSurfaceSampler(surfaceMesh)
//         .setWeightAttribute("color")
//         .build();
//     sampler.sample(position, normal);   // normal, color, uv: optional (null)
//
// The random source is a `RandomFunction` (default `Math.random`).

import { Mesh } from "../../objects/Mesh";
import { BufferGeometry } from "../../core/BufferGeometry";
import { BufferAttribute, Uint32BufferAttribute } from "../../core/BufferAttribute";
import { Triangle } from "../../math/Triangle";
import { Vector2 } from "../../math/Vector2";
import { Vector3 } from "../../math/Vector3";
import { Color } from "../../math/Color";
import { RandomFunction, mathRandom } from "./RandomFunction";

const _face = new Triangle();
const _color = new Vector3();
const _uva = new Vector2(), _uvb = new Vector2(), _uvc = new Vector2();

export class MeshSurfaceSampler {
    geometry: BufferGeometry;
    randomFunction: RandomFunction = mathRandom;
    indexAttribute: Uint32BufferAttribute?;
    positionAttribute: BufferAttribute;
    normalAttribute: BufferAttribute?;
    colorAttribute: BufferAttribute?;
    uvAttribute: BufferAttribute?;
    weightAttribute: BufferAttribute? = null;
    /// Cumulative face weights (face i's entry: the total up to and including it); null before `build`.
    distribution: Float32Array? = null;

    constructor(mesh: Mesh) {
        const geometry = mesh.geometry;
        this.geometry = geometry;
        this.indexAttribute = geometry.index;
        this.positionAttribute = geometry.getAttribute("position")!;
        this.normalAttribute = geometry.getAttribute("normal");
        this.colorAttribute = geometry.getAttribute("color");
        this.uvAttribute = geometry.getAttribute("uv");
    }

    /// Weights faces by the sum of an attribute's `.x` at their vertices
    /// (faces of weight 0 are never sampled); "" (or no argument) samples
    /// by area alone. Call before `build`.
    setWeightAttribute(name: string = ""): MeshSurfaceSampler {
        this.weightAttribute = name.length > 0 ? this.geometry.getAttribute(name) : null;
        return this;
    }

    /// Prepares the distribution: call after any configuration. O(n).
    build(): MeshSurfaceSampler {
        const indexAttribute = this.indexAttribute;
        const positionAttribute = this.positionAttribute;
        const weightAttribute = this.weightAttribute;

        const totalFaces = indexAttribute != null ? (indexAttribute.count / 3) : (positionAttribute.count / 3);
        const faceWeights = new Float32Array(totalFaces);

        // Accumulate weights for each mesh face.

        for (let i = 0; i < totalFaces; i++) {
            let faceWeight: f64 = 1;

            let i0 = 3 * i;
            let i1 = 3 * i + 1;
            let i2 = 3 * i + 2;

            if (indexAttribute != null) {
                i0 = indexAttribute.getX(i0);
                i1 = indexAttribute.getX(i1);
                i2 = indexAttribute.getX(i2);
            }

            if (weightAttribute != null) {
                faceWeight = weightAttribute.getX(i0)
                    + weightAttribute.getX(i1)
                    + weightAttribute.getX(i2);
            }

            _face.a.fromBufferAttribute(positionAttribute, i0);
            _face.b.fromBufferAttribute(positionAttribute, i1);
            _face.c.fromBufferAttribute(positionAttribute, i2);
            faceWeight *= _face.getArea();

            faceWeights[i] = <f32>faceWeight;
        }

        // Store cumulative total face weights in an array, where weight index
        // corresponds to face index.

        const distribution = new Float32Array(totalFaces);
        let cumulativeTotal: f64 = 0;

        for (let i = 0; i < totalFaces; i++) {
            cumulativeTotal += <f64>faceWeights[i];
            distribution[i] = <f32>cumulativeTotal;
        }

        this.distribution = distribution;
        return this;
    }

    /// A custom random number generator (default `Math.random`).
    setRandomGenerator(randomFunction: RandomFunction): MeshSurfaceSampler {
        this.randomFunction = randomFunction;
        return this;
    }

    /// A random point on the surface into `targetPosition`, and optionally
    /// the interpolated normal (the face normal without a normal
    /// attribute), color and uv there. O(log n). Call `build` first.
    sample(targetPosition: Vector3, targetNormal: Vector3? = null, targetColor: Color? = null, targetUV: Vector2? = null): MeshSurfaceSampler {
        const faceIndex = this._sampleFaceIndex();
        return this._sampleFace(faceIndex, targetPosition, targetNormal, targetColor, targetUV);
    }

    // private

    _sampleFaceIndex(): i32 {
        const dist = this.distribution!;
        const cumulativeTotal = <f64>dist[dist.length - 1];
        const r = this.randomFunction;
        return this._binarySearch(r() * cumulativeTotal);
    }

    _binarySearch(x: f64): i32 {
        const dist = this.distribution!;
        let start = 0;
        let end = dist.length - 1;

        let index = -1;

        while (start <= end) {
            const mid = (start + end + 1) >> 1;   // Math.ceil((start + end) / 2)

            if (mid == 0 || <f64>dist[mid - 1] <= x && <f64>dist[mid] > x) {
                index = mid;
                break;
            } else if (x < <f64>dist[mid]) {
                end = mid - 1;
            } else {
                start = mid + 1;
            }
        }

        return index;
    }

    _sampleFace(faceIndex: i32, targetPosition: Vector3, targetNormal: Vector3? = null, targetColor: Color? = null, targetUV: Vector2? = null): MeshSurfaceSampler {
        const r = this.randomFunction;
        let u = r();
        let v = r();

        if (u + v > 1) {
            u = 1 - u;
            v = 1 - v;
        }

        // get the vertex attribute indices
        const indexAttribute = this.indexAttribute;
        let i0 = faceIndex * 3;
        let i1 = faceIndex * 3 + 1;
        let i2 = faceIndex * 3 + 2;
        if (indexAttribute != null) {
            i0 = indexAttribute.getX(i0);
            i1 = indexAttribute.getX(i1);
            i2 = indexAttribute.getX(i2);
        }

        _face.a.fromBufferAttribute(this.positionAttribute, i0);
        _face.b.fromBufferAttribute(this.positionAttribute, i1);
        _face.c.fromBufferAttribute(this.positionAttribute, i2);

        targetPosition
            .set(0, 0, 0)
            .addScaledVector(_face.a, u)
            .addScaledVector(_face.b, v)
            .addScaledVector(_face.c, 1 - (u + v));

        if (targetNormal != null) {
            const normalAttribute = this.normalAttribute;
            if (normalAttribute != null) {
                _face.a.fromBufferAttribute(normalAttribute, i0);
                _face.b.fromBufferAttribute(normalAttribute, i1);
                _face.c.fromBufferAttribute(normalAttribute, i2);
                targetNormal.set(0, 0, 0).addScaledVector(_face.a, u).addScaledVector(_face.b, v).addScaledVector(_face.c, 1 - (u + v)).normalize();
            } else {
                _face.getNormal(targetNormal);
            }
        }

        const colorAttribute = this.colorAttribute;
        if (targetColor != null && colorAttribute != null) {
            _face.a.fromBufferAttribute(colorAttribute, i0);
            _face.b.fromBufferAttribute(colorAttribute, i1);
            _face.c.fromBufferAttribute(colorAttribute, i2);

            _color
                .set(0, 0, 0)
                .addScaledVector(_face.a, u)
                .addScaledVector(_face.b, v)
                .addScaledVector(_face.c, 1 - (u + v));

            targetColor.r = _color.x;
            targetColor.g = _color.y;
            targetColor.b = _color.z;
        }

        const uvAttribute = this.uvAttribute;
        if (targetUV != null && uvAttribute != null) {
            _uva.set(uvAttribute.getX(i0), uvAttribute.getY(i0));
            _uvb.set(uvAttribute.getX(i1), uvAttribute.getY(i1));
            _uvc.set(uvAttribute.getX(i2), uvAttribute.getY(i2));
            targetUV.set(0, 0).addScaledVector(_uva, u).addScaledVector(_uvb, v).addScaledVector(_uvc, 1 - (u + v));
        }

        return this;
    }
}
