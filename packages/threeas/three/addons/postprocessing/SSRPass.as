// three.js examples/jsm/postprocessing/SSRPass.js (r170): screen space
// reflections. The pass renders the scene itself (the beauty, into a
// HalfFloatType target with a DepthTexture; put it first, no RenderPass),
// then normals (MeshNormalMaterial) and, with `selects`, which objects
// reflect (white on black); the SSR shader marches each pixel's reflected
// ray in screen space, a blur softens the result, and the output is the
// beauty with the reflections over it. `groundReflector`, a
// ReflectorForSSRPass, mirrors the scene on a ground plane in the beauty.
//
//     const ssrPass = new SSRPass({
//         renderer: renderer, scene: scene, camera: camera, width: w, height: h,
//         groundReflector: groundReflector, selects: selects,
//     });
//     composer.addPass(ssrPass);
//     composer.addPass(new OutputPass());
//
// Differences from three.js (see docs/DEVIATIONS.md): the parameters are a
// typed SSRPassParameters; the defines are uniforms; the reflection and
// history targets are HalfFloatType; the reflections are composited over
// the beauty by a shader (SSRCompositeShader) rather than a blended copy;
// the camera's projection, near, far and kind are re-read every render.

import { GPURenderer } from "../../renderers/GPURenderer";
import { RenderTarget, RenderTargetOptions } from "../../renderers/RenderTarget";
import { Object3D } from "../../core/Object3D";
import { Camera } from "../../cameras/Camera";
import { PerspectiveCamera } from "../../cameras/PerspectiveCamera";
import { Scene } from "../../scenes/Scene";
import { FogBase } from "../../scenes/Fog";
import { ColorOrTexture } from "../../core/ColorOrTexture";
import { Mesh } from "../../objects/Mesh";
import { Line } from "../../objects/Line";
import { Points } from "../../objects/Points";
import { Sprite } from "../../objects/Sprite";
import { Material } from "../../materials/Material";
import { ShaderMaterial, UniformBase, Uniform } from "../../materials/ShaderMaterial";
import { MeshNormalMaterial } from "../../materials/MeshNormalMaterial";
import { MeshBasicMaterial } from "../../materials/MeshBasicMaterial";
import { Texture } from "../../textures/Texture";
import { DepthTexture } from "../../textures/DepthTexture";
import { Color } from "../../math/Color";
import { Vector2 } from "../../math/Vector2";
import { Matrix4 } from "../../math/Matrix4";
import { HalfFloatType, NearestFilter, NoBlending, UnsignedShortType } from "../../constants";
import { CopyShader, ShaderDefinition, emptyTexture } from "../shaders/PostShaders";
import { SSRShader, SSRDepthShader, SSRBlurShader } from "../shaders/SSRShader";
import { ReflectorForSSRPass } from "../objects/ReflectorForSSRPass";
import { Pass, FullScreenQuad } from "./Pass";
import { cameraNear, cameraFar, isPerspective, aoRenderPass, aoRenderOverride } from "./AOPassUtils";

/// SSRPass.OUTPUT: what the pass writes.
export class SSRPassOutput {
    readonly Default: i32 = 0;
    readonly SSR: i32 = 1;
    readonly Beauty: i32 = 3;
    readonly Depth: i32 = 4;
    readonly Normal: i32 = 5;
    readonly Metalness: i32 = 7;
}

/// SSRPass's constructor parameters (three.js's `{ renderer, scene, camera,
/// width, height, selects, bouncing, groundReflector }`).
export class SSRPassParameters {
    /// The renderer groundReflector renders with (null: the one rendering
    /// the pass).
    renderer: GPURenderer? = null;
    scene: Object3D? = null;
    camera: Camera? = null;
    width: f64 = 512;
    height: f64 = 512;
    /// The objects that reflect (null: all of them).
    selects: Array<Object3D>? = null;
    bouncing: bool = false;
    groundReflector: ReflectorForSSRPass? = null;
}

