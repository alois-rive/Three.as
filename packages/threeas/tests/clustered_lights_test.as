// Clustered forward lighting (three/renderers/gpu/ClusteredLights): rive . --test

import { Tests } from "rive/test";
import { PerspectiveCamera } from "../three/cameras/PerspectiveCamera";
import { OrthographicCamera } from "../three/cameras/OrthographicCamera";
import { Light } from "../three/lights/Light";
import { PointLight } from "../three/lights/PointLight";
import { SpotLight } from "../three/lights/SpotLight";
import { Scene } from "../three/scenes/Scene";
import { Lighting } from "../three/renderers/common/Lighting";
import { ClusteredLighting } from "../three/addons/lighting/ClusteredLighting";
import { ClusteredLights, CLUSTER_BANDS, CLUSTER_TEX_WIDTH } from "../three/renderers/gpu/ClusteredLights";

export class ClusteredLightsTests extends Tests {
    override run(): void {
        group("ClusteredLights", () => {
            test("perspective log-Z slicing and exact cluster placement", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 4, 16);
                const cam = new PerspectiveCamera(60, 2, 1, 100);
                cam.position.set(0, 0, 0);
                cam.lookAt<f64>(0, 0, -1);
                cam.updateMatrixWorld(true);

                // A small point light centered on the view axis at depth 10 (geom mid of [1, 100]).
                const light = new PointLight(0xffffff, 4, 0.2, 2);
                light.position.set(0, 0, -10);
                light.updateMatrixWorld(true);

                const count = cl.build([light], cam);
                expect.that(count).is(1);
                expect.that(cl.lightCount).is(1);
                expect.that(cl.headerTexelOffset).is(4);
                expect.that(cl.sliceOfDepth(1)).is(0);
                expect.that(cl.sliceOfDepth(100)).is(15);
                // Depth 10 = sqrt(1 * 100) sits right on the boundary between slice 7 and 8.
                const midSlice = cl.sliceOfDepth(10);
                expect.that(midSlice == 7 || midSlice == 8).is(true);

                // Center tiles (3..4, 1..2, midSlice) should contain light 0; corners must be empty.
                let centerHits = 0;
                for (let cy = 1; cy <= 2; cy++) {
                    for (let cx = 3; cx <= 4; cx++) {
                        if (cl.clusterLightCount(cx, cy, midSlice) > 0) {
                            expect.that(cl.clusterLightAt(cx, cy, midSlice, 0)).is(0);
                            centerHits++;
                        }
                    }
                }
                expect.that(centerHits).greaterThan(0);
                expect.that(cl.clusterLightCount(0, 0, 0)).is(0);
                expect.that(cl.clusterLightCount(7, 3, 15)).is(0);
                expect.that(cl.totalListEntries).lessThan(32);
            });

            test("orthographic linear-Z slicing (including near <= 0)", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(4, 4, 10);
                const cam = new OrthographicCamera(-10, 10, 10, -10, -5, 15);
                cam.position.set(0, 0, 0);
                cam.updateMatrixWorld(true);

                // Light in top-right quadrant (+5, +5) at depth 5 (midpoint of [-5, 15] -> slice 5).
                const light = new PointLight(0xff8800, 2, 0.5, 2);
                light.position.set(5, 5, -5);
                light.updateMatrixWorld(true);

                expect.that(cl.build([light], cam)).is(1);
                expect.that(cl.isOrtho).is(true);
                expect.that(cl.sliceOfDepth(-5)).is(0);
                expect.that(cl.sliceOfDepth(5)).is(5);
                expect.that(cl.sliceOfDepth(15)).is(9);
                expect.that(cl.clusterLightCount(3, 3, 5)).is(1);
                expect.that(cl.clusterLightCount(0, 0, 0)).is(0);
            });

            test("asymmetric frustum (setViewOffset) and oblique near plane", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 8, 8);
                // Right half of a 200x100 full view: x in [100..200].
                const cam = new PerspectiveCamera(60, 2, 1, 100);
                cam.setViewOffset(200, 100, 100, 0, 100, 100);
                cam.updateMatrixWorld(true);
                // Perturb row 2 (oblique clipping plane, as Reflector does); rows 0, 1, 3 stay intact.
                const e = cam.projectionMatrix.elements;
                e[2] = 0.15; e[6] = -0.2;

                // At depth 10, right half spans x in [0, 10*tan(30)*2] = [0, 11.55].
                // Midpoint x = 5.77 should land near center tile cx in [3..4], cy in [3..4].
                const light = new PointLight(0xffffff, 5, 0.25, 2);
                light.position.set(5.77, 0, -10);
                light.updateMatrixWorld(true);

