// SSRNode (screen space reflections, mirror path) and the MRT description
// renderer.setMRT takes, without a GPU (renders need a renderer: the
// gallery's PostprocessingSsrMirror example draws every output):
// rive . --test

import { Tests } from "rive/test";
import { PerspectiveCamera } from "../three/cameras/PerspectiveCamera";
import { OrthographicCamera } from "../three/cameras/OrthographicCamera";
import { Vector2 } from "../three/math/Vector2";
import { Matrix4 } from "../three/math/Matrix4";
import { Texture } from "../three/textures/Texture";
import { DepthTexture } from "../three/textures/DepthTexture";
import { Event, EventListener } from "../three/core/EventDispatcher";
import { HalfFloatType, LinearFilter, NoBlending } from "../three/constants";
import { RenderTarget } from "../three/renderers/RenderTarget";
import { MRT, MRTOutput, mrt, mrtOutputCode } from "../three/renderers/common/MRT";
import { programKeyOf, fragmentEntryOf, bakedShaderName } from "../three/renderers/gpu/ShaderVariants";
import { ShaderMaterial } from "../three/materials/ShaderMaterial";
import {
    SSRNode, SSRNodeOptions, ssr, SSRNodeShader, SSRNodeBlurShader, SSRNodeResolveShader, SSR_BLUR_LEVELS,
} from "../three/addons/tsl/display/SSRNode";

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

/// The byte offset of uniform `name` in a material's block.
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

/// The texture uniforms' names, in binding order.
function textureNames(m: ShaderMaterial): string {
    const keys = m.uniforms.keys();
    let out = "";
    for (let i = 0; i < keys.length; i++) {
        if (m.uniforms.get(keys[i]).texture() != null) out += (out.length > 0 ? "," : "") + keys[i];
    }
    return out;
}

class Counter extends EventListener {
    calls: i32 = 0;
    override handleEvent(event: Event): void { this.calls++; }
}

function f(m: ShaderMaterial, name: string): f64 { return m.uniform<f64>(name).value; }

