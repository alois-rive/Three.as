// three.js examples/jsm/lighting/ClusteredLighting.js: Forward+ clustered
// shading for scenes with many point and spot lights. The view frustum is
// cut into a 3D grid of clusters (screen tiles of `tileSize` pixels times
// `zSlices` exponential depth slices); each render, the renderer lists the
// point and spot lights whose bounding spheres meet each cluster, and each
// lit fragment loops over its own cluster's lights only.
//
//     renderer.lighting = new ClusteredLighting();   // set lighting system
//
// Clustered: point and spot lights that cast no shadow. Every other light
// (directional, rect area, hemisphere, ambient, probes, shadow casters)
// lights draws as without it. What differs from three.js (docs/DEVIATIONS.md,
// ClusteredLighting):
//
// - The grid is built by a fragment pass (three/shaders/three_clusters.wgsl;
//   Rive has no compute shaders), one texel per three list entries, as
//   three.js's WebGL backend does with transform feedback.
// - At most 1023 clustered lights (`maxLights` is clamped; three.js's
//   default is 1024) and 128 depth slices.
// - Perspective cameras only: with an orthographic camera the clustered
//   lights light draws as without ClusteredLighting.
// - Lit built-in materials only: a ShaderMaterial with `lights: true` sees
//   the other lights. There is no ClusteredLightsNode (no node system), so
//   no `getClusterLightCount` debug view.

import { Lighting, ClusterSettings } from "../../renderers/common/Lighting";

export class ClusteredLighting extends Lighting {
    readonly isClusteredLighting: bool = true;

    /// Maximum number of point and spot lights (at most 1023 are used).
    maxLights: i32;
    /// Screen tile size in pixels (cluster XY size).
    tileSize: i32;
    /// Number of exponential depth slices (at most 128).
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
