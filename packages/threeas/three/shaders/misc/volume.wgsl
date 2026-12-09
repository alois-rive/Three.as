// three.js's examples/jsm/shaders/VolumeShader.js (VolumeRenderShader1,
// three/addons/shaders/VolumeShader.as): a volume ray-caster for a
// ShaderMaterial on the BackSide of a box from -0.5 to u_size - 0.5 (voxel
// centres at integer coordinates). Each fragment of the box's back face
// marches toward the camera through the 3D texture `u_data` (intensities in
// red) and colours the result through the 1D colormap `u_cmdata`:
//   u_renderstyle 0, MIP: the maximum intensity along the ray;
//   u_renderstyle 1, ISO: the first crossing of u_renderthreshold, lit by
//   a light at the eye (the gradient as the normal).
// The ShaderMaterial contract (three/materials/ShaderMaterial.as): the frame
// block at group 0, the object block at group 1, the material's uniforms
// at group 2 (values in insertion order, then the textures, then u_data's
// sampler, linear and clamped, which also samples the colormap).

struct Frame {
    view_proj: mat4x4<f32>,
    view: mat4x4<f32>,
    inv_view_proj: mat4x4<f32>,
    camera_pos: vec4<f32>,   // w: 1 for an orthographic camera
    camera_dir: vec4<f32>,   // the camera's world direction
};
struct Object {
    model: mat4x4<f32>,
    normal_matrix: mat4x4<f32>,   // the inverse transpose of model's 3x3
};
@group(0) @binding(0) var<uniform> frame: Frame;
@group(1) @binding(0) var<uniform> object: Object;

// Values in insertion order: u_size, u_renderstyle (0 MIP, 1 ISO; a number
// here, three.js's int), u_renderthreshold, u_clim (at byte 24, after
// WGSL's vec2 alignment: `pad` keeps it there for HLSL's packing too).
struct Uniforms {
    u_size: vec3<f32>,
    u_renderstyle: f32,
    u_renderthreshold: f32,
    pad: f32,
    u_clim: vec2<f32>,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var u_data: texture_3d<f32>;
@group(2) @binding(2) var u_cmdata: texture_2d<f32>;
@group(2) @binding(3) var s_data: sampler;

struct VsOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) v_position: vec3<f32>,
    @location(1) v_cameraInObj: vec3<f32>,
    @location(2) v_viewDirInObj: vec3<f32>,
};

@vertex
fn vs_main(@location(0) position: vec3<f32>) -> VsOut {
    var out: VsOut;
    out.v_position = position;
    // The camera's position and view direction in the object's space, so the
    // fragment can build its view ray (three.js: inverse(modelMatrix) and
    // inverse(modelViewMatrix)). The model's 3x3 inverse is the transpose
    // of the normal matrix.
    let n = object.normal_matrix;
    let inv3 = transpose(mat3x3<f32>(n[0].xyz, n[1].xyz, n[2].xyz));
    let translation = object.model[3].xyz;
    out.v_cameraInObj = inv3 * (frame.camera_pos.xyz - translation);
    out.v_viewDirInObj = inv3 * frame.camera_dir.xyz;
    out.clip = frame.view_proj * (object.model * vec4<f32>(position, 1.0));
    return out;
}

// The maximum distance through the volume is sqrt(3) x its size.
const MAX_STEPS: i32 = 887;   // 887 for 512^3, 1774 for 1024^3
const REFINEMENT_STEPS: i32 = 4;
const relative_step_size: f32 = 1.0;
const shininess: f32 = 40.0;

fn sample1(texcoords: vec3<f32>) -> f32 {
    // Sample float value from a 3D texture. Assumes intensity data.
    return textureSampleLevel(u_data, s_data, texcoords, 0.0).r;
}

fn apply_colormap(value: f32) -> vec4<f32> {
    var val = (value - u.u_clim.x) / (u.u_clim.y - u.u_clim.x);
    let n = f32(textureDimensions(u_cmdata, 0).x);   // see three.js #33842
    val = (val * (n - 1.0) + 0.5) / n;
    return textureSampleLevel(u_cmdata, s_data, vec2<f32>(val, 0.5), 0.0);
}

fn cast_mip(start_loc: vec3<f32>, step: vec3<f32>, nsteps: i32) -> vec4<f32> {
    var max_val = -1e6;
    var max_i = 100;
    var loc = start_loc;
    for (var iter = 0; iter < MAX_STEPS; iter++) {
        if (iter >= nsteps) { break; }
        // Sample from the 3D texture and keep the maximum.
        let val = sample1(loc);
        if (val > max_val) {
            max_val = val;
            max_i = iter;
        }
        // Advance location deeper into the volume.
        loc += step;
    }
    // Refine the location: crisper images.
    var iloc = start_loc + step * (f32(max_i) - 0.5);
    let istep = step / f32(REFINEMENT_STEPS);
    for (var i = 0; i < REFINEMENT_STEPS; i++) {
        max_val = max(max_val, sample1(iloc));
        iloc += istep;
    }
    return apply_colormap(max_val);
}

