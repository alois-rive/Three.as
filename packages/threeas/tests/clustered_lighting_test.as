// ClusteredLighting (three/addons/lighting/ClusteredLighting) and its CPU
// half (three/renderers/gpu/Clusters): rive . --test. The GPU half (the
// build pass and three.wgsl's lookups) is checked by rendering the
// gallery's LightsClustered example against the plain path.

import { Tests } from "rive/test";
import { Lighting } from "../three/renderers/common/Lighting";
import { ClusteredLighting } from "../three/addons/lighting/ClusteredLighting";
import {
    ClusterGrid, isClusteredLight, boundingSphereCenter, boundingSphereRadius, MAX_CLUSTERED_LIGHTS,
    MAX_CLUSTER_Z_SLICES, CLUSTER_BOUND_WORDS, CLUSTER_LIGHT_WORDS, CLUSTER_INPUT_WIDTH, CLUSTER_INPUT_ROWS,
    CLUSTER_BUILD_BYTES,
} from "../three/renderers/gpu/Clusters";
import { PointLight } from "../three/lights/PointLight";
import { SpotLight } from "../three/lights/SpotLight";
import { DirectionalLight } from "../three/lights/DirectionalLight";
import { PerspectiveCamera } from "../three/cameras/PerspectiveCamera";
import { Vector3 } from "../three/math/Vector3";

function near(a: f64, b: f64): bool {
    return Math.abs(a - b) < 1e-4;
}

function camera(): PerspectiveCamera {
    // At the origin, looking down -z.
    const c = new PerspectiveCamera(50, 1, 1, 100);
    c.updateMatrixWorld();
    c.updateProjectionMatrix();
    return c;
}