/// SSRPass's composite (Rive-only): the reflections over a base, as three.js's
/// SrcAlpha / OneMinusSrcAlpha blended copy (see ssr_composite.wgsl).
class SSRCompositeShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRCompositeShader", "three/shaders/post/ssr_composite"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("base", new Uniform<f64>(1));
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        m.set("tSSR", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

export const SSRCompositeShader: ShaderDefinition = new SSRCompositeShaderDefinition();

const _stack: Array<Object3D> = [];
const _noMaterials: Array<Material> = [];

export class SSRPass extends Pass {
    static readonly OUTPUT: SSRPassOutput = new SSRPassOutput();

    width: f64;
    height: f64;
    renderer: GPURenderer?;
    scene: Object3D;
    camera: Camera;
    groundReflector: ReflectorForSSRPass?;
    opacity: f64 = 0.5;
    output: i32 = 0;
    maxDistance: f64 = 180;
    thickness: f64 = 0.018;
    tempColor: Color = new Color();
    /// Whether `selects` is set (only those objects reflect).
    selective: bool;
    blur: bool = true;

    beautyRenderTarget: RenderTarget;
    prevRenderTarget: RenderTarget;
    normalRenderTarget: RenderTarget;
    metalnessRenderTarget: RenderTarget;
    ssrRenderTarget: RenderTarget;
    blurRenderTarget: RenderTarget;
    blurRenderTarget2: RenderTarget;

    ssrMaterial: ShaderMaterial;
    normalMaterial: MeshNormalMaterial;
    metalnessOnMaterial: MeshBasicMaterial;
    metalnessOffMaterial: MeshBasicMaterial;
    blurMaterial: ShaderMaterial;
    blurMaterial2: ShaderMaterial;
    depthRenderMaterial: ShaderMaterial;
    copyMaterial: ShaderMaterial;
    /// The reflections over the beauty (three.js's blended copyMaterial).
    compositeMaterial: ShaderMaterial;
    fsQuad: FullScreenQuad;
    originalClearColor: Color = new Color();

    private _selects: Array<Object3D>?;
    private _bouncing: bool;
    private _distanceAttenuation: bool = true;
    private _fresnel: bool = true;
    private _infiniteThick: bool = false;
    // prevRenderTarget holds something (it starts undefined).
    private _prevCleared: bool = false;
    // What renderMetalness swapped or hid, to restore.
    private _swapped: Array<Object3D> = [];
    private _swappedMaterials: Array<Material> = [];
    private _swappedGroups: Array<Array<Material>> = [];
    private _hidden: Array<Object3D> = [];

    constructor(parameters: SSRPassParameters) {
        super();
        const p = parameters;
        this.width = p.width;
        this.height = p.height;
        this.clear = true;
        this.renderer = p.renderer;
        this.scene = p.scene != null ? p.scene! : new Scene();
        const camera = p.camera != null ? p.camera! : new PerspectiveCamera();
        this.camera = camera;
        this.groundReflector = p.groundReflector;
        this._selects = p.selects;
        this.selective = p.selects != null;
        this._bouncing = p.bouncing;
        const width = this.width, height = this.height;
        const w = <u32>Math.max(1, width), h = <u32>Math.max(1, height);

        // beauty render target with depth buffer
        const depthTexture = new DepthTexture(1, 1, UnsignedShortType);
        depthTexture.minFilter = NearestFilter;
        depthTexture.magFilter = NearestFilter;
        const beauty = new RenderTargetOptions();
        beauty.minFilter = NearestFilter;
        beauty.magFilter = NearestFilter;
        beauty.type = HalfFloatType;
        beauty.depthTexture = depthTexture;
        beauty.depthBuffer = true;
        this.beautyRenderTarget = new RenderTarget(w, h, beauty);

        // for bouncing (HalfFloatType: three.js's UnsignedByteType target
        // holds linear colour; one here would hold tone-mapped sRGB).
        this.prevRenderTarget = new RenderTarget(w, h,
            { minFilter: NearestFilter, magFilter: NearestFilter, type: HalfFloatType });

        // normal render target
        this.normalRenderTarget = new RenderTarget(w, h,
            { minFilter: NearestFilter, magFilter: NearestFilter, type: HalfFloatType });

        // metalness render target
        this.metalnessRenderTarget = new RenderTarget(w, h,
            { minFilter: NearestFilter, magFilter: NearestFilter, type: HalfFloatType });

        // ssr render target (HalfFloatType, as prevRenderTarget)
        this.ssrRenderTarget = new RenderTarget(w, h,
            { minFilter: NearestFilter, magFilter: NearestFilter, type: HalfFloatType });
        this.blurRenderTarget = this.ssrRenderTarget.clone();
        this.blurRenderTarget2 = this.ssrRenderTarget.clone();

        // ssr material
        const ssr = SSRShader.createMaterial();
        ssr.uniform<f64>("maxStep").value = Math.sqrt(width * width + height * height);
        ssr.uniform<Texture>("tDiffuse").value = this._bouncing ? this.prevRenderTarget.texture
            : this.beautyRenderTarget.texture;
        ssr.uniform<Texture>("tNormal").value = this.normalRenderTarget.texture;
        ssr.uniform<f64>("selective").value = this.selective ? 1 : 0;
        ssr.uniform<Texture>("tMetalness").value = this.metalnessRenderTarget.texture;
        ssr.uniform<Texture>("tDepth").value = depthTexture;
        ssr.uniform<f64>("cameraNear").value = cameraNear(camera);
        ssr.uniform<f64>("cameraFar").value = cameraFar(camera);
        ssr.uniform<f64>("perspective").value = isPerspective(camera);
        ssr.uniform<f64>("thickness").value = this.thickness;
        ssr.uniform<Vector2>("resolution").value.set(width, height);
        ssr.uniform<Matrix4>("cameraProjectionMatrix").value.copy(camera.projectionMatrix);
        ssr.uniform<Matrix4>("cameraInverseProjectionMatrix").value.copy(camera.projectionMatrixInverse);
        this.ssrMaterial = ssr;

        // normal material
        this.normalMaterial = new MeshNormalMaterial();
        this.normalMaterial.blending = NoBlending;

        // metalnessOn material
        this.metalnessOnMaterial = new MeshBasicMaterial({ color: 0xffffff });

        // metalnessOff material
        this.metalnessOffMaterial = new MeshBasicMaterial({ color: 0x000000 });

        // blur material
        const blur = SSRBlurShader.createMaterial();
        blur.uniform<Texture>("tDiffuse").value = this.ssrRenderTarget.texture;
        blur.uniform<Vector2>("resolution").value.set(width, height);
        this.blurMaterial = blur;

        // blur material 2
        const blur2 = SSRBlurShader.createMaterial();
        blur2.uniform<Texture>("tDiffuse").value = this.blurRenderTarget.texture;
        blur2.uniform<Vector2>("resolution").value.set(width, height);
        this.blurMaterial2 = blur2;

        // material for rendering the depth
        const depth = SSRDepthShader.createMaterial();
        depth.uniform<Texture>("tDepth").value = depthTexture;
        depth.uniform<f64>("cameraNear").value = cameraNear(camera);
        depth.uniform<f64>("cameraFar").value = cameraFar(camera);
        depth.uniform<f64>("perspective").value = isPerspective(camera);
        this.depthRenderMaterial = depth;

        // material for rendering the content of a render target
        this.copyMaterial = CopyShader.createMaterial();
        this.compositeMaterial = SSRCompositeShader.createMaterial();

        this.fsQuad = new FullScreenQuad();
    }

    /// The objects that reflect (null: all). Setting it sets `selective`.
    get selects(): Array<Object3D>? { return this._selects; }
    set selects(val: Array<Object3D>?) {
        if (this._selects === val) return;
        this._selects = val;
        this.selective = val != null;
        this.ssrMaterial.uniform<f64>("selective").value = val != null ? 1 : 0;
    }

    /// Reflections of reflections: the SSR shader reads the previous
    /// frame's output instead of the beauty.
    get bouncing(): bool { return this._bouncing; }
    set bouncing(val: bool) {
        if (this._bouncing == val) return;
        this._bouncing = val;
        this.ssrMaterial.uniform<Texture>("tDiffuse").value = val ? this.prevRenderTarget.texture
            : this.beautyRenderTarget.texture;
    }

    /// Fade the reflections with the reflected point's distance.
    get distanceAttenuation(): bool { return this._distanceAttenuation; }
    set distanceAttenuation(val: bool) {
        if (this._distanceAttenuation == val) return;
        this._distanceAttenuation = val;
        this.ssrMaterial.uniform<f64>("distanceAttenuation").value = val ? 1 : 0;
    }

    /// Fade the reflections where the view meets the surface head on.
    get fresnel(): bool { return this._fresnel; }
    set fresnel(val: bool) {
        if (this._fresnel == val) return;
        this._fresnel = val;
        this.ssrMaterial.uniform<f64>("fresnel").value = val ? 1 : 0;
    }

    /// Treat everything behind the depth buffer as solid (no `thickness`).
    get infiniteThick(): bool { return this._infiniteThick; }
    set infiniteThick(val: bool) {
        if (this._infiniteThick == val) return;
        this._infiniteThick = val;
        this.ssrMaterial.uniform<f64>("infiniteThick").value = val ? 1 : 0;
    }

    override dispose(): void {
        // dispose render targets
        this.beautyRenderTarget.dispose();
        this.prevRenderTarget.dispose();
        this.normalRenderTarget.dispose();
        this.metalnessRenderTarget.dispose();
        this.ssrRenderTarget.dispose();
        this.blurRenderTarget.dispose();
        this.blurRenderTarget2.dispose();

        // dispose materials
        this.normalMaterial.dispose();
        this.metalnessOnMaterial.dispose();
        this.metalnessOffMaterial.dispose();
        this.blurMaterial.dispose();
        this.blurMaterial2.dispose();
        this.copyMaterial.dispose();
        this.compositeMaterial.dispose();
        this.depthRenderMaterial.dispose();
        this.ssrMaterial.dispose();

        // dispose full screen quad
        this.fsQuad.dispose();
    }

    override render(renderer: GPURenderer, writeBuffer: RenderTarget, readBuffer: RenderTarget, deltaTime: f64,
                    maskActive: bool): void {
        // render beauty and depth
        renderer.setRenderTarget(this.beautyRenderTarget);
        renderer.clear();
        const groundReflector = this.groundReflector;
        if (groundReflector != null) {
            groundReflector.visible = false;
            groundReflector.doRender(this.renderer != null ? this.renderer! : renderer, this.scene, this.camera);
            groundReflector.visible = true;
        }

        renderer.render(this.scene, this.camera);
        if (groundReflector != null) groundReflector.visible = false;

        // render normals
        this.renderOverride(renderer, this.normalMaterial, this.normalRenderTarget, 0, 0);

        // render metalnesses
        if (this.selective) {
            this.renderMetalness(renderer, this.metalnessOnMaterial, this.metalnessRenderTarget, 0, 0);
        }

        // history starts undefined (three.js's WebGL zero-fills it)
        if (this._bouncing && !this._prevCleared) {
            this.renderClear(renderer, this.prevRenderTarget);
            this._prevCleared = true;
        }

        // render SSR (the camera as it is now)
        const camera = this.camera;
        const m = this.ssrMaterial;
        m.uniform<f64>("opacity").value = this.opacity;
        m.uniform<f64>("maxDistance").value = this.maxDistance;
        m.uniform<f64>("thickness").value = this.thickness;
        m.uniform<f64>("cameraNear").value = cameraNear(camera);
        m.uniform<f64>("cameraFar").value = cameraFar(camera);
        m.uniform<f64>("perspective").value = isPerspective(camera);
        m.uniform<Matrix4>("cameraProjectionMatrix").value.copy(camera.projectionMatrix);
        m.uniform<Matrix4>("cameraInverseProjectionMatrix").value.copy(camera.projectionMatrixInverse);
        this.renderPass(renderer, m, this.ssrRenderTarget);

        // render blur
        if (this.blur) {
            this.renderPass(renderer, this.blurMaterial, this.blurRenderTarget);
            this.renderPass(renderer, this.blurMaterial2, this.blurRenderTarget2);
        }

        // output result to screen
        const target: RenderTarget? = this.renderToScreen ? null : writeBuffer;
        const reflections = this.blur ? this.blurRenderTarget2.texture : this.ssrRenderTarget.texture;
        const out = this.output;
        if (out == SSRPass.OUTPUT.Default) {
            if (this._bouncing) {
                this.composite(renderer, this.beautyRenderTarget.texture, reflections, this.prevRenderTarget);
                this.copy(renderer, this.prevRenderTarget.texture, target);
            } else {
                this.composite(renderer, this.beautyRenderTarget.texture, reflections, target);
            }
        } else if (out == SSRPass.OUTPUT.SSR) {
            // The reflections alone, premultiplied for the composer's buffer.
            this.composite(renderer, null, reflections, target);
            if (this._bouncing) {
                const base = this.blur ? this.blurRenderTarget2.texture : this.beautyRenderTarget.texture;
                this.composite(renderer, base, this.ssrRenderTarget.texture, this.prevRenderTarget);
            }
        } else if (out == SSRPass.OUTPUT.Beauty) {
            this.copy(renderer, this.beautyRenderTarget.texture, target);
        } else if (out == SSRPass.OUTPUT.Depth) {
            const d = this.depthRenderMaterial;
            d.uniform<f64>("cameraNear").value = cameraNear(camera);
            d.uniform<f64>("cameraFar").value = cameraFar(camera);
            d.uniform<f64>("perspective").value = isPerspective(camera);
            this.renderPass(renderer, d, target);
        } else if (out == SSRPass.OUTPUT.Normal) {
            this.copy(renderer, this.normalRenderTarget.texture, target);
        } else if (out == SSRPass.OUTPUT.Metalness) {
            this.copy(renderer, this.metalnessRenderTarget.texture, target);
        } else {
            const c = renderer.context;
            c.log("THREE.SSRPass: Unknown output type.");
        }
    }

    /// `passMaterial` on the fullscreen quad into `renderTarget` (null: the
    /// screen), cleared first to `clearColor` (a hex; -1: no clear).
    renderPass(renderer: GPURenderer, passMaterial: Material, renderTarget: RenderTarget?, clearColor: i64 = -1,
               clearAlpha: f64 = 0): void {
        aoRenderPass(renderer, this.fsQuad, passMaterial, renderTarget, clearColor, clearAlpha);
    }

    /// The scene with `overrideMaterial` into `renderTarget`.
    renderOverride(renderer: GPURenderer, overrideMaterial: Material, renderTarget: RenderTarget?,
                   clearColor: i64 = -1, clearAlpha: f64 = 0): void {
        aoRenderOverride(renderer, this.scene, this.camera, overrideMaterial, renderTarget, clearColor, clearAlpha);
    }

    /// The scene with the `selects` in `overrideMaterial` (white) and every
    /// other visible mesh, line and points in metalnessOffMaterial (black),
    /// without background or fog, into `renderTarget`. Sprites, whose
    /// material is a SpriteMaterial, are hidden.
    renderMetalness(renderer: GPURenderer, overrideMaterial: Material, renderTarget: RenderTarget?,
                    clearColor: i64 = -1, clearAlpha: f64 = 0): void {
        renderer.getClearColor(this.originalClearColor);
        const originalClearAlpha = renderer.getClearAlpha();
        const originalAutoClear = renderer.autoClear;
        let originalBackground: ColorOrTexture? = null;
        let originalFog: FogBase? = null;
        const scene = this.scene;
        const isScene = scene instanceof Scene;
        if (isScene) {
            const s = scene as Scene;
            originalBackground = s.background;
            originalFog = s.fog;
            s.background = null;
            s.fog = null;
        }

        renderer.setRenderTarget(renderTarget);
        renderer.autoClear = false;
        if (clearColor >= 0) {
            renderer.setClearColor<u32>(<u32>clearColor);
            renderer.setClearAlpha(clearAlpha);
            renderer.clear();
        }

        // traverseVisible: swap the materials (and hide the sprites).
        const selects = this._selects;
        const swapped = this._swapped;
        const materials = this._swappedMaterials;
        const groups = this._swappedGroups;
        const hidden = this._hidden;
        swapped.length = 0;
        materials.length = 0;
        groups.length = 0;
        hidden.length = 0;
        const stack = _stack;
        stack.length = 0;
        stack.push(scene);
        while (stack.length > 0) {
            const child = stack.pop();
            if (!child.visible) continue;
            const on = selects != null && selects!.includes(child);
            const material = on ? overrideMaterial : this.metalnessOffMaterial;
            if (child instanceof Mesh) {
                const mesh = child as Mesh;
                swapped.push(child);
                materials.push(mesh.material);
                groups.push(mesh.materials);
                mesh.material = material;
                mesh.materials = _noMaterials;
            } else if (child instanceof Line) {
                const line = child as Line;
                swapped.push(child);
                materials.push(line.material);
                groups.push(_noMaterials);
                line.material = material;
            } else if (child instanceof Points) {
                const points = child as Points;
                swapped.push(child);
                materials.push(points.material);
                groups.push(_noMaterials);
                points.material = material;
            } else if (child instanceof Sprite) {
                child.visible = false;
                hidden.push(child);
                continue;
            }
            const children = child.children;
            for (let i = 0; i < children.length; i++) stack.push(children[i]);
        }
        renderer.render(scene, this.camera);
        for (let i = 0; i < swapped.length; i++) {
            const child = swapped[i];
            if (child instanceof Mesh) {
                const mesh = child as Mesh;
                mesh.material = materials[i];
                mesh.materials = groups[i];
            } else if (child instanceof Line) {
                (child as Line).material = materials[i];
            } else if (child instanceof Points) {
                (child as Points).material = materials[i];
            }
        }
        for (let i = 0; i < hidden.length; i++) hidden[i].visible = true;
        swapped.length = 0;
        materials.length = 0;
        groups.length = 0;
        hidden.length = 0;

        // restore original state
        renderer.autoClear = originalAutoClear;
        renderer.setClearColor<Color>(this.originalClearColor);
        renderer.setClearAlpha(originalClearAlpha);
        if (isScene) {
            const s = scene as Scene;
            s.background = originalBackground;
            s.fog = originalFog;
        }
    }

    override setSize(width: f64, height: f64): void {
        this.width = width;
        this.height = height;
        const w = <u32>Math.max(1, width), h = <u32>Math.max(1, height);

        this.ssrMaterial.uniform<f64>("maxStep").value = Math.sqrt(width * width + height * height);
        this.beautyRenderTarget.setSize(w, h);
        this.prevRenderTarget.setSize(w, h);
        this.ssrRenderTarget.setSize(w, h);
        this.normalRenderTarget.setSize(w, h);
        this.metalnessRenderTarget.setSize(w, h);
        this.blurRenderTarget.setSize(w, h);
        this.blurRenderTarget2.setSize(w, h);
        this._prevCleared = false;

        this.ssrMaterial.uniform<Vector2>("resolution").value.set(width, height);
        this.ssrMaterial.uniform<Matrix4>("cameraProjectionMatrix").value.copy(this.camera.projectionMatrix);
        this.ssrMaterial.uniform<Matrix4>("cameraInverseProjectionMatrix").value.copy(this.camera.projectionMatrixInverse);

        this.blurMaterial.uniform<Vector2>("resolution").value.set(width, height);
        this.blurMaterial2.uniform<Vector2>("resolution").value.set(width, height);
    }

    // The reflections `ssr` over `base` (null: none) into `target`: three.js's
    // NoBlending copy of the base then NormalBlending copy of the reflections.
    private composite(renderer: GPURenderer, base: Texture?, ssr: Texture, target: RenderTarget?): void {
        const c = this.compositeMaterial;
        c.uniform<f64>("base").value = base != null ? 1 : 0;
        c.uniform<Texture>("tDiffuse").value = base != null ? base! : ssr;
        c.uniform<Texture>("tSSR").value = ssr;
        this.renderPass(renderer, c, target);
    }

    // A NoBlending copy of `texture` into `target`.
    private copy(renderer: GPURenderer, texture: Texture, target: RenderTarget?): void {
        this.copyMaterial.uniform<Texture>("tDiffuse").value = texture;
        this.renderPass(renderer, this.copyMaterial, target);
    }

    private renderClear(renderer: GPURenderer, target: RenderTarget): void {
        renderer.getClearColor(this.originalClearColor);
        const originalClearAlpha = renderer.getClearAlpha();
        renderer.setRenderTarget(target);
        renderer.setClearColor<u32>(0);
        renderer.setClearAlpha(0);
        renderer.clear();
        renderer.setClearColor<Color>(this.originalClearColor);
        renderer.setClearAlpha(originalClearAlpha);
    }
}
