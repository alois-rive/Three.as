// three.js's MRTNode (src/nodes/core/MRTNode.js) and its `mrt()` function,
// for `renderer.setMRT(mrt)`: what each colour attachment of a multiple
// render target holds while the built-in materials draw into it. three.js
// maps names to TSL nodes; without TSL, the outputs come from a fixed
// vocabulary of surface data (MRTOutput, named after the TSL nodes), and
// the attachments follow the order the names were set in:
//
//     const m = mrt()
//         .set("normal", MRTOutput.normalView)
//         .set("metalrough", MRTOutput.metalnessRoughness)   // vec2(metalness, roughness)
//         .set("specular", MRTOutput.specularColorBlended);
//     const target = new RenderTarget(w, h, { type: HalfFloatType, count: 3, depthTexture: depth });
//     renderer.setMRT(m);
//     renderer.setRenderTarget(target);
//     renderer.render(scene, camera);   // target.textures[m.getIndex("normal")] ...
//     renderer.setMRT(null);
//
// There is no `output` (the shaded colour): render the scene again without
// an MRT for it, as three.js's examples do with a beauty pass.

/// The surface data an MRT attachment can hold (three/shaders/three.wgsl's
/// MRT_* codes): TSL's node names, plus `metalnessRoughness` for three.js's
/// `vec2(metalness, roughness)` pack.
export class MRTOutput {
    /// View-space normal (xyz, unpacked), after normal and bump maps.
    static readonly normalView: string = "normalView";
    /// The material's metalness (rgb), after its map.
    static readonly metalness: string = "metalness";
    /// The material's roughness (rgb), after its map and specular anti-aliasing.
    static readonly roughness: string = "roughness";
    /// Metalness in r, roughness in g (three.js's `vec2(metalness, roughness)`).
    static readonly metalnessRoughness: string = "metalnessRoughness";
    /// The normal-incidence reflectance F0 (rgb): IOR, specular colour and
    /// intensity and metalness blended, as three.js's `specularColorBlended`.
    static readonly specularColorBlended: string = "specularColorBlended";
    /// The grazing reflectance F90 (rgb).
    static readonly specularF90: string = "specularF90";
}

/// MRT_* code of an output name (0: none, writes zero).
export function mrtOutputCode(output: string): i32 {
    if (output == MRTOutput.normalView) return 1;
    if (output == MRTOutput.metalness) return 2;
    if (output == MRTOutput.roughness) return 3;
    if (output == MRTOutput.metalnessRoughness) return 4;
    if (output == MRTOutput.specularColorBlended) return 5;
    if (output == MRTOutput.specularF90) return 6;
    return 0;
}

export class MRT {
    readonly isMRTNode: bool = true;
    /// The attachments' names, in location order.
    readonly names: Array<string> = [];
    /// What each attachment holds (an MRTOutput name).
    readonly outputNodes: Array<string> = [];

    /// Sets (or replaces) the output of attachment `name`; a new name takes
    /// the next location. Returns this.
    set(name: string, output: string): MRT {
        const i = this.getIndex(name);
        if (i >= 0) {
            this.outputNodes[i] = output;
        } else {
            this.names.push(name);
            this.outputNodes.push(output);
        }
        return this;
    }

    has(name: string): bool { return this.getIndex(name) >= 0; }

    /// The output of attachment `name` (null: none).
    get(name: string): string? {
        const i = this.getIndex(name);
        return i >= 0 ? this.outputNodes[i] : null;
    }

    /// The location of attachment `name` (its index in a target's
    /// `textures`; -1: none). Rive-only: three.js's PassNode finds the
    /// texture by name.
    getIndex(name: string): i32 {
        for (let i = 0; i < this.names.length; i++) if (this.names[i] == name) return i;
        return -1;
    }

    /// A new MRT with this one's outputs, then `mrt`'s (replacing those of
    /// the same name), as three.js's merge.
    merge(mrt: MRT): MRT {
        const out = new MRT();
        for (let i = 0; i < this.names.length; i++) out.set(this.names[i], this.outputNodes[i]);
        for (let i = 0; i < mrt.names.length; i++) out.set(mrt.names[i], mrt.outputNodes[i]);
        return out;
    }

    /// The attachments' codes packed for the shader (three.wgsl's
    /// mrt_value: location k's code in bits 3k to 3k + 2); unknown outputs
    /// (three.js's `output` among them) write zero. Four locations at most.
    packedCodes(): i32 {
        let packed = 0;
        const n = min<i32>(4, this.outputNodes.length);
        for (let i = 0; i < n; i++) packed |= mrtOutputCode(this.outputNodes[i]) << (3 * i);
        return packed;
    }
}

/// three.js's `mrt()`: an empty MRT to `set` outputs on.
export function mrt(): MRT {
    return new MRT();
}
