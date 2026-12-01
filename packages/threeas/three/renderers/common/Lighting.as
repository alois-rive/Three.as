// three.js's renderers/common/Lighting (WebGPURenderer.lighting): the
// renderer's lighting system. The default lights every draw with the render's
// shared light list (up to 31 direct lights, ordered by type, as three.js) and
// automatically clusters local non-shadowing point/spot lights once past
// `renderer.clusterLightThreshold` (or 32 direct lights). Set a
// `ClusteredLighting` (three/addons/lighting/ClusteredLighting) to configure
// and explicitly cluster all non-shadowing point and spot lights with
// three.js's constructor parameters.
//
// three.js's Lighting makes the LightsNode of each scene (createNode,
// getNode); ThreeAS has no node system, so a lighting system describes what
// it wants instead (clusterSettings).

export class Lighting {
    readonly isLighting: bool = true;

    /// Rive-only: explicit cluster grid settings this lighting system asks
    /// the renderer to use, or null (the default: automatic clustering when
    /// `renderer.clusteredLighting` is true).
    clusterSettings(): ClusterSettings? {
        return null;
    }

    /// Frees what the lighting system holds (the renderer frees its GPU
    /// cluster resources itself).
    dispose(): void {}
}

/// Rive-only: what ClusteredLighting asks of the renderer (three.js's
/// ClusteredLightsNode constructor arguments).
export class ClusterSettings {
    /// Maximum clustered point and spot lights (the rest are ignored).
    maxLights: i32 = 1024;
    /// Screen tile size in pixels (cluster XY size).
    tileSize: i32 = 32;
    /// Depth slices (logarithmic for PerspectiveCamera, linear for OrthographicCamera).
    zSlices: i32 = 24;
    /// Per-cluster light-list capacity.
    maxLightsPerCluster: i32 = 64;
}
