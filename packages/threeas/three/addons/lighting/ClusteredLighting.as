// three.js examples/jsm/lighting/ClusteredLighting.js: Forward+ clustered
// shading for scenes with many point and spot lights. The view frustum is
// cut into a 3D grid of clusters (screen tiles of `tileSize` pixels times
// `zSlices` depth slices); each render, the renderer lists the non-shadowing
// point and spot lights whose bounding spheres meet each cluster, and each
// lit fragment loops over its own cluster's lights only.
//
//     renderer.lighting = new ClusteredLighting();   // set lighting system
//
// Backed by GPURenderer's CPU frustum-grid ClusteredLights (rgba32float data
// texture, works on WebGPU, WebGL2, Metal and Vulkan, with both Perspective
// and Orthographic cameras and asymmetric/oblique frustums). Every other
// light (directional, rect area, hemisphere, ambient, probes, shadow casters)
// lights draws through FrameU as before. See docs/DEVIATIONS.md (Lighting).

import { Lighting, ClusterSettings } from "../../renderers/common/Lighting";

export class ClusteredLighting extends Lighting {
    readonly isClusteredLighting: bool = true;

    /// Maximum number of clustered point and spot lights.
    maxLights: i32;
    /// Screen tile size in pixels (cluster XY size; grid dimensions clamped to 64 x 64).
    tileSize: i32;
    /// Number of depth slices (clamped to 128).
    zSlices: i32;
    /// Per-cluster light-list capacity.
    maxLightsPerCluster: i32;

    private settings: ClusterSettings = new ClusterSettings();

    constructor(maxLights: i32 = 1024, tileSize: i32 = 32, zSlices: i32 = 24, maxLightsPerCluster: i32 = 64) {
        super();
        this.maxLights = maxLights;
        this.tileSize = tileSize;
        this.zSlices = zSlices;
        this.maxLightsPerCluster = maxLightsPerCluster;
    }

    override clusterSettings(): ClusterSettings? {
        const s = this.settings;
        s.maxLights = this.maxLights;
        s.tileSize = this.tileSize;
        s.zSlices = this.zSlices;
        s.maxLightsPerCluster = this.maxLightsPerCluster;
        return s;
    }
}
