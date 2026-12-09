// SimplexNoise and ImprovedNoise (three/addons/math): rive . --test
// Reference values are three.js's own SimplexNoise.js and ImprovedNoise.js
// run under node with the same seeded source (Park-Miller from seed 1).

import { Tests } from "rive/test";
import { SimplexNoise } from "../three/addons/math/SimplexNoise";
import { ImprovedNoise } from "../three/addons/math/ImprovedNoise";
import { mathRandom } from "../three/addons/math/RandomFunction";

let _seed: f64 = 1;
function seeded(): f64 {
    _seed = (_seed * 16807) % 2147483647;
    return (_seed - 1) / 2147483646;
}

function near(a: f64, b: f64): bool { return Math.abs(a - b) < 1e-12; }

export class NoiseTests extends Tests {
    override run(): void {
        group("SimplexNoise", () => {
            test("seeded permutation and values match three.js", (expect) => {
                _seed = 1;
                const s = new SimplexNoise(seeded);
                expect.that(s.p.length).is(256);
                expect.that(s.perm.length).is(512);
                const p0: Array<i32> = [0, 33, 193, 117, 136, 56, 12, 173];
                for (let i = 0; i < p0.length; i++) expect.that(s.p[i]).is(p0[i]);
                for (let i = 0; i < 256; i++) expect.that(s.perm[i + 256]).is(s.p[i]);

                expect.that(near(s.noise(0.5, 0.25), -0.5041107357082042)).is(true);
                expect.that(near(s.noise(1.7, -3.2), 0.22106026037362222)).is(true);
                expect.that(near(s.noise(12.34, 56.78), 0.5097582604571798)).is(true);
                expect.that(near(s.noise(-7.1, 0.9), 0.4179169875845359)).is(true);
                expect.that(near(s.noise(100.5, -200.25), 0.6069844350306469)).is(true);

                expect.that(near(s.noise3d(0.5, 0.25, 0.1), -0.13363020808307607)).is(true);
                expect.that(near(s.noise3d(1.7, -3.2, 2.2), -0.15653582604115213)).is(true);
                expect.that(near(s.noise3d(12.34, 56.78, -9.1), -0.8569874906379967)).is(true);
                expect.that(near(s.noise3d(-7.1, 0.9, 3.3), -0.5387589285925929)).is(true);

                expect.that(near(s.noise4d(0.5, 0.25, 0.1, 0.7), 0.3971203626594371)).is(true);
                expect.that(near(s.noise4d(1.7, -3.2, 2.2, -0.4), 0.14244343134633203)).is(true);
                expect.that(near(s.noise4d(12.34, 56.78, -9.1, 4.4), -0.10821826296021422)).is(true);
                expect.that(near(s.noise4d(-7.1, 0.9, 3.3, 8.8), -0.17862950866631047)).is(true);
            });

            test("range: within [-1, 1], spread over most of it", (expect) => {
                _seed = 1;
                const s = new SimplexNoise(seeded);
                let mn: f64 = 1e9, mx: f64 = -1e9;
                for (let i = 0; i < 20000; i++) {
                    const v = s.noise(<f64>i * 0.137, <f64>i * 0.071);
                    mn = Math.min(mn, v); mx = Math.max(mx, v);
                }
                // three.js: -0.9978620709695022 .. 0.9963535999434615
                expect.that(near(mn, -0.9978620709695022)).is(true);
                expect.that(near(mx, 0.9963535999434615)).is(true);
                let mn3: f64 = 1e9, mx3: f64 = -1e9, mn4: f64 = 1e9, mx4: f64 = -1e9;
                for (let i = 0; i < 5000; i++) {
                    const a = <f64>i * 0.173, b = <f64>i * 0.057, c = <f64>i * 0.311;
                    const v3 = s.noise3d(a, b, c), v4 = s.noise4d(a, b, c, <f64>i * 0.029);
                    mn3 = Math.min(mn3, v3); mx3 = Math.max(mx3, v3);
                    mn4 = Math.min(mn4, v4); mx4 = Math.max(mx4, v4);
                }
                expect.that(mn3).greaterThanOrEqual(-1);
                expect.that(mx3).lessThanOrEqual(1);
                expect.that(mn4).greaterThanOrEqual(-1);
                expect.that(mx4).lessThanOrEqual(1);
                expect.that(mx3 - mn3).greaterThan(1);
                expect.that(mx4 - mn4).greaterThan(0.8);
            });

            test("the default source is Math.random; dot helpers", (expect) => {
                const s = new SimplexNoise();
                for (let i = 0; i < 256; i++) {
                    expect.that(s.p[i]).greaterThanOrEqual(0);
                    expect.that(s.p[i]).lessThan(256);
                }
                const v = s.noise(0.3, 0.7);
                expect.that(v >= -1 && v <= 1).is(true);
                expect.that(mathRandom() < 1).is(true);
                expect.that(s._dot([1, -1, 0], 2, 3)).is(-1);
                expect.that(s._dot3([1, 0, -1], 2, 3, 4)).is(-2);
                expect.that(s._dot4([0, 1, 1, -1], 2, 3, 4, 5)).is(2);
                // Same seed, same noise.
                _seed = 7;
                const a = new SimplexNoise(seeded);
                _seed = 7;
                const b = new SimplexNoise(seeded);
                expect.that(a.noise3d(1.1, 2.2, 3.3)).is(b.noise3d(1.1, 2.2, 3.3));
            });
        });

        group("ImprovedNoise", () => {
            test("values match three.js", (expect) => {
                const p = new ImprovedNoise();
                expect.that(near(p.noise(0.5, 0.25, 0.1), -0.0808091015625)).is(true);
                expect.that(near(p.noise(1.7, -3.2, 2.2), 0.17872393961308153)).is(true);
                expect.that(near(p.noise(12.34, 56.78, -9.1), 0.06537974326536211)).is(true);
                expect.that(near(p.noise(-7.1, 0.9, 3.3), -0.30192111501173735)).is(true);
                expect.that(near(p.noise(3.14159, 2.71828, 1.41421), -0.1801218270322426)).is(true);
                expect.that(near(p.noise(100.5 / 25, 37.0 / 25, 76.2), -0.2086924522387451)).is(true);
            });

            test("zero at integer lattice points, bounded, continuous", (expect) => {
                const p = new ImprovedNoise();
                for (let x = -3; x <= 3; x++) {
                    for (let y = -3; y <= 3; y++) {
                        for (let z = 0; z <= 300; z += 75) {
                            expect.that(p.noise(<f64>x, <f64>y, <f64>z)).is(0);
                        }
                    }
                }
                let mn: f64 = 1e9, mx: f64 = -1e9;
                for (let i = 0; i < 4000; i++) {
                    const v = p.noise(<f64>i * 0.113, <f64>i * 0.037, <f64>i * 0.071);
                    mn = Math.min(mn, v); mx = Math.max(mx, v);
                }
                expect.that(mn).greaterThanOrEqual(-1.1);
                expect.that(mx).lessThanOrEqual(1.1);
                expect.that(mx - mn).greaterThan(0.8);
                // Close points, close values.
                const d = Math.abs(p.noise(5.5, 6.5, 7.5) - p.noise(5.5001, 6.5, 7.5));
                expect.that(d).lessThan(0.001);
            });
        });
    }
}
