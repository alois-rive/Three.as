// Screen space reflections (SSRPass, SSRShader, ReflectorForSSRPass) without
// a GPU (renders need a renderer: the gallery's PostprocessingSsr example
// draws every output): rive . --test

import { Tests } from "rive/test";
import { Scene } from "../three/scenes/Scene";
import { Fog } from "../three/scenes/Fog";
import { Color } from "../three/math/Color";
import { PerspectiveCamera } from "../three/cameras/PerspectiveCamera";
import { OrthographicCamera } from "../three/cameras/OrthographicCamera";
import { Vector2 } from "../three/math/Vector2";
import { Matrix4 } from "../three/math/Matrix4";
import { Texture } from "../three/textures/Texture";
import { DepthTexture } from "../three/textures/DepthTexture";
import { Mesh } from "../three/objects/Mesh";
import { Object3D } from "../three/core/Object3D";
import { Event, EventListener } from "../three/core/EventDispatcher";
import { PlaneGeometry } from "../three/geometries/PlaneGeometry";
import { HalfFloatType, NearestFilter, NoBlending } from "../three/constants";
import { SSRPass, SSRPassParameters, SSRCompositeShader } from "../three/addons/postprocessing/SSRPass";
import { SSRShader, SSRDepthShader, SSRBlurShader } from "../three/addons/shaders/SSRShader";
import { ReflectorForSSRPass, ReflectorForSSRPassOptions } from "../three/addons/objects/ReflectorForSSRPass";
import { ShaderMaterial } from "../three/materials/ShaderMaterial";

function near(a: f64, b: f64): bool { return Math.abs(a - b) < 1e-4; }

/// Bytes a material's uniform block takes (as the renderer packs it).
function blockBytes(m: ShaderMaterial): i32 {
    const keys = m.uniforms.keys();
    let size = 0;
    for (let i = 0; i < keys.length; i++) {
        const u = m.uniforms.get(keys[i]);
        if (u.size() == 0) continue;
        const a = u.align();
        size = (size + a - 1) / a * a + u.size();
    }
    return size;
}

class Counter extends EventListener {
    calls: i32 = 0;
    override handleEvent(event: Event): void { this.calls++; }
}

function f(m: ShaderMaterial, name: string): f64 { return m.uniform<f64>(name).value; }

