// three.js examples/jsm/objects/ReflectorForSSRPass.js (r170): the planar
// ground reflector SSRPass's `groundReflector` option draws under the
// screen space reflections. SSRPass calls doRender before its beauty
// render: the scene is rendered from the camera mirrored in the
// reflector's plane (its local XY plane, facing +Z), with a global
// clipping plane at y = -clipBias, into a HalfFloatType render target;
// with `useDepthTexture` the material fades the reflection with the
// reflected point's height (`distanceAttenuation`), `fresnel` and
// `opacity`, and is transparent.
//
//     const groundReflector = new ReflectorForSSRPass(new PlaneGeometry(1, 1), {
//         clipBias: 0.0003, textureWidth: w, textureHeight: h, color: 0x888888,
//         useDepthTexture: true,
//     });
//     groundReflector.material.depthWrite = false;
//     groundReflector.rotation.x = -Math.PI / 2;
//     groundReflector.visible = false;
//     scene.add(groundReflector);
//
// Differences from three.js (see docs/DEVIATIONS.md): the options are a
// typed ReflectorForSSRPassOptions (`color` a hex number, `shader` a
// ShaderDefinition, `resolution` defaulting to the texture size, as there
// is no window); the defines are uniforms (`distanceAttenuation`,
// `fresnel`, `useDepthTexture`: 1 or 0); without useDepthTexture `tDepth`
// is a DepthTexture never rendered; dispose() is Rive-only.

import { Mesh } from "../../objects/Mesh";
import { Object3D } from "../../core/Object3D";
import { BufferGeometry } from "../../core/BufferGeometry";
import { Camera } from "../../cameras/Camera";
import { PerspectiveCamera } from "../../cameras/PerspectiveCamera";
import { ShaderMaterial, UniformBase, Uniform } from "../../materials/ShaderMaterial";
import { Color } from "../../math/Color";
import { Matrix4 } from "../../math/Matrix4";
import { Plane } from "../../math/Plane";
import { Vector2 } from "../../math/Vector2";
import { Vector3 } from "../../math/Vector3";
import { Texture } from "../../textures/Texture";
import { DepthTexture } from "../../textures/DepthTexture";
import { RenderTarget, RenderTargetOptions } from "../../renderers/RenderTarget";
import { GPURenderer } from "../../renderers/GPURenderer";
import { ShaderDefinition, emptyTexture } from "../shaders/PostShaders";
import { HalfFloatType, UnsignedShortType, NearestFilter } from "../../constants";
import { cameraNear, cameraFar } from "../postprocessing/AOPassUtils";

/// ReflectorForSSRPass's options (three.js's options object).
export class ReflectorForSSRPassOptions {
    /// The reflection's tint (hex), blended with it (overlay).
    color: u32 = 0x7F7F7F;
    /// The render target's size in pixels (0: 512, as three.js's `||`).
    textureWidth: i32 = 512;
    textureHeight: i32 = 512;
    /// The global clipping plane's constant: the reflected render keeps
    /// y >= -clipBias.
    clipBias: f64 = 0;
    /// The shader (null: ReflectorForSSRPass.ReflectorShader).
    shader: ShaderDefinition? = null;
    /// Keep the reflection's depth: the material fades it with height and
    /// is transparent.
    useDepthTexture: bool = false;
    /// The drawing size in pixels (null: textureWidth x textureHeight;
    /// three.js: the window's size).
    resolution: Vector2? = null;
}

class ReflectorForSSRShaderDefinition extends ShaderDefinition {
    constructor() { super("ReflectorShader", "three/shaders/objects/reflector_for_ssr"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("color", new Uniform<Color>(new Color(0x7F7F7F)));
        m.set("maxDistance", new Uniform<f64>(180));
        m.set("textureMatrix", new Uniform<Matrix4>(new Matrix4()));
        m.set("opacity", new Uniform<f64>(0.5));
        m.set("fresnelCoe", new Uniform<f64>(0));
        m.set("virtualCameraNear", new Uniform<f64>(0));
        m.set("virtualCameraFar", new Uniform<f64>(0));
        m.set("virtualCameraProjectionMatrix", new Uniform<Matrix4>(new Matrix4()));
        m.set("virtualCameraMatrixWorld", new Uniform<Matrix4>(new Matrix4()));
        m.set("virtualCameraProjectionMatrixInverse", new Uniform<Matrix4>(new Matrix4()));
        m.set("resolution", new Uniform<Vector2>(new Vector2()));
        // The defines (DISTANCE_ATTENUATION, FRESNEL, useDepthTexture).
        m.set("distanceAttenuation", new Uniform<f64>(1));
        m.set("fresnel", new Uniform<f64>(1));
        m.set("useDepthTexture", new Uniform<f64>(0));
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        m.set("tDepth", new Uniform<Texture>(new DepthTexture()));
        return m;
    }
}

export class ReflectorForSSRPass extends Mesh {
    readonly isReflectorForSSRPass: bool = true;
    needsUpdate: bool = false;
    maxDistance: f64 = 180;
    opacity: f64 = 0.5;
    color: Color;
    resolution: Vector2;
    /// The mirrored camera the reflection renders from.
    readonly virtualCamera: PerspectiveCamera = new PerspectiveCamera();
    /// Maps the reflector's local positions to the reflection's texture
    /// coordinates (the shader's `textureMatrix`).
    readonly textureMatrix: Matrix4 = new Matrix4();