                expect.that(cl.build([light], cam)).is(1);
                const cz = cl.sliceOfDepth(10);
                let midHits = 0;
                for (let cy = 3; cy <= 4; cy++) {
                    for (let cx = 3; cx <= 4; cx++) {
                        if (cl.clusterLightCount(cx, cy, cz) > 0) midHits++;
                    }
                }
                expect.that(midHits).greaterThan(0);
                expect.that(cl.clusterLightCount(0, 0, cz)).is(0);
                expect.that(cl.clusterLightCount(7, 7, cz)).is(0);
            });

            test("writes each build into another band of the texture", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 4, 12);
                const cam = new PerspectiveCamera(60, 2, 1, 50);
                cam.updateMatrixWorld(true);
                const light = new PointLight(0xffffff, 5, 3, 2);
                light.position.set(0, 0, -10);
                light.updateMatrixWorld(true);
                const firsts: Array<i32> = [];
                for (let i = 0; i < CLUSTER_BANDS * 2; i++) {
                    expect.that(cl.build([light], cam)).is(1);
                    expect.that(cl.headerTexelOffset).is(4);
                    // Bands start on a row.
                    expect.that((cl.firstHeaderTexel - cl.headerTexelOffset) % CLUSTER_TEX_WIDTH).is(0);
                    firsts.push(cl.firstHeaderTexel);
                }
                for (let i = 0; i < CLUSTER_BANDS; i++) {
                    expect.that(firsts.indexOf(firsts[i])).is(i);
                    expect.that(firsts[i + CLUSTER_BANDS]).is(firsts[i]);
                }
            });

            test("culls lights behind camera, beyond far, and off-screen; handles near-plane straddle", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 4, 12);
                const cam = new PerspectiveCamera(60, 2, 1, 50);
                cam.updateMatrixWorld(true);

                const behind = new PointLight(0xffffff, 5, 2, 2);
                behind.position.set(0, 0, 5);   // behind camera (+z)
                const tooFar = new PointLight(0xffffff, 5, 2, 2);
                tooFar.position.set(0, 0, -60);
                const offLeft = new PointLight(0xffffff, 5, 1, 2);
                offLeft.position.set(-50, 0, -10);
                const zero = new PointLight(0xffffff, 0, 10, 2);
                zero.position.set(0, 0, -10);

                behind.updateMatrixWorld(true);
                tooFar.updateMatrixWorld(true);
                offLeft.updateMatrixWorld(true);
                zero.updateMatrixWorld(true);

                expect.that(cl.build([behind, tooFar, offLeft, zero], cam)).is(0);
                expect.that(cl.headerTexelOffset).is(0);

                // Near-plane straddling light (center at camera origin, radius 3 > near 1).
                const straddle = new PointLight(0xffffff, 5, 3, 2);
                straddle.position.set(0, 0, 0);
                straddle.updateMatrixWorld(true);
                expect.that(cl.build([straddle], cam)).is(1);
                expect.that(cl.clusterLightCount(4, 2, 0)).is(1);
                expect.that(cl.clusterLightCount(4, 2, 11)).is(0);
            });

            test("SpotLight tight bounding sphere and half-space cone culling", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 8, 12);
                const cam = new PerspectiveCamera(60, 1, 1, 100);
                cam.updateMatrixWorld(true);

                const scene = new Scene();
                const spot = new SpotLight(0xffffff, 20, 8, Math.PI / 10, 0.2, 2);
                spot.position.set(0, 0, -10);
                spot.target.position.set(0, 0, -18);   // pointing straight away (-z)
                scene.add(spot);
                scene.add(spot.target);
                scene.updateMatrixWorld(true);

                expect.that(cl.build([spot], cam)).is(1);
                // Slice in front of the apex (depth 5, well before z = -10) must NOT receive the spotlight.
                const beforeSlice = cl.sliceOfDepth(5);
                expect.that(cl.clusterLightCount(4, 4, beforeSlice)).is(0);
                // Slice inside the cone (depth 14) MUST receive the spotlight.
                const insideSlice = cl.sliceOfDepth(14);
                expect.that(cl.clusterLightCount(4, 4, insideSlice)).is(1);
            });

            test("scales to 500+ lights and enforces cluster/list caps cleanly", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(16, 9, 16);
                cl.maxLights = 512;
                cl.maxLightsPerCluster = 16;
                cl.maxListEntries = 4096;

                const cam = new PerspectiveCamera(60, 16.0 / 9.0, 0.5, 100);
                cam.updateMatrixWorld(true);

                const lights: Array<Light> = [];
                for (let i = 0; i < 600; i++) {
                    const p = new PointLight(0xffffff, 4, 2.0, 2);
                    const gx = <f64>(i % 20) - 9.5;
                    const gy = <f64>((i / 20) % 10) - 4.5;
                    const gz = -5.0 - <f64>(i / 200) * 10.0;
                    p.position.set(gx * 0.8, gy * 0.8, gz);
                    p.updateMatrixWorld(true);
                    lights.push(p);
                }

                const built = cl.build(lights, cam);
                expect.that(built <= 512).is(true);
                expect.that(built).greaterThan(32);
                expect.that(cl.totalListEntries <= 4096).is(true);
                // Every cluster count is <= maxLightsPerCluster and all indices are in [0, built).
                for (let cz = 0; cz < 16; cz++) {
                    for (let cy = 0; cy < 9; cy++) {
                        for (let cx = 0; cx < 16; cx++) {
                            const n = cl.clusterLightCount(cx, cy, cz);
                            expect.that(n <= 16).is(true);
                            for (let k = 0; k < n; k++) {
                                const id = cl.clusterLightAt(cx, cy, cz, k);
                                expect.that(id >= 0 && id < built).is(true);
                            }
                        }
                    }
                }
            });

            test("unbounded lights (distance == 0) with decay == 0 cover every cluster", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(4, 3, 4);
                const cam = new PerspectiveCamera(60, 1, 1, 50);
                cam.updateMatrixWorld(true);

                const inf = new PointLight(0xffffff, 1, 0, 0);
                inf.position.set(0, 0, -10);
                inf.updateMatrixWorld(true);

                expect.that(cl.build([inf], cam)).is(1);
                expect.that(cl.totalListEntries).is(4 * 3 * 4);
                expect.that(cl.clusterLightCount(0, 0, 0)).is(1);
                expect.that(cl.clusterLightCount(3, 2, 3)).is(1);
            });

            test("SpotLight apex boundary produces exact headers with no stale list slots", (expect) => {
                const cl = new ClusteredLights();
                cl.setGrid(8, 8, 8);
                const cam = new PerspectiveCamera(60, 1, 1, 100);
                cam.updateMatrixWorld(true);

                // First build with 20 lights to populate texData with non-zero indices.
                const seed: Array<Light> = [];
                for (let i = 0; i < 20; i++) {
                    const p = new PointLight(0xffffff, 4, 20, 2);
                    p.position.set(0, 0, -10);
                    p.updateMatrixWorld(true);
                    seed.push(p);
                }
                expect.that(cl.build(seed, cam)).is(20);

                // Now build with a single spotlight whose apex sits on an exact
                // slice plane with non-f32-exact coordinates.
                const scene = new Scene();
                const spot = new SpotLight(0xffffff, 10, 15, Math.PI / 6, 0.2, 2);
                const depth4 = Math.pow(100.0, 0.5);   // slice 4 boundary: 10.0
                spot.position.set(0.1234567890123, -0.9876543210987, -depth4 - 1e-8);
                spot.target.position.set(0.1234567890123, -0.9876543210987, -depth4 - 10);
                scene.add(spot);
                scene.add(spot.target);
                scene.updateMatrixWorld(true);

                expect.that(cl.build([spot], cam)).is(1);
                let hits = 0;
                for (let cz = 0; cz < 8; cz++) {
                    for (let cy = 0; cy < 8; cy++) {
                        for (let cx = 0; cx < 8; cx++) {
                            const n = cl.clusterLightCount(cx, cy, cz);
                            expect.that(n <= 1).is(true);
                            for (let k = 0; k < n; k++) {
                                expect.that(cl.clusterLightAt(cx, cy, cz, k)).is(0);
                                hits++;
                            }
                        }
                    }
                }
                expect.that(hits).greaterThan(0);
            });

            test("Lighting and ClusteredLighting defaults and settings", (expect) => {
                expect.that(new Lighting().clusterSettings() == null).is(true);
                const l = new ClusteredLighting();
                expect.that(l.isClusteredLighting).is(true);
                expect.that(l.maxLights).is(1024);
                expect.that(l.tileSize).is(32);
                expect.that(l.zSlices).is(24);
                expect.that(l.maxLightsPerCluster).is(64);
                l.tileSize = 16;
                l.zSlices = 32;
                const s = l.clusterSettings()!;
                expect.that(s.tileSize).is(16);
                expect.that(s.zSlices).is(32);
                expect.that(s.maxLights).is(1024);
                expect.that(s.maxLightsPerCluster).is(64);
            });
        });
    }
}
