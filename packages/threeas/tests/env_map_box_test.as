// Box-projected environment maps (materials/EnvMapBox, renderers/gpu/EnvBox):
// rive . --test

import { Expect, Tests } from "rive/test";
import { Vector3 } from "../three/math/Vector3";
import { EnvMapBox, getParallaxCorrectNormal, boxProjectedDirection } from "../three/materials/EnvMapBox";
import { MaterialUniforms } from "../three/materials/MaterialUniforms";
import { MeshBasicMaterial, MeshBasicMaterialParameters } from "../three/materials/MeshBasicMaterial";
import { MeshLambertMaterial } from "../three/materials/MeshLambertMaterial";
import { MeshPhongMaterial } from "../three/materials/MeshPhongMaterial";
import { MeshStandardMaterial, MeshStandardMaterialParameters } from "../three/materials/MeshStandardMaterial";
import { MeshPhysicalMaterial } from "../three/materials/MeshPhysicalMaterial";
import { writeEnvMapBox, envBoxOn } from "../three/renderers/gpu/EnvBox";
import { programKeyOf } from "../three/renderers/gpu/ShaderVariants";
import {
    OBJ_LIGHTS, OBJ_ENV_BOX, OBJ_ENV_BOX_HALF, OBJ_ENV_BOX_CAPTURE, OBJ_USED, OBJ_BYTES,
} from "../three/renderers/gpu/Layout";

const EPS: f64 = 1e-6;

@editTime
function near(expect: Expect, actual: f64, want: f64): void {
    expect.that(Math.abs(actual - want)).lessThan(EPS);
}

@editTime
function nearVec(expect: Expect, v: Vector3, x: f64, y: f64, z: f64): void {
    near(expect, v.x, x);
    near(expect, v.y, y);
    near(expect, v.z, z);
}

/// The box of a material after copy or clone: equal to `box`, not the same object.
@editTime
function expectClonedBox(expect: Expect, box: EnvMapBox, got: EnvMapBox?): void {
    expect.that(got != null).is(true);
    const b = got!;
    expect.that(b === box).is(false);
    expect.that(b.size.equals(box.size)).is(true);
    expect.that(b.position.equals(box.position)).is(true);
    expect.that(b.capturePosition != null).is(true);
    expect.that(b.capturePosition!.equals(box.capturePosition!)).is(true);
    expect.that(b.capturePosition === box.capturePosition).is(false);
}

