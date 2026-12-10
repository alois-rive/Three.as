// MeshSurfaceSampler (three/addons/math/MeshSurfaceSampler): rive . --test

import { Tests } from "rive/test";
import * as THREE from "../three/Three";
import { MeshSurfaceSampler } from "../three/addons/math/MeshSurfaceSampler";

let _seed: f64 = 1;
function seeded(): f64 {
    _seed = (_seed * 16807) % 2147483647;
    return (_seed - 1) / 2147483646;
}

function near(a: f64, b: f64, eps: f64 = 1e-5): bool { return Math.abs(a - b) < eps; }

function geometryOf(positions: Array<f64>): THREE.BufferGeometry {
    const g = new THREE.BufferGeometry();
    g.setAttribute("position", new THREE.Float32BufferAttribute(positions, 3));
    return g;
}

// Two triangles in z = 0: A (0,0)-(3,0)-(0,2), area 3, and B (10,0)-(12,0)-(10,1), area 1.
function twoTriangles(): THREE.BufferGeometry {
    return geometryOf([0, 0, 0, 3, 0, 0, 0, 2, 0, 10, 0, 0, 12, 0, 0, 10, 1, 0]);
}

export class MeshSurfaceSamplerTests extends Tests {
    override run(): void {
        group("MeshSurfaceSampler", () => {
            test("an indexed plane: points on it, its normal, uvs from the position", (expect) => {
                const mesh = new THREE.Mesh(new THREE.PlaneGeometry(2, 4, 3, 5));
                const sampler = new MeshSurfaceSampler(mesh);
                expect.that(sampler.indexAttribute != null).is(true);
                sampler.build();
                expect.that(sampler.distribution!.length).is(3 * 5 * 2);
                expect.that(near(<f64>sampler.distribution![29], 8, 1e-4)).is(true);   // the total area
                const p = new THREE.Vector3(), n = new THREE.Vector3(), uv = new THREE.Vector2();
                for (let i = 0; i < 500; i++) {
                    sampler.sample(p, n, null, uv);
                    expect.that(near(p.z, 0)).is(true);
                    expect.that(Math.abs(p.x) <= 1 + 1e-6 && Math.abs(p.y) <= 2 + 1e-6).is(true);
                    expect.that(near(n.x, 0) && near(n.y, 0) && near(n.z, 1)).is(true);
                    expect.that(near(uv.x, p.x / 2 + 0.5) && near(uv.y, p.y / 4 + 0.5)).is(true);
                }
            });

            test("a box: points on its faces, normals of the face they lie on", (expect) => {
                const geometry = new THREE.BoxGeometry(1, 1, 1).toNonIndexed();
                const sampler = new MeshSurfaceSampler(new THREE.Mesh(geometry)).build();
                expect.that(sampler.indexAttribute == null).is(true);
                const p = new THREE.Vector3(), n = new THREE.Vector3();
                for (let i = 0; i < 600; i++) {
                    sampler.sample(p, n);
                    const m = Math.max(Math.abs(p.x), Math.max(Math.abs(p.y), Math.abs(p.z)));
                    expect.that(near(m, 0.5)).is(true);
                    // The normal is an axis, and the point lies on that face.
                    expect.that(near(n.length(), 1)).is(true);
                    expect.that(near(p.dot(n), 0.5)).is(true);
                }
                // Without a normal attribute: the face normal (counter-clockwise).
                const t = geometryOf([0, 0, 0, 0, 1, 0, 0, 0, 1]);
                const s2 = new MeshSurfaceSampler(new THREE.Mesh(t)).build();
                expect.that(s2.normalAttribute == null).is(true);
                s2.sample(p, n);
                expect.that(near(n.x, 1) && near(n.y, 0) && near(n.z, 0)).is(true);
                expect.that(near(p.x, 0) && p.y + p.z <= 1 + 1e-9).is(true);
            });

            test("colors and uvs are interpolated with the position", (expect) => {
                const g = geometryOf([0, 0, 0, 1, 0, 0, 0, 1, 0]);
                g.setAttribute("color", new THREE.Float32BufferAttribute([1, 0, 0, 0, 1, 0, 0, 0, 1], 3));
                g.setAttribute("uv", new THREE.Float32BufferAttribute([0, 0, 2, 0, 0, 4], 2));
                const sampler = new MeshSurfaceSampler(new THREE.Mesh(g)).build();
                const p = new THREE.Vector3(), c = new THREE.Color(), uv = new THREE.Vector2();
                for (let i = 0; i < 200; i++) {
                    sampler.sample(p, null, c, uv);
                    // Barycentric weights: red at (0,0), green at (1,0), blue at (0,1).
                    expect.that(near(c.r + c.g + c.b, 1)).is(true);
                    expect.that(near(p.x, c.g) && near(p.y, c.b)).is(true);
                    expect.that(near(uv.x, 2 * p.x) && near(uv.y, 4 * p.y)).is(true);
                }
                // A geometry without colors leaves the target alone.
                const plain = new MeshSurfaceSampler(new THREE.Mesh(geometryOf([0, 0, 0, 1, 0, 0, 0, 1, 0]))).build();
                c.setRGB(0.25, 0.5, 0.75);
                plain.sample(p, null, c);
                expect.that(c.r).is(0.25);
                expect.that(c.b).is(0.75);
            });

            test("weights: zero-weight faces are never sampled", (expect) => {
                const g = twoTriangles();
                // Weight 0 on B's vertices, 1 on A's.
                g.setAttribute("weight", new THREE.Float32BufferAttribute([1, 1, 1, 0, 0, 0], 1));
                const sampler = new MeshSurfaceSampler(new THREE.Mesh(g)).setWeightAttribute("weight").build();
                expect.that(sampler.weightAttribute != null).is(true);
                const p = new THREE.Vector3();
                for (let i = 0; i < 1000; i++) {
                    sampler.sample(p);
                    expect.that(p.x).lessThanOrEqual(3);
                }
                // Weights scale the area: A weighs 3 x 3, B 1 x 30.
                g.setAttribute("weight", new THREE.Float32BufferAttribute([1, 1, 1, 10, 10, 10], 1));
                sampler.setWeightAttribute("weight").build();
                expect.that(near(<f64>sampler.distribution![0], 9)).is(true);
                expect.that(near(<f64>sampler.distribution![1], 39)).is(true);
                // No name: by area again.
                sampler.setWeightAttribute().build();
                expect.that(sampler.weightAttribute == null).is(true);
                expect.that(near(<f64>sampler.distribution![1], 4)).is(true);
            });

            test("distribution follows the area (3 : 1)", (expect) => {
                _seed = 12345;
                const sampler = new MeshSurfaceSampler(new THREE.Mesh(twoTriangles())).setRandomGenerator(seeded).build();
                const p = new THREE.Vector3();
                const N = 8000;
                let onA = 0;
                for (let i = 0; i < N; i++) {
                    sampler.sample(p);
                    if (p.x <= 3) onA++;
                    else expect.that(p.x >= 10 && p.y >= 0 && (p.x - 10) / 2 + p.y <= 1 + 1e-6).is(true);
                }
                const ratio = <f64>onA / <f64>N;
                expect.that(ratio).greaterThan(0.72);
                expect.that(ratio).lessThan(0.78);
            });

            test("a seeded generator gives the same samples", (expect) => {
                const mesh = new THREE.Mesh(new THREE.TorusKnotGeometry(1, 0.3, 32, 8));
                const a = new MeshSurfaceSampler(mesh).setRandomGenerator(seeded).build();
                const b = new MeshSurfaceSampler(mesh).setRandomGenerator(seeded).build();
                const pa: Array<f64> = [], pb: Array<f64> = [];
                const p = new THREE.Vector3(), n = new THREE.Vector3();
                _seed = 42;
                for (let i = 0; i < 50; i++) { a.sample(p, n); pa.push(p.x); pa.push(p.y); pa.push(n.z); }
                _seed = 42;
                for (let i = 0; i < 50; i++) { b.sample(p, n); pb.push(p.x); pb.push(p.y); pb.push(n.z); }
                for (let i = 0; i < pa.length; i++) expect.that(pa[i]).is(pb[i]);
                // Another seed, other samples.
                _seed = 43;
                b.sample(p);
                expect.that(p.x == pa[0] && p.y == pa[1]).is(false);
            });

            test("binary search over the cumulative weights", (expect) => {
                const g = geometryOf([0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 0, 3, 0, 0, 0, 2, 0]);
                const s = new MeshSurfaceSampler(new THREE.Mesh(g)).build();
                // Areas 1, 2, 3: cumulative 1, 3, 6.
                expect.that(near(<f64>s.distribution![2], 6)).is(true);
                expect.that(s._binarySearch(0)).is(0);
                expect.that(s._binarySearch(0.99)).is(0);
                expect.that(s._binarySearch(1)).is(1);
                expect.that(s._binarySearch(2.9)).is(1);
                expect.that(s._binarySearch(3)).is(2);
                expect.that(s._binarySearch(5.99)).is(2);
            });
        });
    }
}
