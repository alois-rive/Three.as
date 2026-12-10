// three.js's examples/jsm/shaders/VolumeShader.js: VolumeRenderShader1, a
// volume ray-caster (MIP and isosurface) over three/shaders/misc/volume.wgsl,
// for a ShaderMaterial on the BackSide of a box:
//
//     const material = new ShaderMaterial({ shader: VolumeRenderShader1.shader, side: BackSide });
//     material.uniforms = VolumeRenderShader1.uniforms();   // three.js: UniformsUtils.clone
//     material.uniform<Texture>("u_data").value = texture;   // a Data3DTexture, red intensities
//     material.uniform<Vector3>("u_size").value.set(x, y, z);
//
// `u_renderstyle` is a number (0 MIP, 1 ISO; three.js's int). `u_data` and
// `u_cmdata` start as placeholders (a 1 x 1 x 1 Data3DTexture holding 0 and
// an unbound texture) where three.js has null. `u_data` must be filterable
// for the linear sampling the shader relies on: FloatType data uploads as
// half floats (r16float), which are.

import { UniformBase, Uniform } from "../../materials/ShaderMaterial";
import { Texture } from "../../textures/Texture";
import { Data3DTexture } from "../../textures/DataArrayTexture";
import { Vector2 } from "../../math/Vector2";
import { Vector3 } from "../../math/Vector3";
import { RedFormat, LinearFilter } from "../../constants";
import { ShaderDefinition, emptyTexture } from "./PostShaders";

class VolumeRenderShader1Definition extends ShaderDefinition {
    constructor() { super("VolumeRenderShader1", "three/shaders/misc/volume"); }
    override uniforms(): Map<string, UniformBase> {
        const m = new Map<string, UniformBase>();
        m.set("u_size", new Uniform<Vector3>(new Vector3(1, 1, 1)));
        m.set("u_renderstyle", new Uniform<f64>(0));
        m.set("u_renderthreshold", new Uniform<f64>(0.5));
        m.set("u_clim", new Uniform<Vector2>(new Vector2(1, 1)));
        const placeholder = new Data3DTexture(new Uint8Array(1), 1, 1, 1);
        placeholder.format = RedFormat;
        placeholder.minFilter = LinearFilter;
        placeholder.magFilter = LinearFilter;
        m.set("u_data", new Uniform<Texture>(placeholder));
        m.set("u_cmdata", new Uniform<Texture>(emptyTexture()));
        return m;
    }
}

export const VolumeRenderShader1: ShaderDefinition = new VolumeRenderShader1Definition();