fn add_lighting(value: f32, loc: vec3<f32>, step: vec3<f32>, view_ray: vec3<f32>) -> vec4<f32> {
    var val = value;
    // View direction.
    let V = normalize(view_ray);
    // The normal from the gradient.
    var N = vec3<f32>(0.0);
    var val1 = sample1(loc + vec3<f32>(-step.x, 0.0, 0.0));
    var val2 = sample1(loc + vec3<f32>(step.x, 0.0, 0.0));
    N.x = val1 - val2;
    val = max(max(val1, val2), val);
    val1 = sample1(loc + vec3<f32>(0.0, -step.y, 0.0));
    val2 = sample1(loc + vec3<f32>(0.0, step.y, 0.0));
    N.y = val1 - val2;
    val = max(max(val1, val2), val);
    val1 = sample1(loc + vec3<f32>(0.0, 0.0, -step.z));
    val2 = sample1(loc + vec3<f32>(0.0, 0.0, step.z));
    N.z = val1 - val2;
    val = max(max(val1, val2), val);

    let gm = length(N);   // gradient magnitude
    N = select(vec3<f32>(0.0), N / gm, gm > 0.0);
    // Flip the normal so it points towards the viewer.
    let Nselect = select(0.0, 1.0, dot(N, V) > 0.0);
    N = (2.0 * Nselect - 1.0) * N;

    // three.js's locals shadow its ambient, diffuse and specular constants
    // and start at 0, so only the diffuse term lights the colour.
    var ambient_color = vec4<f32>(0.0);
    var diffuse_color = vec4<f32>(0.0);
    var specular_color = vec4<f32>(0.0);
    // One light, at the eye.
    let L = normalize(view_ray);
    let lightEnabled = select(0.0, 1.0, length(L) > 0.0);
    let lambertTerm = clamp(dot(N, L), 0.0, 1.0);
    let H = normalize(L + V);   // halfway vector
    let specularTerm = pow(max(dot(H, N), 0.0), shininess);
    let mask1 = lightEnabled;
    ambient_color += mask1 * ambient_color;
    diffuse_color += vec4<f32>(mask1 * lambertTerm);
    specular_color += mask1 * specularTerm * specular_color;

    let color = apply_colormap(val);
    var final_color = color * (ambient_color + diffuse_color) + specular_color;
    final_color.a = color.a;
    return final_color;
}

fn cast_iso(start_loc: vec3<f32>, step: vec3<f32>, nsteps: i32, view_ray: vec3<f32>) -> vec4<f32> {
    let dstep = 1.5 / u.u_size;   // step to sample the derivative
    var loc = start_loc;
    let low_threshold = u.u_renderthreshold - 0.02 * (u.u_clim.y - u.u_clim.x);
    for (var iter = 0; iter < MAX_STEPS; iter++) {
        if (iter >= nsteps) { break; }
        let val = sample1(loc);
        if (val > low_threshold) {
            // Take the last interval in smaller steps.
            var iloc = loc - 0.5 * step;
            let istep = step / f32(REFINEMENT_STEPS);
            for (var i = 0; i < REFINEMENT_STEPS; i++) {
                let refined = sample1(iloc);
                if (refined > u.u_renderthreshold) {
                    return add_lighting(refined, iloc, dstep, view_ray);
                }
                iloc += istep;
            }
        }
        // Advance location deeper into the volume.
        loc += step;
    }
    return vec4<f32>(0.0);   // transparent
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    // The fragment's ray in object space, from the back face toward the
    // camera: converging at the camera (perspective) or along its view
    // direction (orthographic).
    var view_ray = normalize(in.v_cameraInObj - in.v_position);
    if (frame.camera_pos.w > 0.5) {
        view_ray = normalize(-in.v_viewDirInObj);
    }
    // Slab ray / box intersection: v_position is on the back face, so the
    // ray leaves through the front face at t = distance. (Zero components
    // are nudged: three.js divides by them and relies on infinities.)
    let tiny = vec3<f32>(1e-20);
    let ray = select(view_ray, select(tiny, -tiny, view_ray < vec3<f32>(0.0)), abs(view_ray) < tiny);
    let t1 = (vec3<f32>(-0.5) - in.v_position) / ray;
    let t2 = (u.u_size - vec3<f32>(0.5) - in.v_position) / ray;
    let tmax = max(t1, t2);
    let distance = min(min(tmax.x, tmax.y), tmax.z);

    // How many steps to take.
    let nsteps = i32(distance / relative_step_size + 0.5);
    if (nsteps < 1) {
        discard;
    }

    // The start and the step in texture coordinates.
    let front = in.v_position + view_ray * distance;
    let step = ((in.v_position - front) / u.u_size) / f32(nsteps);
    let start_loc = front / u.u_size;

    var color = vec4<f32>(0.0);
    let style = i32(round(u.u_renderstyle));
    if (style == 0) {
        color = cast_mip(start_loc, step, nsteps);
    } else if (style == 1) {
        color = cast_iso(start_loc, step, nsteps, view_ray);
    }
    if (color.a < 0.05) {
        discard;
    }
    return color;
}