export class EnvMapBoxTests extends Tests {
    override run(): void {
        group("getParallaxCorrectNormal", () => {
            test("a centred box: the exit point, from the centre", (expect) => {
                const size = new Vector3(2, 2, 2), pos = new Vector3(0, 0, 0), out = new Vector3();
                nearVec(expect, getParallaxCorrectNormal(new Vector3(1, 0, 0), size, pos, new Vector3(0, 0, 0), out), 1, 0, 0);
                // Not normalized first: the normal is.
                nearVec(expect, getParallaxCorrectNormal(new Vector3(3, 3, 0), size, pos, new Vector3(0, 0, 0), out), 1, 1, 0);
                // From off the centre: the hit minus the centre.
                nearVec(expect, getParallaxCorrectNormal(new Vector3(0, 1, 0), size, pos, new Vector3(0.5, 0, 0.25), out),
                    0.5, 1, 0.25);
            });
            test("an off-centre box (three.js r170 bounds it wrongly)", (expect) => {
                // three.js's example numbers: size (200, 100, 100) at (0, -50, 0)
                // spans y -100..0. From (0, -60, 0) straight up: the top at y 0,
                // (0, 50, 0) from the box's centre. r170's ±(size - pos) / 2
                // bounds put the top at y 75 and return (0, 125, 0).
                const size = new Vector3(200, 100, 100), pos = new Vector3(0, -50, 0), out = new Vector3();
                nearVec(expect, getParallaxCorrectNormal(new Vector3(0, 1, 0), size, pos, new Vector3(0, -60, 0), out), 0, 50, 0);
                nearVec(expect, getParallaxCorrectNormal(new Vector3(-1, 0, 0), size, pos, new Vector3(30, -60, 10), out), -100, -10, 10);
                nearVec(expect, getParallaxCorrectNormal(new Vector3(0, -1, 0), size, pos, new Vector3(0, -60, 0), out), 0, -50, 0);
            });
            test("axis-aligned directions stay finite", (expect) => {
                const size = new Vector3(4, 2, 6), pos = new Vector3(1, 1, 1), out = new Vector3();
                for (let axis = 0; axis < 3; axis++) {
                    for (let sign = -1; sign <= 1; sign += 2) {
                        const d = new Vector3(axis == 0 ? sign : 0, axis == 1 ? sign : 0, axis == 2 ? sign : 0);
                        getParallaxCorrectNormal(d, size, pos, pos, out);
                        expect.that(isFinite(out.x) && isFinite(out.y) && isFinite(out.z)).is(true);
                        const half = axis == 0 ? 2 : axis == 1 ? 1 : 3;
                        nearVec(expect, out, d.x * half, d.y * half, d.z * half);
                    }
                }
                // -0 and +0 components both count as zero, toward the + face.
                getParallaxCorrectNormal(new Vector3(-0.0, 0, -1), size, pos, pos, out);
                nearVec(expect, out, 0, 0, -3);
            });
            test("a point outside the box: the shader's direction is the uncorrected one", (expect) => {
                const size = new Vector3(2, 2, 2), center = new Vector3(0, 0, 0), out = new Vector3();
                const dir = new Vector3(0, 3, 4);
                boxProjectedDirection(dir, new Vector3(5, 0, 0), size, center, center, out);
                nearVec(expect, out, 0, 0.6, 0.8);
                // On a face (within the tolerance) it still projects.
                boxProjectedDirection(new Vector3(0, 1, 0), new Vector3(0, -1, 0), size, center, center, out);
                nearVec(expect, out, 0, 1, 0);
                // Leaving through the face it is on: the hit is the point itself.
                boxProjectedDirection(new Vector3(1, 1, 0), new Vector3(1, 0, 0), size, center, center, out);
                nearVec(expect, out, 1, 0, 0);
            });
            test("the shader's direction: normalized, from the capture position", (expect) => {
                // The example's room: walls at x ±100, y ±50, z ±50, the cube
                // captured at the floor (0, -49, 0).
                const box = new EnvMapBox(new Vector3(200, 100, 100), new Vector3(0, 0, 0), new Vector3(0, -49, 0));
                const out = new Vector3();
                box.project(new Vector3(0, 1, 0), new Vector3(50, -49, 0), out);
                const l = Math.sqrt(50 * 50 + 99 * 99);
                nearVec(expect, out, 50 / l, 99 / l, 0);
                near(expect, out.length(), 1);
                // Without a capture position: from the box's centre, as three.js.
                box.capturePosition = null;
                box.project(new Vector3(0, 1, 0), new Vector3(50, -49, 0), out);
                const m = Math.sqrt(50 * 50 + 50 * 50);
                nearVec(expect, out, 50 / m, 50 / m, 0);
                // The hit at the capture point: the direction itself.
                const corner = new EnvMapBox(new Vector3(2, 2, 2), new Vector3(0, 0, 0), new Vector3(1, 0, 0));
                corner.project(new Vector3(2, 0, 0), new Vector3(0, 0, 0), out);
                nearVec(expect, out, 1, 0, 0);
            });
        });

        group("EnvMapBox", () => {
            test("copy and clone copy the vectors", (expect) => {
                const box = new EnvMapBox(new Vector3(200, 100, 100), new Vector3(0, 1, 2), new Vector3(3, 4, 5));
                const c = box.clone();
                expect.that(c.size.equals(box.size) && c.position.equals(box.position)).is(true);
                expect.that(c.size === box.size || c.position === box.position).is(false);
                expect.that(c.capturePosition!.equals(box.capturePosition!)).is(true);
                expect.that(c.capturePosition === box.capturePosition).is(false);
                box.size.x = 1;
                expect.that(c.size.x).is(200);
                const none = new EnvMapBox();
                none.copy(new EnvMapBox(new Vector3(1, 2, 3)));
                expect.that(none.capturePosition == null).is(true);
                nearVec(expect, none.getCapturePosition(new Vector3()), 0, 0, 0);
                nearVec(expect, c.getCapturePosition(new Vector3()), 3, 4, 5);
            });
            test("materials carry it through parameters, copy and clone", (expect) => {
                const box = new EnvMapBox(new Vector3(2, 3, 4), new Vector3(1, 0, 0), new Vector3(0, -1, 0));
                const sp = new MeshStandardMaterialParameters();
                sp.envMapBox = box;
                const standard = new MeshStandardMaterial(sp);
                expect.that(standard.envMapBox === box).is(true);
                expectClonedBox(expect, box, (standard.clone() as MeshStandardMaterial).envMapBox);
                const physical = new MeshPhysicalMaterial();
                physical.envMapBox = box;
                const pc = physical.clone();
                expect.that(pc instanceof MeshPhysicalMaterial).is(true);
                expectClonedBox(expect, box, (pc as MeshPhysicalMaterial).envMapBox);
                const bp = new MeshBasicMaterialParameters();
                bp.envMapBox = box;
                const basic = new MeshBasicMaterial(bp);
                expectClonedBox(expect, box, (basic.clone() as MeshBasicMaterial).envMapBox);
                const lambert = new MeshLambertMaterial();
                lambert.envMapBox = box;
                expectClonedBox(expect, box, (lambert.clone() as MeshLambertMaterial).envMapBox);
                const phong = new MeshPhongMaterial();
                phong.envMapBox = box;
                const target = new MeshPhongMaterial();
                target.copy(phong);
                expectClonedBox(expect, box, target.envMapBox);
                // Copying a material without one clears it.
                target.copy(new MeshPhongMaterial());
                expect.that(target.envMapBox == null).is(true);
            });
        });

        group("EnvMapBox uniforms", () => {
            test("the block layout: after the light list, inside the block", (expect) => {
                expect.that(OBJ_ENV_BOX).is(OBJ_LIGHTS + 32);
                expect.that(OBJ_ENV_BOX_HALF).is(OBJ_ENV_BOX + 16);
                expect.that(OBJ_ENV_BOX_CAPTURE).is(OBJ_ENV_BOX_HALF + 16);
                expect.that(OBJ_USED).is(OBJ_ENV_BOX_CAPTURE + 16);
                expect.that(OBJ_USED <= OBJ_BYTES).is(true);
                expect.that(OBJ_ENV_BOX % 16).is(0);
            });
            test("fillUniforms passes the box; the renderer writes its floats", (expect) => {
                const m = new MeshStandardMaterial();
                const u = new MaterialUniforms();
                m.fillUniforms(u);
                expect.that(u.envMapBox == null).is(true);
                const box = new EnvMapBox(new Vector3(200, -100, 100), new Vector3(1, 2, 3));
                m.envMapBox = box;
                m.fillUniforms(u);
                expect.that(u.envMapBox === box).is(true);

                const f = new Float32Array(OBJ_BYTES >> 2);
                f.fill(7);
                writeEnvMapBox(f, u.envMapBox);
                expect.that(envBoxOn(f)).is(true);
                const o = OBJ_ENV_BOX >> 2;
                const want: f64[] = [1, 2, 3, 1, 100, 50, 50, 0, 1, 2, 3, 0];   // capture defaults to the centre
                for (let k = 0; k < 12; k++) expect.that(<f64>f[o + k]).is(want[k]);
                expect.that(<f64>f[o - 1]).is(7);    // the light list's last word is untouched
                expect.that(<f64>f[o + 12]).is(7);

                box.capturePosition = new Vector3(-4, 5, -6);
                writeEnvMapBox(f, box);
                const c = OBJ_ENV_BOX_CAPTURE >> 2;
                expect.that(<f64>f[c]).is(-4);
                expect.that(<f64>f[c + 1]).is(5);
                expect.that(<f64>f[c + 2]).is(-6);

                writeEnvMapBox(f, null);
                expect.that(envBoxOn(f)).is(false);
                for (let k = 0; k < 12; k++) expect.that(<f64>f[o + k]).is(0);

                // reset() clears it (a material without a box after one with).
                u.reset();
                expect.that(u.envMapBox == null).is(true);
                const basic = new MeshBasicMaterial();
                basic.envMapBox = box;
                basic.fillUniforms(u);
                expect.that(u.envMapBox === box).is(true);
            });
            test("the program key says ;box=1 only with a box", (expect) => {
                // The shared vector of tests/shader_variants_test.as and
                // tools/threeas_bake.sh --self-test: unchanged without a box.
                const KEY = "kind=3;present=1;roles=0;flags=0;cutout=0;flat=0;env=0;scene=0;fog=0;hemi=1;linear=0;lights=d;vs=vs_main;fs=fs_main";
                expect.that(programKeyOf(3, 1, 0, 0, false, false, false, false, 4, "d", "vs_main", "fs_main")).is(KEY);
                const boxed = programKeyOf(3, 1, 0, 0, false, false, false, true, 4, "d", "vs_main", "fs_main");
                expect.that(boxed).is("kind=3;present=1;roles=0;flags=0;cutout=0;flat=0;env=0;scene=0;fog=0;hemi=1;linear=0;box=1;lights=d;vs=vs_main;fs=fs_main");
                expect.that(programKeyOf(3, 1, 0, 0, false, false, true, false, 8 | 32, "", "vs_main", "fs_main").indexOf(";box=")).is(-1);
                const both = programKeyOf(3, 1, 0, 0, false, false, true, true, 8 | 32, "", "vs_main", "fs_main");
                expect.that(both.indexOf(";clustered=1;box=1;lights=-")).greaterThan(0);
            });
        });
    }
}