export class PostProcessingSSRTests extends Tests {
    override run(): void {
        group("SSRPass", () => {
            test("defaults and OUTPUT", (expect) => {
                const camera = new PerspectiveCamera(35, 2, 0.1, 15);
                const scene = new Scene();
                const pass = new SSRPass({ scene: scene, camera: camera, width: 64, height: 32 });
                expect.that(<f64>SSRPass.OUTPUT.Default).is(0);
                expect.that(<f64>SSRPass.OUTPUT.SSR).is(1);
                expect.that(<f64>SSRPass.OUTPUT.Beauty).is(3);
                expect.that(<f64>SSRPass.OUTPUT.Depth).is(4);
                expect.that(<f64>SSRPass.OUTPUT.Normal).is(5);
                expect.that(<f64>SSRPass.OUTPUT.Metalness).is(7);
                expect.that(<f64>pass.output).is(0);
                expect.that(pass.clear).is(true);
                expect.that(pass.needsSwap).is(true);
                expect.that(pass.opacity).is(0.5);
                expect.that(pass.maxDistance).is(180);
                expect.that(pass.thickness).is(0.018);
                expect.that(pass.blur).is(true);
                expect.that(pass.selective).is(false);
                expect.that(pass.selects == null).is(true);
                expect.that(pass.bouncing).is(false);
                expect.that(pass.distanceAttenuation).is(true);
                expect.that(pass.fresnel).is(true);
                expect.that(pass.infiniteThick).is(false);
                expect.that(pass.groundReflector == null).is(true);
                expect.that(pass.scene === scene).is(true);

                // Targets: half float, nearest, the beauty with a depth texture.
                const targets = [pass.beautyRenderTarget, pass.prevRenderTarget, pass.normalRenderTarget,
                    pass.metalnessRenderTarget, pass.ssrRenderTarget, pass.blurRenderTarget, pass.blurRenderTarget2];
                let ok = true;
                for (let i = 0; i < targets.length; i++) {
                    const t = targets[i];
                    if (t.type != HalfFloatType || t.width != 64 || t.height != 32) ok = false;
                    if (t.texture.minFilter != NearestFilter || t.texture.magFilter != NearestFilter) ok = false;
                }
                expect.that(ok).is(true);
                const depth = pass.beautyRenderTarget.depthTexture;
                expect.that(depth != null).is(true);
                expect.that(pass.beautyRenderTarget.samples <= 1).is(true);

                const m = pass.ssrMaterial;
                expect.that(near(f(m, "maxStep"), Math.sqrt(64 * 64 + 32 * 32))).is(true);
                expect.that(f(m, "cameraNear")).is(0.1);
                expect.that(f(m, "cameraFar")).is(15);
                expect.that(f(m, "perspective")).is(1);
                expect.that(f(m, "opacity")).is(0.5);
                expect.that(f(m, "maxDistance")).is(180);
                expect.that(near(f(m, "thickness"), 0.018)).is(true);
                expect.that(f(m, "distanceAttenuation")).is(1);
                expect.that(f(m, "fresnel")).is(1);
                expect.that(f(m, "infiniteThick")).is(0);
                expect.that(f(m, "selective")).is(0);
                expect.that(m.uniform<Vector2>("resolution").value.x).is(64);
                expect.that(m.uniform<Texture>("tDiffuse").value === pass.beautyRenderTarget.texture).is(true);
                expect.that(m.uniform<Texture>("tNormal").value === pass.normalRenderTarget.texture).is(true);
                expect.that(m.uniform<Texture>("tMetalness").value === pass.metalnessRenderTarget.texture).is(true);
                expect.that(m.uniform<Texture>("tDepth").value === depth).is(true);
                expect.that(near(<f64>m.uniform<Matrix4>("cameraProjectionMatrix").value.elements[0],
                    <f64>camera.projectionMatrix.elements[0])).is(true);
                expect.that(pass.blurMaterial.uniform<Texture>("tDiffuse").value === pass.ssrRenderTarget.texture).is(true);
                expect.that(pass.blurMaterial2.uniform<Texture>("tDiffuse").value === pass.blurRenderTarget.texture).is(true);
                expect.that(pass.depthRenderMaterial.uniform<Texture>("tDepth").value === depth).is(true);
                expect.that(<f64>pass.normalMaterial.blending).is(<f64>NoBlending);
                expect.that(pass.metalnessOnMaterial.color.r).is(1);
                expect.that(pass.metalnessOffMaterial.color.r).is(0);

                const ortho = new SSRPass({ scene: scene, camera: new OrthographicCamera(-1, 1, 1, -1, 1, 9) });
                expect.that(ortho.width).is(512);
                expect.that(f(ortho.ssrMaterial, "perspective")).is(0);
                expect.that(f(ortho.depthRenderMaterial, "perspective")).is(0);
            });
            test("setters toggle the defines", (expect) => {
                const pass = new SSRPass({ scene: new Scene(), camera: new PerspectiveCamera() });
                const m = pass.ssrMaterial;
                const selects: Array<Object3D> = [new Mesh()];
                pass.selects = selects;
                expect.that(pass.selective).is(true);
                expect.that(f(m, "selective")).is(1);
                expect.that(pass.selects === selects).is(true);
                pass.selects = null;
                expect.that(pass.selective).is(false);
                expect.that(f(m, "selective")).is(0);

                pass.bouncing = true;
                expect.that(m.uniform<Texture>("tDiffuse").value === pass.prevRenderTarget.texture).is(true);
                pass.bouncing = false;
                expect.that(m.uniform<Texture>("tDiffuse").value === pass.beautyRenderTarget.texture).is(true);

                pass.distanceAttenuation = false;
                expect.that(f(m, "distanceAttenuation")).is(0);
                pass.fresnel = false;
                expect.that(f(m, "fresnel")).is(0);
                pass.infiniteThick = true;
                expect.that(f(m, "infiniteThick")).is(1);
                pass.infiniteThick = false;
                expect.that(f(m, "infiniteThick")).is(0);

                // Constructor parameters.
                const p = new SSRPassParameters();
                p.scene = new Scene();
                p.camera = new PerspectiveCamera();
                p.selects = selects;
                p.bouncing = true;
                const b = new SSRPass(p);
                expect.that(b.selective).is(true);
                expect.that(f(b.ssrMaterial, "selective")).is(1);
                expect.that(b.ssrMaterial.uniform<Texture>("tDiffuse").value === b.prevRenderTarget.texture).is(true);
            });
            test("setSize resizes every target", (expect) => {
                const camera = new PerspectiveCamera(50, 1, 0.5, 40);
                const pass = new SSRPass({ scene: new Scene(), camera: camera, width: 16, height: 16 });
                camera.aspect = 2;
                camera.updateProjectionMatrix();
                pass.setSize(200, 100);
                expect.that(pass.width).is(200);
                expect.that(pass.height).is(100);
                const targets = [pass.beautyRenderTarget, pass.prevRenderTarget, pass.normalRenderTarget,
                    pass.metalnessRenderTarget, pass.ssrRenderTarget, pass.blurRenderTarget, pass.blurRenderTarget2];
                let ok = true;
                for (let i = 0; i < targets.length; i++) {
                    if (targets[i].width != 200 || targets[i].height != 100) ok = false;
                }
                expect.that(ok).is(true);
                const m = pass.ssrMaterial;
                expect.that(near(f(m, "maxStep"), Math.sqrt(200 * 200 + 100 * 100))).is(true);
                expect.that(m.uniform<Vector2>("resolution").value.x).is(200);
                expect.that(m.uniform<Vector2>("resolution").value.y).is(100);
                expect.that(pass.blurMaterial.uniform<Vector2>("resolution").value.x).is(200);
                expect.that(pass.blurMaterial2.uniform<Vector2>("resolution").value.y).is(100);
                expect.that(near(<f64>m.uniform<Matrix4>("cameraProjectionMatrix").value.elements[0],
                    <f64>camera.projectionMatrix.elements[0])).is(true);
                expect.that(near(<f64>m.uniform<Matrix4>("cameraInverseProjectionMatrix").value.elements[0],
                    <f64>camera.projectionMatrixInverse.elements[0])).is(true);
            });
            test("dispose frees targets and materials", (expect) => {
                const pass = new SSRPass({ scene: new Scene(), camera: new PerspectiveCamera(), width: 8, height: 8 });
                const counter = new Counter();
                pass.beautyRenderTarget.addEventListener("dispose", counter);
                pass.prevRenderTarget.addEventListener("dispose", counter);
                pass.blurRenderTarget2.addEventListener("dispose", counter);
                pass.ssrMaterial.addEventListener("dispose", counter);
                pass.compositeMaterial.addEventListener("dispose", counter);
                pass.metalnessOnMaterial.addEventListener("dispose", counter);
                pass.dispose();
                expect.that(<f64>counter.calls).is(6);
            });
            test("shader uniform blocks fit their WGSL", (expect) => {
                // 2 mat4, a vec2 and 12 floats (ssr.wgsl's Uniforms).
                expect.that(<f64>blockBytes(SSRShader.createMaterial())).is(184);
                expect.that(<f64>blockBytes(SSRDepthShader.createMaterial())).is(12);
                expect.that(<f64>blockBytes(SSRBlurShader.createMaterial())).is(12);
                expect.that(<f64>blockBytes(SSRCompositeShader.createMaterial())).is(4);
                // A vec3 and a float, 4 mat4 and 4 floats, a vec2 and 3 floats.
                const r = new ReflectorForSSRPass(new PlaneGeometry(1, 1));
                expect.that(<f64>blockBytes(r.material as ShaderMaterial)).is(308);
                // Textures: SSR's tDiffuse first (its sampler is the nearest one).
                const keys = SSRShader.uniforms().keys();
                expect.that(keys[keys.length - 4]).is("tDiffuse");
                expect.that(keys[keys.length - 1]).is("tDepth");
                expect.that(SSRShader.shader).is("three/shaders/post/ssr");
                expect.that(SSRBlurShader.shader).is("three/shaders/post/ssr_blur");
                expect.that(SSRDepthShader.shader).is("three/shaders/post/ssr_depth");
            });
        });
        group("ReflectorForSSRPass", () => {
            test("defaults", (expect) => {
                const r = new ReflectorForSSRPass(new PlaneGeometry(1, 1));
                expect.that(r.isReflectorForSSRPass).is(true);
                expect.that(r.type).is("ReflectorForSSRPass");
                expect.that(r.needsUpdate).is(false);
                expect.that(r.maxDistance).is(180);
                expect.that(r.opacity).is(0.5);
                expect.that(r.color.getHex()).is(0x7F7F7F);
                expect.that(r.distanceAttenuation).is(true);
                expect.that(r.fresnel).is(true);
                expect.that(r.resolution.x).is(512);
                const rt = r.getRenderTarget();
                expect.that(<f64>rt.width).is(512);
                expect.that(rt.type).is(HalfFloatType);
                expect.that(rt.depthTexture == null).is(true);
                const m = r.material as ShaderMaterial;
                expect.that(m.transparent).is(false);
                expect.that(m.uniform<f64>("useDepthTexture").value).is(0);
                expect.that(m.uniform<Texture>("tDiffuse").value === rt.texture).is(true);
                expect.that(m.uniform<Texture>("tDepth").value instanceof DepthTexture).is(true);
                expect.that(m.uniform<Color>("color").value === r.color).is(true);
                expect.that(m.uniform<Matrix4>("textureMatrix").value === r.textureMatrix).is(true);
                expect.that(ReflectorForSSRPass.ReflectorShader.name).is("ReflectorShader");
            });
            test("options", (expect) => {
                const o = new ReflectorForSSRPassOptions();
                o.color = 0x888888;
                o.textureWidth = 320;
                o.textureHeight = 200;
                o.clipBias = 0.0003;
                o.useDepthTexture = true;
                const r = new ReflectorForSSRPass(new PlaneGeometry(1, 1), o);
                expect.that(r.color.getHex()).is(0x888888);
                expect.that(r.resolution.x).is(320);
                expect.that(r.resolution.y).is(200);
                const rt = r.getRenderTarget();
                expect.that(<f64>rt.width).is(320);
                expect.that(<f64>rt.height).is(200);
                expect.that(rt.depthTexture != null).is(true);
                const m = r.material as ShaderMaterial;
                expect.that(m.transparent).is(true);
                expect.that(m.uniform<f64>("useDepthTexture").value).is(1);
                expect.that(m.uniform<Texture>("tDepth").value === rt.depthTexture).is(true);
                r.distanceAttenuation = false;
                expect.that(m.uniform<f64>("distanceAttenuation").value).is(0);
                r.fresnel = false;
                expect.that(m.uniform<f64>("fresnel").value).is(0);
                // An explicit resolution; 0 sizes fall back to 512.
                const o2 = new ReflectorForSSRPassOptions();
                o2.textureWidth = 0;
                o2.resolution = new Vector2(100, 50);
                const r2 = new ReflectorForSSRPass(new PlaneGeometry(1, 1), o2);
                expect.that(<f64>r2.getRenderTarget().width).is(512);
                expect.that(r2.resolution.x).is(100);
                expect.that(r2.resolution === o2.resolution).is(false);
                // With SSRPass.
                const scene = new Scene();
                scene.background = new Color(0x443333);
                scene.fog = new Fog(0x443333, 1, 4);
                scene.add(r);
                const pass = new SSRPass({ scene: scene, camera: new PerspectiveCamera(), groundReflector: r });
                expect.that(pass.groundReflector === r).is(true);
            });
            test("dispose", (expect) => {
                const o = new ReflectorForSSRPassOptions();
                o.useDepthTexture = true;
                const r = new ReflectorForSSRPass(new PlaneGeometry(1, 1), o);
                const counter = new Counter();
                r.getRenderTarget().addEventListener("dispose", counter);
                r.material.addEventListener("dispose", counter);
                r.dispose();
                expect.that(<f64>counter.calls).is(2);
            });
        });
    }
}