    private _distanceAttenuation: bool = true;
    private _fresnel: bool = true;
    private renderTarget: RenderTarget;
    private shaderMaterial: ShaderMaterial;
    private globalPlanes: Array<Plane>;
    private yAxis: Vector3 = new Vector3(0, 1, 0);
    private vecTemp0: Vector3 = new Vector3();
    private vecTemp1: Vector3 = new Vector3();
    private normal: Vector3 = new Vector3();
    private reflectorWorldPosition: Vector3 = new Vector3();
    private cameraWorldPosition: Vector3 = new Vector3();
    private rotationMatrix: Matrix4 = new Matrix4();
    private lookAtPosition: Vector3 = new Vector3(0, 0, -1);
    private view: Vector3 = new Vector3();
    private target: Vector3 = new Vector3();

    static ReflectorShader: ShaderDefinition = new ReflectorForSSRShaderDefinition();

    constructor(geometry: BufferGeometry, options: ReflectorForSSRPassOptions? = null) {
        super(geometry);
        this.type = "ReflectorForSSRPass";
        const o = options != null ? options! : new ReflectorForSSRPassOptions();
        this.color = new Color(<f64>o.color);
        const textureWidth = o.textureWidth > 0 ? o.textureWidth : 512;
        const textureHeight = o.textureHeight > 0 ? o.textureHeight : 512;
        const clipBias = o.clipBias;
        const shader = o.shader != null ? o.shader! : ReflectorForSSRPass.ReflectorShader;
        const useDepthTexture = o.useDepthTexture;
        this.resolution = o.resolution != null ? o.resolution!.clone()
            : new Vector2(<f64>textureWidth, <f64>textureHeight);

        const parameters = new RenderTargetOptions();
        parameters.type = HalfFloatType;
        if (useDepthTexture) {
            const depthTexture = new DepthTexture(1, 1, UnsignedShortType);
            depthTexture.minFilter = NearestFilter;
            depthTexture.magFilter = NearestFilter;
            parameters.depthTexture = depthTexture;
        }
        this.renderTarget = new RenderTarget(<u32>textureWidth, <u32>textureHeight, parameters);

        const material = new ShaderMaterial({
            shader: shader.shader, vertexEntryPoint: shader.vertexEntryPoint,
            fragmentEntryPoint: shader.fragmentEntryPoint,
        });
        material.name = shader.name;
        material.transparent = useDepthTexture;
        material.uniforms = shader.uniforms();
        material.uniform<Texture>("tDiffuse").value = this.renderTarget.texture;
        material.uniform<Color>("color").value = this.color;
        material.uniform<Matrix4>("textureMatrix").value = this.textureMatrix;
        if (material.uniforms.has("useDepthTexture")) {
            material.uniform<f64>("useDepthTexture").value = useDepthTexture ? 1 : 0;
        }
        if (useDepthTexture) {
            material.uniform<Texture>("tDepth").value = this.renderTarget.depthTexture!;
        }
        this.material = material;
        this.shaderMaterial = material;

        this.globalPlanes = [new Plane(new Vector3(0, 1, 0), clipBias)];
    }

    get distanceAttenuation(): bool { return this._distanceAttenuation; }
    set distanceAttenuation(val: bool) {
        if (this._distanceAttenuation == val) return;
        this._distanceAttenuation = val;
        this.setFlag("distanceAttenuation", val);
    }

    get fresnel(): bool { return this._fresnel; }
    set fresnel(val: bool) {
        if (this._fresnel == val) return;
        this._fresnel = val;
        this.setFlag("fresnel", val);
    }

    private setFlag(name: string, val: bool): void {
        const m = this.shaderMaterial;
        if (m.uniforms.has(name)) m.uniform<f64>(name).value = val ? 1 : 0;
    }

    private setNumber(name: string, value: f64): void {
        const m = this.shaderMaterial;
        if (m.uniforms.has(name)) m.uniform<f64>(name).value = value;
    }

    private setMatrix(name: string, value: Matrix4): void {
        const m = this.shaderMaterial;
        if (m.uniforms.has(name)) m.uniform<Matrix4>(name).value.copy(value);
    }

