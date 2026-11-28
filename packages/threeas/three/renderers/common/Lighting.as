// three.js's renderers/common/Lighting (WebGPURenderer.lighting): the
// renderer's lighting system. This default lights every draw with the
// render's lights (GPURenderer: up to 31 directional, point, spot and rect
// area lights, every one reaching every draw). A subclass changes how point
// and spot lights reach draws: ClusteredLighting
// (three/addons/lighting/ClusteredLighting) clusters them, Forward+.
//
// three.js's Lighting makes the LightsNode of each scene (createNode,
// getNode); ThreeAS has no node system, so a lighting system describes what
// it wants instead (clusterSettings).

export class Lighting {
    readonly isLighting: bool = true;

    /// Rive-only: the cluster grid this lighting system asks the renderer to
    /// build each render, or null (the default: no clustering).
    clusterSettings(): ClusterSettings? {
        return null;
    }

    /// Frees what the lighting system holds (the renderer frees the GPU
    /// resources of its clusters itself).
    dispose(): void {}
}

/// Rive-only: what ClusteredLighting asks of the renderer (three.js's
/// ClusteredLightsNode constructor arguments).
export class ClusterSettings {
    /// Point and spot lights clustered at most (the rest light nothing).
    maxLights: i32 = 1024;
    /// Screen tile size in pixels (cluster XY size).
    tileSize: i32 = 32;
    /// Exponential depth slices.
    zSlices: i32 = 24;
    /// Lights a cluster's list holds.
    maxLightsPerCluster: i32 = 64;
}