export class SSRNodeTests extends Tests {
    override run(): void {
        group("MRT", () => {
            test("set, get, getIndex, merge", (expect) => {
                const m = mrt()
                    .set("normal", MRTOutput.normalView)
                    .set("metalrough", MRTOutput.metalnessRoughness)
                    .set("specular", MRTOutput.specularColorBlended);
                expect.that(m.isMRTNode).is(true);
                expect.that(m.names.length).is(3);
                expect.that(m.getIndex("normal")).is(0);
                expect.that(m.getIndex("metalrough")).is(1);
                expect.that(m.getIndex("specular")).is(2);
                expect.that(m.getIndex("velocity")).is(-1);
                expect.that(m.has("specular")).is(true);
                expect.that(m.has("output")).is(false);
                expect.that(m.get("metalrough")!).is("metalnessRoughness");
                expect.that(m.get("velocity") == null).is(true);
                // Replacing keeps the location.
                m.set("metalrough", MRTOutput.roughness);
                expect.that(m.getIndex("metalrough")).is(1);
                expect.that(m.get("metalrough")!).is("roughness");
                const other = new MRT().set("specular", MRTOutput.specularF90).set("metal", MRTOutput.metalness);
                const merged = m.merge(other);
                expect.that(merged.names.length).is(4);
                expect.that(merged.get("specular")!).is("specularF90");
                expect.that(merged.getIndex("metal")).is(3);
                expect.that(m.names.length).is(3);
            });
            test("codes match three.wgsl's MRT_*", (expect) => {
                expect.that(mrtOutputCode(MRTOutput.normalView)).is(1);
                expect.that(mrtOutputCode(MRTOutput.metalness)).is(2);
                expect.that(mrtOutputCode(MRTOutput.roughness)).is(3);
                expect.that(mrtOutputCode(MRTOutput.metalnessRoughness)).is(4);
                expect.that(mrtOutputCode(MRTOutput.specularColorBlended)).is(5);
                expect.that(mrtOutputCode(MRTOutput.specularF90)).is(6);
                expect.that(mrtOutputCode("output")).is(0);
                const m = mrt().set("a", MRTOutput.normalView).set("b", MRTOutput.metalnessRoughness)
                    .set("c", MRTOutput.specularColorBlended);
                // Location k's code in bits 3k to 3k + 2 (an exact f32).
                expect.that(m.packedCodes()).is(1 | (4 << 3) | (5 << 6));
                m.set("d", MRTOutput.specularF90).set("e", MRTOutput.metalness);
                expect.that(m.packedCodes()).is(1 | (4 << 3) | (5 << 6) | (6 << 9));
                expect.that(new MRT().packedCodes()).is(0);
            });
            test("the MRT program key", (expect) => {
                expect.that(fragmentEntryOf(0, false)).is("fs_main");
                expect.that(fragmentEntryOf(0, true)).is("fs_main_logdepth");
                expect.that(fragmentEntryOf(1, false)).is("fs_mrt1");
                expect.that(fragmentEntryOf(3, true)).is("fs_mrt3");
                expect.that(fragmentEntryOf(4, false)).is("fs_mrt4");
                expect.that(fragmentEntryOf(7, false)).is("fs_mrt4");
                const plain = programKeyOf(3, 1, 0, 0, false, false, false, false, 4, "d", "vs_main", "fs_main");
                const mrt3 = programKeyOf(3, 1, 0, 0, false, false, false, false, 4, "d", "vs_main",
                    fragmentEntryOf(3, false));
                // Only the fragment entry differs: the layout is a uniform.
                expect.that(mrt3).is(plain.substring(0, plain.length - "fs_main".length) + "fs_mrt3");
                expect.that(bakedShaderName(mrt3) != bakedShaderName(plain)).is(true);
                // The keys without an MRT keep their text (and baked names).
                expect.that(plain).is("kind=3;present=1;roles=0;flags=0;cutout=0;flat=0;env=0;scene=0;fog=0;hemi=1;linear=0;lights=d;vs=vs_main;fs=fs_main");
            });
        });

        group("SSRNode", () => {
            test("defaults and options", (expect) => {
                const camera = new PerspectiveCamera(35, 2, 0.1, 50);
                const color = new Texture();
                const depth = new DepthTexture(1, 1);
                const normal = new Texture();
                const node = new SSRNode(color, depth, normal, { camera: camera });
                expect.that(node.isSSRNode).is(true);
                expect.that(node.stochastic).is(false);
                expect.that(node.camera === camera).is(true);
                expect.that(node.colorNode === color).is(true);
                expect.that(node.depthNode === depth).is(true);
                expect.that(node.normalNode === normal).is(true);
                expect.that(node.metalnessNode == null).is(true);
                expect.that(node.roughnessNode == null).is(true);
                expect.that(node.specularNode == null).is(true);
                expect.that(node.diffuseNode == null).is(true);
                expect.that(node.resolutionScale).is(1);
                expect.that(node.maxDistance).is(1);
                expect.that(node.thickness).is(0.1);
                expect.that(node.intensity).is(1);
                expect.that(node.screenEdgeFade).is(0.2);
                expect.that(node.screenEdgeFadeBlack).is(false);
                expect.that(node.maxLuminance).is(10);
                expect.that(node.quality).is(0.5);
                expect.that(node.mirrorBias).is(0);
                expect.that(node.environmentIntensity).is(Math.PI);
                expect.that(<f64>node.blurQuality).is(2);
                expect.that(node.stepExponent).is(2);
                expect.that(node.binaryRefine).is(false);
                expect.that(node.reflectNonMetals).is(false);
                expect.that(node.getHitDistanceNode() == null).is(true);
                // No roughness: the raw reflections.
                expect.that(node.getTextureNode() === node.getRenderTarget().texture).is(true);
                const rt = node.getRenderTarget();
                expect.that(rt.type).is(HalfFloatType);
                expect.that(rt.depthBuffer).is(false);
                expect.that(rt.texture.minFilter).is(LinearFilter);

                const m = node.getSSRMaterial();
                expect.that(<f64>m.blending).is(<f64>NoBlending);
                expect.that(m.depthTest).is(false);
                expect.that(f(m, "metalnessChannel")).is(-1);
                expect.that(f(m, "roughnessChannel")).is(-1);
                expect.that(f(m, "f0Mode")).is(2);
                expect.that(f(m, "perspective")).is(1);
                expect.that(f(m, "cameraNear")).is(0.1);
                expect.that(f(m, "cameraFar")).is(50);
                expect.that(f(m, "maxLuminance")).is(10);
                expect.that(m.uniform<Texture>("tColor").value === color).is(true);
                expect.that(m.uniform<Texture>("tDepth").value === depth).is(true);
                expect.that(m.uniform<Texture>("tNormal").value === normal).is(true);

                // The factory, with an MRT's textures.
                const prePass = new RenderTarget(8, 8, { type: HalfFloatType, count: 3, depthTexture: depth });
                const n2 = ssr(color, depth, prePass.textures[0], {
                    camera: camera, metalnessNode: prePass.textures[1], roughnessNode: prePass.textures[1],
                    roughnessChannel: 1, specularNode: prePass.textures[2], binaryRefine: true,
                });
                const m2 = n2.getSSRMaterial();
                expect.that(n2.binaryRefine).is(true);
                expect.that(f(m2, "binaryRefine")).is(1);
                expect.that(f(m2, "metalnessChannel")).is(0);
                expect.that(f(m2, "roughnessChannel")).is(1);
                expect.that(f(m2, "f0Mode")).is(0);
                expect.that(m2.uniform<Texture>("tMetalness").value === prePass.textures[1]).is(true);
                expect.that(m2.uniform<Texture>("tSpecular").value === prePass.textures[2]).is(true);
                // With roughness: the blurred, roughness-selected result.
                expect.that(n2.getTextureNode() !== n2.getRenderTarget().texture).is(true);
                const r = n2.getResolveMaterial();
                expect.that(f(r, "roughnessChannel")).is(1);
                expect.that(f(r, "mips")).is(<f64>SSR_BLUR_LEVELS);
                expect.that(r.uniform<Texture>("tLevel0").value === n2.getRenderTarget().texture).is(true);
                expect.that(r.uniform<Texture>("tLevel4").value === n2.getBlurRenderTarget(3).texture).is(true);
                expect.that(r.uniform<Texture>("tRoughness").value === prePass.textures[1]).is(true);

                // diffuseNode feeds F0 without a specularNode.
                const n3 = ssr(color, depth, normal, { camera: camera, diffuseNode: color });
                expect.that(f(n3.getSSRMaterial(), "f0Mode")).is(1);
                expect.that(n3.getSSRMaterial().uniform<Texture>("tSpecular").value === color).is(true);

                const ortho = ssr(color, depth, normal, { camera: new OrthographicCamera(-1, 1, 1, -1, 1, 9) });
                expect.that(f(ortho.getSSRMaterial(), "perspective")).is(0);
                expect.that(f(ortho.getSSRMaterial(), "cameraFar")).is(9);
            });
            test("fields reach the uniforms", (expect) => {
                const camera = new PerspectiveCamera(35, 1, 0.1, 50);
                const node = ssr(new Texture(), new DepthTexture(1, 1), new Texture(),
                    { camera: camera, roughnessNode: new Texture() });
                node.maxDistance = 0.5;
                node.thickness = 0.03;
                node.intensity = 2;
                node.quality = 0.25;
                node.maxLuminance = 4;
                node.binaryRefine = true;
                node.reflectNonMetals = true;
                node.blurQuality = 3;
                camera.fov = 50;
                camera.updateProjectionMatrix();
                node.updateUniforms();
                const m = node.getSSRMaterial();
                expect.that(f(m, "maxDistance")).is(0.5);
                expect.that(Math.abs(f(m, "thickness") - 0.03) < 1e-9).is(true);
                expect.that(f(m, "intensity")).is(2);
                expect.that(f(m, "quality")).is(0.25);
                expect.that(f(m, "maxLuminance")).is(4);
                expect.that(f(m, "binaryRefine")).is(1);
                expect.that(f(m, "reflectNonMetals")).is(1);
                expect.that(m.uniform<Matrix4>("cameraProjectionMatrix").value.elements[5])
                    .is(camera.projectionMatrix.elements[5]);
                expect.that(m.uniform<Matrix4>("cameraProjectionMatrixInverse").value.elements[0])
                    .is(camera.projectionMatrixInverse.elements[0]);
                let sizes = true, spreads = true;
                for (let i = 0; i < SSR_BLUR_LEVELS; i++) {
                    const b = node.getBlurMaterial(i);
                    if (f(b, "size") != 3) sizes = false;
                    if (f(b, "separation") != <f64>(i + 1)) spreads = false;
                    if (b.uniform<Texture>("tDiffuse").value !== node.getRenderTarget().texture) spreads = false;
                }
                expect.that(sizes).is(true);
                expect.that(spreads).is(true);
            });
            test("setSize and resolutionScale", (expect) => {
                const node = ssr(new Texture(), new DepthTexture(1, 1), new Texture(),
                    { camera: new PerspectiveCamera(), roughnessNode: new Texture() });
                node.setSize(801, 601);
                node.updateUniforms();
                expect.that(<f64>node.getRenderTarget().width).is(801);
                expect.that(<f64>node.getRenderTarget().height).is(601);
                // The levels are the mips of 801 x 601.
                expect.that(<f64>node.getBlurRenderTarget(0).width).is(400);
                expect.that(<f64>node.getBlurRenderTarget(0).height).is(300);
                expect.that(<f64>node.getBlurRenderTarget(3).width).is(50);
                expect.that(<f64>node.getBlurRenderTarget(3).height).is(37);
                expect.that(node.getSSRMaterial().uniform<Vector2>("resolution").value.x).is(801);
                node.resolutionScale = 0.5;
                node.setSize(800, 600);
                node.updateUniforms();
                expect.that(<f64>node.getRenderTarget().width).is(400);
                expect.that(<f64>node.getRenderTarget().height).is(300);
                expect.that(node.getSSRMaterial().uniform<Vector2>("resolution").value.y).is(300);
                node.setSize(1, 1);
                expect.that(<f64>node.getBlurRenderTarget(3).width).is(1);
            });
            test("uniform layouts match the WGSL structs", (expect) => {
                const node = ssr(new Texture(), new DepthTexture(1, 1), new Texture(), { camera: new PerspectiveCamera() });
                const m = node.getSSRMaterial();
                // ssr_node.wgsl's Uniforms: two mat4, a vec2, 14 f32.
                expect.that(offsetOf(m, "cameraProjectionMatrixInverse")).is(64);
                expect.that(offsetOf(m, "resolution")).is(128);
                expect.that(offsetOf(m, "cameraNear")).is(136);
                expect.that(offsetOf(m, "maxDistance")).is(144);
                expect.that(offsetOf(m, "perspective")).is(164);
                expect.that(offsetOf(m, "f0Mode")).is(184);
                expect.that(blockBytes(m)).is(188);
                expect.that(textureNames(m)).is("tColor,tDepth,tNormal,tMetalness,tRoughness,tSpecular");
                expect.that(blockBytes(SSRNodeBlurShader.createMaterial())).is(8);
                expect.that(textureNames(SSRNodeBlurShader.createMaterial())).is("tDiffuse");
                const r = SSRNodeResolveShader.createMaterial();
                expect.that(blockBytes(r)).is(8);
                expect.that(textureNames(r)).is("tLevel0,tLevel1,tLevel2,tLevel3,tLevel4,tRoughness");
                expect.that(SSRNodeShader.shader).is("three/shaders/post/ssr_node");
                expect.that(SSRNodeBlurShader.shader).is("three/shaders/post/ssr_node_blur");
                expect.that(SSRNodeResolveShader.shader).is("three/shaders/post/ssr_node_resolve");
            });
            test("dispose frees targets and materials", (expect) => {
                const node = ssr(new Texture(), new DepthTexture(1, 1), new Texture(),
                    { camera: new PerspectiveCamera(), roughnessNode: new Texture() });
                const counter = new Counter();
                node.getRenderTarget().addEventListener("dispose", counter);
                node.getBlurRenderTarget(0).addEventListener("dispose", counter);
                node.getBlurRenderTarget(3).addEventListener("dispose", counter);
                node.getSSRMaterial().addEventListener("dispose", counter);
                node.getBlurMaterial(2).addEventListener("dispose", counter);
                node.getResolveMaterial().addEventListener("dispose", counter);
                node.dispose();
                expect.that(counter.calls).is(6);
            });
        });
    }
}
