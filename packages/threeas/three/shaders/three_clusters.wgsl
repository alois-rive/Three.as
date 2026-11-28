// ThreeAS ClusteredLighting (three/renderers/gpu/Clusters.as): builds each
// cluster's light list, three.js's ClusteredLightsNode compute, as a
// fragment pass over the cluster texture (Rive has no compute shaders): one
// texel a list word, as three.js's WebGL backend runs one invocation a
// chunk. Each texel is a 32-bit word in rgba8 bytes (r the lowest): first
// the clusters' lists (three 10-bit light indices a word, 1-based, 0 ends a
// list), then the lights' shading words, copied from the input texture
// (rgba32float: a texel of bounds a light, then three of shading a light,
// in view-depth order).

struct BuildU {
    grid: vec4<u32>,     // nx, ny, nz, list words a cluster
    view: vec4<f32>,     // near, far, 1 / projection[0][0], 1 / projection[1][1]
    words: vec4<u32>,    // cluster texture width, list words, first light word, light count
    source: vec4<u32>,   // input texture width (texels), its first shading float
    screen: vec4<f32>,   // viewport width, height (pixels), tile size
    z: array<vec4<u32>, 64>,   // each depth slice's [first, end) lights, two slices a vec4
};

@group(0) @binding(0) var<uniform> U: BuildU;
@group(0) @binding(1) var t_in: texture_2d<f32>;

const LIGHT_WORDS: u32 = 12u;

fn in_texel(i: u32) -> vec4<f32> {
    let w = U.source.x;
    return textureLoad(t_in, vec2<i32>(i32(i % w), i32(i / w)), 0);
}

fn word_out(v: u32) -> vec4<f32> {
    return vec4<f32>(f32(v & 255u), f32((v >> 8u) & 255u), f32((v >> 16u) & 255u), f32(v >> 24u)) / 255.0;
}

@vertex
fn vs_clusters(@builtin(vertex_index) vi: u32) -> @builtin(position) vec4<f32> {
    let x = f32((vi << 1u) & 2u) * 2.0 - 1.0;
    let y = f32(vi & 2u) * 2.0 - 1.0;
    return vec4<f32>(x, y, 0.0, 1.0);
}

@fragment
fn fs_clusters(@builtin(position) p: vec4<f32>) -> @location(0) vec4<f32> {
    let i = u32(p.y) * U.words.x + u32(p.x);
    let list_words = U.words.y;
    if (i >= list_words) {
        // The lights' shading words.
        let l = i - U.words.z;
        if (i < U.words.z || l >= U.words.w * LIGHT_WORDS) {
            return vec4<f32>(0.0);
        }
        let f = U.source.y + l;
        return word_out(bitcast<u32>(in_texel(f / 4u)[f % 4u]));
    }

    // Which cluster, and which three of its list entries this word holds.
    let words = U.grid.w;
    let cluster = i / words;
    let first_slot = (i % words) * 3u;
    let nx = U.grid.x;
    let ny = U.grid.y;
    let nz = U.grid.z;
    let cx = cluster % nx;
    let cy = (cluster / nx) % ny;
    let cz = cluster / (nx * ny);

    // The cluster's view-space AABB (three.js's getClusterBounds), from its
    // tile's pixels (the last row and column are partial) and its depth
    // slice. Tile row 0 is the viewport's top (NDC y = +1).
    let tile = U.screen.z;
    let ndc_x0 = min(f32(cx) * tile / U.screen.x, 1.0) * 2.0 - 1.0;
    let ndc_x1 = min(f32(cx + 1u) * tile / U.screen.x, 1.0) * 2.0 - 1.0;
    let ndc_y1 = 1.0 - min(f32(cy) * tile / U.screen.y, 1.0) * 2.0;
    let ndc_y0 = 1.0 - min(f32(cy + 1u) * tile / U.screen.y, 1.0) * 2.0;
    let near = U.view.x;
    let far_over_near = U.view.y / near;
    let z_near = -near * pow(far_over_near, f32(cz) / f32(nz));
    let z_far = -near * pow(far_over_near, f32(cz + 1u) / f32(nz));
    let sx_near = -z_near * U.view.z;
    let sx_far = -z_far * U.view.z;
    let sy_near = -z_near * U.view.w;
    let sy_far = -z_far * U.view.w;
    let aabb_min = vec3<f32>(min(ndc_x0 * sx_near, ndc_x0 * sx_far), min(ndc_y0 * sy_near, ndc_y0 * sy_far), z_far);
    let aabb_max = vec3<f32>(max(ndc_x1 * sx_near, ndc_x1 * sx_far), max(ndc_y1 * sy_near, ndc_y1 * sy_far), z_near);

    // Only the lights reaching this depth slice (sorted by depth on the CPU).
    let zr = U.z[cz / 2u];
    let odd = (cz & 1u) == 1u;
    let start = select(zr.x, zr.z, odd);
    let end = select(zr.y, zr.w, odd);
    var found = 0u;
    var word = 0u;
    for (var l = start; l < end; l++) {
        if (found >= first_slot + 3u) {
            break;
        }
        let bounds = in_texel(l);
        let center = bounds.xyz;
        let radius = bounds.w;
        // Sphere against AABB.
        let closest = max(aabb_min, min(center, aabb_max));
        let d = center - closest;
        if (radius < 0.0 || dot(d, d) <= radius * radius) {
            if (found >= first_slot) {
                word |= (l + 1u) << ((found - first_slot) * 10u);
            }
            found++;
        }
    }
    return word_out(word);
}
