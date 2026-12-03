// three.js examples/jsm/tsl/display/SSRNode.js (r188dev): screen space
// reflections, its mirror path (`stochastic` false): one reflected ray a
// pixel, marched in screen space through a pre-pass's depth, then a
// roughness-dependent blur. Without TSL, the inputs are textures (three.js's
// nodes): the beauty's colour, the pre-pass's DepthTexture and view
// normals, and optionally its metalness, roughness and F0 (an MRT written
// by `renderer.setMRT`, see renderers/common/MRT):
//
//     const m = THREE.mrt().set("normal", THREE.MRTOutput.normalView)
//         .set("metalrough", THREE.MRTOutput.metalnessRoughness)
//         .set("specular", THREE.MRTOutput.specularColorBlended);
//     // prePass: count 3, HalfFloatType, a DepthTexture; beauty: HalfFloatType
//     const options = new SSRNodeOptions();
//     options.camera = camera;
//     options.metalnessNode = prePass.textures[1];   // .r
//     options.roughnessNode = prePass.textures[1];
//     options.roughnessChannel = 1;                    // .g
//     options.specularNode = prePass.textures[2];
//     const reflection = ssr(beauty.texture, depthTexture, prePass.textures[0], options);
//     // each frame, after rendering the pre-pass and the beauty:
//     reflection.updateBefore(renderer);
//     // reflection.getTextureNode(): the blurred reflections (premultiplied
//     // by their coverage, coverage in alpha); add them to the beauty.
//
// Differences from three.js (docs/DEVIATIONS.md, "Render targets and
// post-processing"): textures for nodes, with channels; typed options; the
// uniforms are plain fields and the compile-time switches uniforms; only the
// mirror path (no stochastic rays, history, environment fallback or
// specularF90Node); the blur levels are separate targets resolved into one
// texture; DFGApprox for the DFG LUT; call updateBefore yourself, after the
// beauty (three.js reprojects the previous frame's).

import { GPURenderer } from "../../../renderers/GPURenderer";
import { RenderTarget, RenderTargetOptions } from "../../../renderers/RenderTarget";
import { MRT } from "../../../renderers/common/MRT";
import { Camera } from "../../../cameras/Camera";
import { PerspectiveCamera } from "../../../cameras/PerspectiveCamera";
import { ShaderMaterial, UniformBase, Uniform } from "../../../materials/ShaderMaterial";
import { Texture } from "../../../textures/Texture";
import { DepthTexture } from "../../../textures/DepthTexture";
import { Color } from "../../../math/Color";
import { Vector2 } from "../../../math/Vector2";
import { Matrix4 } from "../../../math/Matrix4";
import { HalfFloatType, LinearFilter } from "../../../constants";
import { ShaderDefinition, emptyTexture } from "../../shaders/PostShaders";
import { FullScreenQuad } from "../../postprocessing/Pass";
import { cameraNear, cameraFar, isPerspective } from "../../postprocessing/AOPassUtils";

/// The blurred levels above the raw reflections (three.js's
/// `_blurRenderTarget.texture.mipmaps`, five, the first a copy).
export const SSR_BLUR_LEVELS: i32 = 4;

/// SSRNode's options (three.js's SSRNodeOptions object). The nodes are
/// textures, read at a channel where three.js passes a swizzled node
/// (`prePassMetalRough.r`).
export class SSRNodeOptions {
    /// Only false (the mirror path) is ported; true logs once and traces
    /// mirrors.
    stochastic: bool = false;
    /// Per-pixel metalness (null: 0, so nothing reflects unless
    /// reflectNonMetals).
    metalnessNode: Texture? = null;
    metalnessChannel: i32 = 0;
    /// Per-pixel roughness (null: 0, and no blur: getTextureNode() is the
    /// raw reflections).
    roughnessNode: Texture? = null;
    roughnessChannel: i32 = 0;
    /// The material's F0 (an MRT's specularColorBlended); null: from
    /// metalness and diffuseNode.
    specularNode: Texture? = null;
    /// The base colour, for F0 when there is no specularNode (null: white).
    diffuseNode: Texture? = null;
    /// Also reflect dielectrics (false: metalness <= 0 is skipped).
    reflectNonMetals: bool = false;
    /// Bisect a hit toward the exact crossing.
    binaryRefine: bool = false;
    /// The camera the scene is rendered with (required: there is no pass
    /// node to take it from).
    camera: Camera? = null;
}

class SSRNodeShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRNodeShader", "three/shaders/post/ssr_node"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("cameraProjectionMatrix", new Uniform<Matrix4>(new Matrix4()));
        m.set("cameraProjectionMatrixInverse", new Uniform<Matrix4>(new Matrix4()));
        m.set("resolution", new Uniform<Vector2>(new Vector2()));
        m.set("cameraNear", new Uniform<f64>(0.1));
        m.set("cameraFar", new Uniform<f64>(2000));
        m.set("maxDistance", new Uniform<f64>(1));
        m.set("thickness", new Uniform<f64>(0.1));
        m.set("intensity", new Uniform<f64>(1));
        m.set("quality", new Uniform<f64>(0.5));
        m.set("maxLuminance", new Uniform<f64>(10));
        m.set("perspective", new Uniform<f64>(1));
        m.set("binaryRefine", new Uniform<f64>(0));
        m.set("reflectNonMetals", new Uniform<f64>(0));
        // -1: no texture.
        m.set("metalnessChannel", new Uniform<f64>(-1));
        m.set("roughnessChannel", new Uniform<f64>(-1));
        // 0: tSpecular is F0; 1: tSpecular is the diffuse colour; 2: neither.
        m.set("f0Mode", new Uniform<f64>(2));
        m.set("tColor", new Uniform<Texture>(emptyTexture()));
        m.set("tDepth", new Uniform<Texture>(emptyTexture()));
        m.set("tNormal", new Uniform<Texture>(emptyTexture()));
        m.set("tMetalness", new Uniform<Texture>(emptyTexture()));
        m.set("tRoughness", new Uniform<Texture>(emptyTexture()));
        m.set("tSpecular", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

class SSRNodeBlurShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRNodeBlurShader", "three/shaders/post/ssr_node_blur"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("size", new Uniform<f64>(2));
        m.set("separation", new Uniform<f64>(1));
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

class SSRNodeResolveShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRNodeResolveShader", "three/shaders/post/ssr_node_resolve"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("mips", new Uniform<f64>(<f64>SSR_BLUR_LEVELS));
        m.set("roughnessChannel", new Uniform<f64>(0));
        m.set("tLevel0", new Uniform<Texture>(emptyTexture()));
        m.set("tLevel1", new Uniform<Texture>(emptyTexture()));
        m.set("tLevel2", new Uniform<Texture>(emptyTexture()));
        m.set("tLevel3", new Uniform<Texture>(emptyTexture()));
        m.set("tLevel4", new Uniform<Texture>(emptyTexture()));
        m.set("tRoughness", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

/// The march (ssr_node.wgsl).
export const SSRNodeShader: ShaderDefinition = new SSRNodeShaderDefinition();
/// boxBlur as SSRNode's blur levels use it (ssr_node_blur.wgsl).
export const SSRNodeBlurShader: ShaderDefinition = new SSRNodeBlurShaderDefinition();
/// The roughness-selected blend of the levels (ssr_node_resolve.wgsl).
export const SSRNodeResolveShader: ShaderDefinition = new SSRNodeResolveShaderDefinition();

function halfFloatTarget(): RenderTarget {
    const o = new RenderTargetOptions();
    o.depthBuffer = false;
    o.type = HalfFloatType;
    o.minFilter = LinearFilter;
    o.magFilter = LinearFilter;
    return new RenderTarget(1, 1, o);
}

const _size = new Vector2();
const _clearColor = new Color();

export class SSRNode {
    readonly isSSRNode: bool = true;
    /// Always false here (see SSRNodeOptions.stochastic).
    stochastic: bool;
    /// The beauty pass's colour (linear, HalfFloatType).
    colorNode: Texture;
    /// The pre-pass's depth.
    depthNode: DepthTexture;
    /// The pre-pass's view-space normals (xyz).
    normalNode: Texture;
    metalnessNode: Texture?;
    metalnessChannel: i32;
    roughnessNode: Texture?;
    roughnessChannel: i32;
    specularNode: Texture?;
    diffuseNode: Texture?;
    camera: Camera;

    /// The resolution scale (0 to 1) of the reflections.
    resolutionScale: f64 = 1;
    /// How far a fragment can reflect (view units).
    maxDistance: f64 = 1;
    /// The cutoff between what counts as a hit and what does not.
    thickness: f64 = 0.1;
    /// A multiplier for the reflections.
    intensity: f64 = 1;
    /// Stochastic path only (no effect here).
    screenEdgeFade: f64 = 0.2;
    /// Luminance cap of a reflection.
    maxLuminance: f64 = 10;
    /// Steps per pixel of the ray's screen length (0 to 1).
    quality: f64 = 0.5;
    /// Stochastic path only (no effect here).
    mirrorBias: f64 = 0;
    /// Stochastic path only (no effect here).
    environmentIntensity: f64 = Math.PI;

    private _reflectNonMetals: bool;
    private _binaryRefine: bool;
    private _screenEdgeFadeBlack: bool = false;
    private _blurQuality: i32 = 2;
    private _stepExponent: f64 = 2;
    private _resolution: Vector2 = new Vector2();
    private _warnedStochastic: bool = false;

    private _ssrRenderTarget: RenderTarget;
    /// The blur levels 1 to 4 (three.js's mips of one target).
    private _blurRenderTargets: Array<RenderTarget> = [];
    /// The levels blended at each pixel's roughness (getTextureNode()).
    private _resolveRenderTarget: RenderTarget;
    private _ssrMaterial: ShaderMaterial;
    /// One a level (each its own spread).
    private _blurMaterials: Array<ShaderMaterial> = [];
    private _resolveMaterial: ShaderMaterial;
    private _quad: FullScreenQuad = new FullScreenQuad();

    constructor(colorNode: Texture, depthNode: DepthTexture, normalNode: Texture, options: SSRNodeOptions? = null) {
        const o = options != null ? options! : new SSRNodeOptions();
        this.stochastic = o.stochastic;
        this.colorNode = colorNode;
        this.depthNode = depthNode;
        this.normalNode = normalNode;
        this.metalnessNode = o.metalnessNode;
        this.metalnessChannel = o.metalnessChannel;
        this.roughnessNode = o.roughnessNode;
        this.roughnessChannel = o.roughnessChannel;
        this.specularNode = o.specularNode;
        this.diffuseNode = o.diffuseNode;
        this._reflectNonMetals = o.reflectNonMetals;
        this._binaryRefine = o.binaryRefine;
        // three.js takes the camera of the colour's pass node; without one it
        // throws. A default camera reflects nothing useful: pass one.
        this.camera = o.camera != null ? o.camera! : new PerspectiveCamera();

        this._ssrRenderTarget = halfFloatTarget();
        this._ssrRenderTarget.texture.name = "SSR / Reflections";
        for (let i = 0; i < SSR_BLUR_LEVELS; i++) {
            const t = halfFloatTarget();
            t.texture.name = "SSR / Blur / Mip " + (i + 1).toString();
            this._blurRenderTargets.push(t);
            const m = SSRNodeBlurShader.createMaterial();
            m.name = "SSRNode.Blur";
            m.uniform<Texture>("tDiffuse").value = this._ssrRenderTarget.texture;
            m.uniform<f64>("separation").value = <f64>(i + 1);
            this._blurMaterials.push(m);
        }
        this._resolveRenderTarget = halfFloatTarget();
        this._resolveRenderTarget.texture.name = "SSR / Blur";

        const ssr = SSRNodeShader.createMaterial();
        ssr.name = "SSRNode.SSR";
        this._ssrMaterial = ssr;
        const resolve = SSRNodeResolveShader.createMaterial();
        resolve.name = "SSRNode.Resolve";
        resolve.uniform<Texture>("tLevel0").value = this._ssrRenderTarget.texture;
        resolve.uniform<Texture>("tLevel1").value = this._blurRenderTargets[0].texture;
        resolve.uniform<Texture>("tLevel2").value = this._blurRenderTargets[1].texture;
        resolve.uniform<Texture>("tLevel3").value = this._blurRenderTargets[2].texture;
        resolve.uniform<Texture>("tLevel4").value = this._blurRenderTargets[3].texture;
        this._resolveMaterial = resolve;
        this.updateUniforms();
    }

    /// Non-linear step exponent (stochastic path only; no effect here).
    get stepExponent(): f64 { return this._stepExponent; }
    set stepExponent(value: f64) { this._stepExponent = value; }

    /// The blur kernel size, (2 x blurQuality + 1)² taps (1 to 3).
    get blurQuality(): i32 { return this._blurQuality; }
    set blurQuality(value: i32) { this._blurQuality = value; }

    /// Stochastic path only (no effect here).
    get screenEdgeFadeBlack(): bool { return this._screenEdgeFadeBlack; }
    set screenEdgeFadeBlack(value: bool) { this._screenEdgeFadeBlack = value; }

    /// Bisect hits toward the exact crossing (sharper, a few more reads).
    get binaryRefine(): bool { return this._binaryRefine; }
    set binaryRefine(value: bool) { this._binaryRefine = value; }

    /// Also reflect dielectrics (false: pixels of metalness <= 0 are skipped).
    get reflectNonMetals(): bool { return this._reflectNonMetals; }
    set reflectNonMetals(value: bool) { this._reflectNonMetals = value; }

    /// Whether the result is blurred by roughness (a roughnessNode is set).
    private isBlurred(): bool { return !this.stochastic && this.roughnessNode != null; }

    /// The result: the blurred reflections chosen by roughness, or the raw
    /// ones without a roughnessNode; premultiplied by their coverage, which
    /// is in alpha. Linear HalfFloat colour.
    getTextureNode(): Texture {
        return this.isBlurred() ? this._resolveRenderTarget.texture : this._ssrRenderTarget.texture;
    }

    /// The raw (unblurred) reflections' target.
    getRenderTarget(): RenderTarget { return this._ssrRenderTarget; }

    /// The stochastic path's hit distances: null here, as three.js's
    /// mirror path.
    getHitDistanceNode(): Texture? { return null; }

    /// The size of the effect (times resolutionScale).
    setSize(width: f64, height: f64): void {
        const w = <u32>Math.max(1, Math.round(this.resolutionScale * width));
        const h = <u32>Math.max(1, Math.round(this.resolutionScale * height));
        this._resolution.set(<f64>w, <f64>h);
        this._ssrRenderTarget.setSize(w, h);
        this._resolveRenderTarget.setSize(w, h);
        for (let i = 0; i < SSR_BLUR_LEVELS; i++) {
            // mip i + 1 of a w x h texture
            const s = <u32>(i + 1);
            this._blurRenderTargets[i].setSize(max<u32>(1, w >> s), max<u32>(1, h >> s));
        }
    }

    /// The material uniforms from the fields and the camera (updateBefore
    /// calls it; tests read the materials).
    updateUniforms(): void {
        const camera = this.camera;
        const m = this._ssrMaterial;
        m.uniform<Matrix4>("cameraProjectionMatrix").value.copy(camera.projectionMatrix);
        m.uniform<Matrix4>("cameraProjectionMatrixInverse").value.copy(camera.projectionMatrixInverse);
        m.uniform<Vector2>("resolution").value.copy(this._resolution);
        m.uniform<f64>("cameraNear").value = cameraNear(camera);
        m.uniform<f64>("cameraFar").value = cameraFar(camera);
        m.uniform<f64>("maxDistance").value = this.maxDistance;
        m.uniform<f64>("thickness").value = this.thickness;
        m.uniform<f64>("intensity").value = this.intensity;
        m.uniform<f64>("quality").value = this.quality;
        m.uniform<f64>("maxLuminance").value = this.maxLuminance;
        m.uniform<f64>("perspective").value = isPerspective(camera);
        m.uniform<f64>("binaryRefine").value = this._binaryRefine ? 1 : 0;
        m.uniform<f64>("reflectNonMetals").value = this._reflectNonMetals ? 1 : 0;
        const metal = this.metalnessNode, rough = this.roughnessNode;
        const specular = this.specularNode, diffuse = this.diffuseNode;
        m.uniform<f64>("metalnessChannel").value = metal != null ? <f64>this.metalnessChannel : -1;
        m.uniform<f64>("roughnessChannel").value = rough != null ? <f64>this.roughnessChannel : -1;
        m.uniform<f64>("f0Mode").value = specular != null ? 0 : diffuse != null ? 1 : 2;
        m.uniform<Texture>("tColor").value = this.colorNode;
        m.uniform<Texture>("tDepth").value = this.depthNode;
        m.uniform<Texture>("tNormal").value = this.normalNode;
        // Unused slots bind the normals (any 2D texture does).
        m.uniform<Texture>("tMetalness").value = metal != null ? metal! : this.normalNode;
        m.uniform<Texture>("tRoughness").value = rough != null ? rough! : this.normalNode;
        m.uniform<Texture>("tSpecular").value = specular != null ? specular! : diffuse != null ? diffuse! : this.normalNode;
        const size = <f64>this._blurQuality;
        for (let i = 0; i < SSR_BLUR_LEVELS; i++) this._blurMaterials[i].uniform<f64>("size").value = size;
        const r = this._resolveMaterial;
        r.uniform<f64>("roughnessChannel").value = <f64>this.roughnessChannel;
        r.uniform<Texture>("tRoughness").value = rough != null ? rough! : this.normalNode;
    }

    /// Renders the effect (three.js runs it once a frame before the
    /// pipeline's output): the reflections, then, with a roughnessNode, the
    /// blur levels and their roughness blend. Call it from draw(), after
    /// rendering the pre-pass and the beauty it reads. Restores the
    /// renderer's target, MRT, clear colour and autoClear.
    updateBefore(renderer: GPURenderer): void {
        if (this.stochastic && !this._warnedStochastic) {
            this._warnedStochastic = true;
            renderer.context.log("THREE.SSRNode: stochastic reflections are not ported; tracing mirrors.");
        }
        const size = renderer.getDrawingBufferSize(_size);
        this.setSize(size.x, size.y);
        this.updateUniforms();

        // reset the renderer state
        const target = renderer.getRenderTarget();
        const mrt: MRT? = renderer.getMRT();
        renderer.getClearColor(_clearColor);
        const clearAlpha = renderer.getClearAlpha();
        const autoClear = renderer.autoClear;
        renderer.setMRT(null);
        renderer.setClearColor<u32>(0);
        renderer.setClearAlpha(0);
        // every pass writes all of its pixels
        renderer.autoClear = false;

        // ssr
        this.draw(renderer, this._ssrMaterial, this._ssrRenderTarget);

        // blur (the levels above the raw reflections), and the roughness blend
        if (this.isBlurred()) {
            for (let i = 0; i < SSR_BLUR_LEVELS; i++) {
                this.draw(renderer, this._blurMaterials[i], this._blurRenderTargets[i]);
            }
            this.draw(renderer, this._resolveMaterial, this._resolveRenderTarget);
        }

        // restore
        renderer.setRenderTarget(target);
        renderer.setMRT(mrt);
        renderer.setClearColor<Color>(_clearColor);
        renderer.setClearAlpha(clearAlpha);
        renderer.autoClear = autoClear;
    }

    private draw(renderer: GPURenderer, material: ShaderMaterial, target: RenderTarget): void {
        renderer.setRenderTarget(target);
        this._quad.material = material;
        this._quad.render(renderer);
    }

    /// The march's, a blur level's (0 to 3: levels 1 to 4) and the
    /// resolve's materials (tests).
    getSSRMaterial(): ShaderMaterial { return this._ssrMaterial; }
    getBlurMaterial(level: i32): ShaderMaterial { return this._blurMaterials[level]; }
    getResolveMaterial(): ShaderMaterial { return this._resolveMaterial; }
    getBlurRenderTarget(level: i32): RenderTarget { return this._blurRenderTargets[level]; }

    /// Frees the targets and materials.
    dispose(): void {
        this._ssrRenderTarget.dispose();
        for (let i = 0; i < SSR_BLUR_LEVELS; i++) {
            this._blurRenderTargets[i].dispose();
            this._blurMaterials[i].dispose();
        }
        this._resolveRenderTarget.dispose();
        this._ssrMaterial.dispose();
        this._resolveMaterial.dispose();
        this._quad.dispose();
    }
}

/// three.js's `ssr(colorNode, depthNode, normalNode, options)`.
export function ssr(colorNode: Texture, depthNode: DepthTexture, normalNode: Texture,
                    options: SSRNodeOptions? = null): SSRNode {
    return new SSRNode(colorNode, depthNode, normalNode, options);
}