export class ClusteredLightingTests extends Tests {
    override run(): void {
        group("ClusteredLighting", () => {
            test("three.js's defaults and settings", (expect) => {
                expect.that(new Lighting().clusterSettings() == null).is(true);
                const l = new ClusteredLighting();
                expect.that(<f64>l.maxLights).is(1024);
                expect.that(<f64>l.tileSize).is(32);
                expect.that(<f64>l.zSlices).is(24);
                expect.that(<f64>l.maxLightsPerCluster).is(64);
                l.tileSize = 16;
                const s = l.clusterSettings()!;
                expect.that(<f64>s.tileSize).is(16);
                expect.that(<f64>s.maxLights).is(1024);
            });
            test("which lights are clustered", (expect) => {
                expect.that(isClusteredLight(new PointLight())).is(true);
                expect.that(isClusteredLight(new SpotLight())).is(true);
                expect.that(isClusteredLight(new DirectionalLight())).is(false);
                const shadowed = new PointLight();
                shadowed.castShadow = true;
                expect.that(isClusteredLight(shadowed)).is(false);
            });
            test("bounding spheres", (expect) => {
                const p = new PointLight(0xffffff, 1, 9);
                p.position.set(1, 2, 3);
                p.updateMatrixWorld();
                expect.that(boundingSphereRadius(p)).is(9);
                const c = boundingSphereCenter(p, new Vector3());
                expect.that(c.x).is(1);
                expect.that(c.z).is(3);
                expect.that(boundingSphereRadius(new PointLight())).is(-1);
                // A narrow cone (angle <= PI / 4): radius d / (2 cos a), the
                // centre that far down the cone.
                const s = new SpotLight(0xffffff, 1, 10, Math.PI / 6);
                s.position.set(0, 10, 0);
                s.updateMatrixWorld();
                s.target.updateMatrixWorld();
                const r = 10 / (2 * Math.cos(Math.PI / 6));
                expect.that(near(boundingSphereRadius(s), r)).is(true);
                const sc = boundingSphereCenter(s, new Vector3());
                expect.that(near(sc.y, 10 - r)).is(true);
                // A wide cone: d sin a, centred d cos a down.
                const w = new SpotLight(0xffffff, 1, 10, Math.PI / 3);
                w.position.set(0, 10, 0);
                w.updateMatrixWorld();
                w.target.updateMatrixWorld();
                expect.that(near(boundingSphereRadius(w), 10 * Math.sin(Math.PI / 3))).is(true);
                expect.that(near(boundingSphereCenter(w, new Vector3()).y, 10 - 10 * Math.cos(Math.PI / 3))).is(true);
            });
            test("settings are clamped to the textures", (expect) => {
                const g = new ClusterGrid();
                g.configure(5000, 0, 500, 64);
                expect.that(<f64>g.maxLights).is(<f64>MAX_CLUSTERED_LIGHTS);
                expect.that(<f64>g.tileSize).is(1);
                expect.that(<f64>g.zSlices).is(<f64>MAX_CLUSTER_Z_SLICES);
                expect.that(<f64>g.words).is(22);   // 64 entries, three a word
                expect.that(CLUSTER_INPUT_WIDTH * 4 * CLUSTER_INPUT_ROWS
                    >= MAX_CLUSTERED_LIGHTS * (CLUSTER_BOUND_WORDS + CLUSTER_LIGHT_WORDS)).is(true);
                // BuildU: five vec4 headers and 128 slices, two a vec4.
                expect.that(<f64>CLUSTER_BUILD_BYTES).is(80 + 64 * 16);
            });
            test("the grid fits the viewport", (expect) => {
                const g = new ClusterGrid();
                g.configure(1024, 32, 24, 64);
                expect.that(g.fit(800, 600, 8192)).is(true);
                expect.that(<f64>g.nx).is(25);
                expect.that(<f64>g.ny).is(19);   // the last row partial
                expect.that(<f64>g.listWords).is(25 * 19 * 24 * 22);
                expect.that(<f64>g.textureWidth).is(2048);
                const words = <f64>g.listWords + 1023 * 12;
                expect.that(<f64>g.textureHeight).is(Math.ceil(words / 2048));
                // A device whose textures are too small for it.
                expect.that(g.fit(4000, 4000, 256)).is(false);
            });
            test("lights in depth order, their words and slices", (expect) => {
                const g = new ClusterGrid();
                g.configure(1024, 32, 4, 64);
                g.fit(64, 64, 8192);
                const a = new PointLight(0xff0000, 2, 1);
                a.position.set(0, 0, -2);
                const b = new PointLight(0x00ff00, 1, 1);
                b.position.set(0, 0, -50);
                const s = new SpotLight(0x0000ff, 1, 5, Math.PI / 6, 0.5);
                s.position.set(0, 0, -10);
                s.target.position.set(0, -1, -10);
                a.updateMatrixWorld(); b.updateMatrixWorld(); s.updateMatrixWorld(); s.target.updateMatrixWorld();
                g.lights.push(a);
                g.lights.push(b);
                g.lights.push(s);
                g.update(camera());
                expect.that(<f64>g.count).is(3);
                const f = g.input;
                // Farthest first: b (z -50), s, a (z -2).
                expect.that(near(<f64>f[2], -50)).is(true);
                expect.that(near(<f64>f[CLUSTER_BOUND_WORDS * 2 + 2], -2)).is(true);
                expect.that(near(<f64>f[3], 1)).is(true);
                // Shading words after the bounds: b's position, distance,
                // colour x intensity, decay, and no spot (0, 0, 0, -1).
                const base = 3 * CLUSTER_BOUND_WORDS;
                expect.that(near(<f64>f[base + 2], -50)).is(true);
                expect.that(near(<f64>f[base + 3], 1)).is(true);
                expect.that(near(<f64>f[base + 5], 1)).is(true);
                expect.that(near(<f64>f[base + 7], 2)).is(true);
                expect.that(<f64>f[base + 11]).is(-1);
                // The spot light (second): its direction x scale points up,
                // from its target to it, and cos(cone) x scale.
                const sp = base + CLUSTER_LIGHT_WORDS;
                const coneCos = Math.cos(Math.PI / 6);
                const scale = 1 / (Math.cos(Math.PI / 6 * 0.5) - coneCos);
                expect.that(near(<f64>f[sp + 9] / scale, 1)).is(true);
                expect.that(near(<f64>f[sp + 11] / scale, coneCos)).is(true);
                // Slices (exponential, near 1 far 100): slice 0 is depth
                // 1 to 3.16 (a), slice 3 31.6 to 100 (b).
                const r = g.zRanges;
                expect.that(<f64>r[0]).is(2);
                expect.that(<f64>r[1]).is(3);
                expect.that(<f64>r[6]).is(0);
                expect.that(<f64>r[7]).is(1);
                expect.that(<f64>g.inputRows()).is(1);
            });
            test("past maxLights, the rest are left out", (expect) => {
                const g = new ClusterGrid();
                g.configure(2, 32, 24, 64);
                g.fit(64, 64, 8192);
                for (let i = 0; i < 5; i++) {
                    const p = new PointLight(0xffffff, 1, 1);
                    p.position.set(0, 0, -2 - <f64>i);
                    p.updateMatrixWorld();
                    g.lights.push(p);
                }
                g.update(camera());
                expect.that(<f64>g.count).is(2);
            });
        });
    }
}