    /// Renders the reflection for `camera` into the render target (SSRPass
    /// calls it, with the reflector hidden, before its beauty render).
    doRender(renderer: GPURenderer, scene: Object3D, camera: Camera): void {
        const material = this.shaderMaterial;
        this.setNumber("maxDistance", this.maxDistance);
        material.uniform<Color>("color").value = this.color;
        this.setNumber("opacity", this.opacity);

        const vecTemp0 = this.vecTemp0;
        const vecTemp1 = this.vecTemp1;
        vecTemp0.copy(camera.position).normalize();
        vecTemp1.copy(vecTemp0).reflect(this.yAxis);
        // TODO (three.js): Also need to use glsl viewPosition and viewNormal per pixel.
        this.setNumber("fresnelCoe", (vecTemp0.dot(vecTemp1) + 1) / 2);

        const virtualCamera = this.virtualCamera;
        const normal = this.normal;
        const view = this.view;
        const target = this.target;
        const rotationMatrix = this.rotationMatrix;
        const lookAtPosition = this.lookAtPosition;
        const reflectorWorldPosition = this.reflectorWorldPosition;
        const cameraWorldPosition = this.cameraWorldPosition;

        // Called before the render that updates world matrices (three.js
        // reads the previous frame's): bring both up to date first.
        this.updateWorldMatrix(true, false);
        camera.updateWorldMatrix(true, false);

        reflectorWorldPosition.setFromMatrixPosition(this.matrixWorld);
        cameraWorldPosition.setFromMatrixPosition(camera.matrixWorld);

        rotationMatrix.extractRotation(this.matrixWorld);

        normal.set(0, 0, 1);
        normal.applyMatrix4(rotationMatrix);

        view.subVectors(reflectorWorldPosition, cameraWorldPosition);

        // Avoid rendering when reflector is facing away
        if (view.dot(normal) > 0) return;

        view.reflect(normal).negate();
        view.add(reflectorWorldPosition);

        rotationMatrix.extractRotation(camera.matrixWorld);

        lookAtPosition.set(0, 0, -1);
        lookAtPosition.applyMatrix4(rotationMatrix);
        lookAtPosition.add(cameraWorldPosition);

        target.subVectors(reflectorWorldPosition, lookAtPosition);
        target.reflect(normal).negate();
        target.add(reflectorWorldPosition);

        virtualCamera.position.copy(view);
        virtualCamera.up.set(0, 1, 0);
        virtualCamera.up.applyMatrix4(rotationMatrix);
        virtualCamera.up.reflect(normal);
        virtualCamera.lookAt<Vector3>(target);

        virtualCamera.far = cameraFar(camera); // Used in WebGLBackground

        virtualCamera.updateMatrixWorld();
        virtualCamera.projectionMatrix.copy(camera.projectionMatrix);
        virtualCamera.projectionMatrixInverse.copy(camera.projectionMatrixInverse);

        this.setNumber("virtualCameraNear", cameraNear(camera));
        this.setNumber("virtualCameraFar", cameraFar(camera));
        this.setMatrix("virtualCameraMatrixWorld", virtualCamera.matrixWorld);
        this.setMatrix("virtualCameraProjectionMatrix", camera.projectionMatrix);
        this.setMatrix("virtualCameraProjectionMatrixInverse", camera.projectionMatrixInverse);
        if (material.uniforms.has("resolution")) material.uniform<Vector2>("resolution").value.copy(this.resolution);

        // Update the texture matrix
        const textureMatrix = this.textureMatrix;
        textureMatrix.set(
            0.5, 0.0, 0.0, 0.5,
            0.0, 0.5, 0.0, 0.5,
            0.0, 0.0, 0.5, 0.5,
            0.0, 0.0, 0.0, 1.0
        );
        textureMatrix.multiply(virtualCamera.projectionMatrix);
        textureMatrix.multiply(virtualCamera.matrixWorldInverse);
        textureMatrix.multiply(this.matrixWorld);

        const currentRenderTarget = renderer.getRenderTarget();

        const currentShadowAutoUpdate = renderer.shadowMap.autoUpdate;
        const currentClippingPlanes = renderer.clippingPlanes;

        renderer.shadowMap.autoUpdate = false; // Avoid re-computing shadows
        renderer.clippingPlanes = this.globalPlanes;

        renderer.setRenderTarget(this.renderTarget);

        if (renderer.autoClear == false) renderer.clear();
        renderer.render(scene, virtualCamera);

        renderer.shadowMap.autoUpdate = currentShadowAutoUpdate;
        renderer.clippingPlanes = currentClippingPlanes;

        renderer.setRenderTarget(currentRenderTarget);
    }

    getRenderTarget(): RenderTarget {
        return this.renderTarget;
    }

    /// Frees the render target (and its depth texture) and the material
    /// (Rive-only: three.js's ReflectorForSSRPass has no dispose).
    dispose(): void {
        this.renderTarget.dispose();
        this.material.dispose();
    }
}
