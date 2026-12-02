// three.js examples/jsm/shaders/SSRShader.js (r170): SSRShader,
// SSRDepthShader and SSRBlurShader, as ShaderDefinitions over
// three/shaders/post/ssr*.wgsl. three.js's defines are uniforms (numbers):
// MAX_STEP is `maxStep`, PERSPECTIVE_CAMERA `perspective`,
// DISTANCE_ATTENUATION `distanceAttenuation`, FRESNEL `fresnel`,
// INFINITE_THICK `infiniteThick` and SELECTIVE `selective` (1 or 0, with
// three.js's defaults). SSRDepthShader has an unused `tDiffuse` so its
// sampler pairs with a colour texture (its depth is read with textureLoad).

import { UniformBase, Uniform } from "../../materials/ShaderMaterial";
import { Texture } from "../../textures/Texture";
import { Vector2 } from "../../math/Vector2";
import { Matrix4 } from "../../math/Matrix4";
import { ShaderDefinition, emptyTexture } from "./PostShaders";

class SSRShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRShader", "three/shaders/post/ssr"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("cameraProjectionMatrix", new Uniform<Matrix4>(new Matrix4()));
        m.set("cameraInverseProjectionMatrix", new Uniform<Matrix4>(new Matrix4()));
        m.set("resolution", new Uniform<Vector2>(new Vector2()));
        // three.js's null near and far.
        m.set("cameraNear", new Uniform<f64>(0));
        m.set("cameraFar", new Uniform<f64>(0));
        m.set("opacity", new Uniform<f64>(0.5));
        m.set("maxDistance", new Uniform<f64>(180));
        m.set("cameraRange", new Uniform<f64>(0));
        m.set("thickness", new Uniform<f64>(0.018));
        // The defines.
        m.set("maxStep", new Uniform<f64>(0));
        m.set("perspective", new Uniform<f64>(1));
        m.set("distanceAttenuation", new Uniform<f64>(1));
        m.set("fresnel", new Uniform<f64>(1));
        m.set("infiniteThick", new Uniform<f64>(0));
        m.set("selective", new Uniform<f64>(0));
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        m.set("tNormal", new Uniform<Texture>(emptyTexture()));
        m.set("tMetalness", new Uniform<Texture>(emptyTexture()));
        m.set("tDepth", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

class SSRDepthShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRDepthShader", "three/shaders/post/ssr_depth"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("cameraNear", new Uniform<f64>(0));
        m.set("cameraFar", new Uniform<f64>(0));
        // PERSPECTIVE_CAMERA: 1.
        m.set("perspective", new Uniform<f64>(1));
        // Pairs with the group's sampler; not in three.js.
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        m.set("tDepth", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

class SSRBlurShaderDefinition extends ShaderDefinition {
    constructor() { super("SSRBlurShader", "three/shaders/post/ssr_blur"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("resolution", new Uniform<Vector2>(new Vector2()));
        m.set("opacity", new Uniform<f64>(0.5));
        m.set("tDiffuse", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

export const SSRShader: ShaderDefinition = new SSRShaderDefinition();
export const SSRDepthShader: ShaderDefinition = new SSRDepthShaderDefinition();
export const SSRBlurShader: ShaderDefinition = new SSRBlurShaderDefinition();
