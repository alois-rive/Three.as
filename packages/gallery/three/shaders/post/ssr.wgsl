// three.js SSRShader (examples/jsm/shaders/SSRShader.js, r170), for
// SSRPass: screen space reflections by marching the reflected ray in
// screen space, one pixel a step, against the beauty pass's depth.
// Post shader contract (see copy.wgsl): in.uv has v down. The march keeps
// three.js's GL conventions (vUv and screen pixels with v up, as
// gl_FragCoord); textures are read at (u, 1 - v), since render target rows
// are top first. Projections map depth to [0, 1] (WebGPU): a fragment
// unprojects with clip z = depth. The defines (MAX_STEP, PERSPECTIVE_CAMERA,
// DISTANCE_ATTENUATION, FRESNEL, INFINITE_THICK, SELECTIVE) are uniforms
// (maxStep, then 1 or 0): WGSL pipelines take no defines. Every texture is
// read with textureLoad (exact for the pass's nearest targets, and allowed
// in the march's non-uniform control flow). Where three.js returns
// without writing gl_FragColor this writes vec4(0) (no reflection).

struct Frame { view_proj: mat4x4<f32> };
struct Object { model: mat4x4<f32> };
@group(0) @binding(0) var<uniform> frame: Frame;
@group(1) @binding(0) var<uniform> object: Object;

struct QuadOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@location(0) position: vec3<f32>, @location(2) uv: vec2<f32>) -> QuadOut {
    var out: QuadOut;
    let keep = frame.view_proj[3][3] * 0.0 + object.model[3][3] * 0.0;
    out.clip = vec4<f32>(position.xy, 0.5 + keep, 1.0);
    out.uv = vec2<f32>(uv.x, 1.0 - uv.y);
    return out;
}

// Uniforms, in SSRShaderDefinition's insertion order.
struct Uniforms {
    cameraProjectionMatrix: mat4x4<f32>,
    cameraInverseProjectionMatrix: mat4x4<f32>,
    resolution: vec2<f32>,
    cameraNear: f32,
    cameraFar: f32,
    opacity: f32,
    maxDistance: f32,
    cameraRange: f32,
    thickness: f32,
    maxStep: f32,
    perspective: f32,
    distanceAttenuation: f32,
    fresnel: f32,
    infiniteThick: f32,
    selective: f32,
};
@group(2) @binding(0) var<uniform> u: Uniforms;
@group(2) @binding(1) var tDiffuse: texture_2d<f32>;
@group(2) @binding(2) var tNormal: texture_2d<f32>;
@group(2) @binding(3) var tMetalness: texture_2d<f32>;
@group(2) @binding(4) var tDepth: texture_depth_2d;
@group(2) @binding(5) var s_tex: sampler;

// The texel of a size-`size` render target at GL texture coordinates `uv`
// (v up; rows are stored top first), clamped as ClampToEdgeWrapping.
fn texel_at(uv: vec2<f32>, size: vec2<u32>) -> vec2<i32> {
    let s = vec2<i32>(size);
    let p = vec2<i32>(floor(vec2<f32>(uv.x, 1.0 - uv.y) * vec2<f32>(size)));
    return clamp(p, vec2<i32>(0), s - vec2<i32>(1));
}

fn pointToLineDistance(x0: vec3<f32>, x1: vec3<f32>, x2: vec3<f32>) -> f32 {
    //x0: point, x1: linePointA, x2: linePointB
    //https://mathworld.wolfram.com/Point-LineDistance3-Dimensional.html
    return length(cross(x0 - x1, x0 - x2)) / length(x2 - x1);
}

fn pointPlaneDistance(point: vec3<f32>, planePoint: vec3<f32>, planeNormal: vec3<f32>) -> f32 {
    // https://mathworld.wolfram.com/Point-PlaneDistance.html
    let a = planeNormal.x;
    let b = planeNormal.y;
    let c = planeNormal.z;
    let d = -(a * planePoint.x + b * planePoint.y + c * planePoint.z);
    return (a * point.x + b * point.y + c * point.z + d) / sqrt(a * a + b * b + c * c);
}

fn getDepth(uv: vec2<f32>) -> f32 {
    return textureLoad(tDepth, texel_at(uv, textureDimensions(tDepth)), 0);
}

fn getViewZ(depth: f32) -> f32 {
    let near = u.cameraNear;
    let far = u.cameraFar;
    if (u.perspective > 0.5) {
        return (near * far) / ((far - near) * depth - far);   // perspectiveDepthToViewZ
    }
    return depth * (near - far) - near;                        // orthographicDepthToViewZ
}

fn getViewPosition(uv: vec2<f32>, depth: f32, clipW: f32) -> vec3<f32> {
    let clipPosition = vec4<f32>(uv * 2.0 - 1.0, depth, 1.0) * clipW;   // ndc, then clip
    return (u.cameraInverseProjectionMatrix * clipPosition).xyz;        // view
}

fn getViewNormal(uv: vec2<f32>) -> vec3<f32> {
    // unpackRGBToNormal
    return textureLoad(tNormal, texel_at(uv, textureDimensions(tNormal)), 0).xyz * 2.0 - 1.0;
}

fn viewPositionToXY(viewPosition: vec3<f32>) -> vec2<f32> {
    let clip = u.cameraProjectionMatrix * vec4<f32>(viewPosition, 1.0);
    var xy = clip.xy / clip.w;   // NDC
    xy = (xy + 1.0) / 2.0;       // uv
    return xy * u.resolution;    // screen
}

@fragment
fn fs_main(in: QuadOut) -> @location(0) vec4<f32> {
    // Keeps the sampler in the layout (every read below is a textureLoad).
    let none = vec4<f32>(textureSampleLevel(tDiffuse, s_tex, in.uv, 0.0).a * 0.0);
    let vUv = vec2<f32>(in.uv.x, 1.0 - in.uv.y);
    let perspective = u.perspective > 0.5;

    if (u.selective > 0.5) {
        let metalness = textureLoad(tMetalness, texel_at(vUv, textureDimensions(tMetalness)), 0).r;
        if (metalness == 0.0) { return none; }
    }

    let depth = getDepth(vUv);
    let viewZ = getViewZ(depth);
    if (-viewZ >= u.cameraFar) { return none; }

    let clipW = u.cameraProjectionMatrix[2][3] * viewZ + u.cameraProjectionMatrix[3][3];
    let viewPosition = getViewPosition(vUv, depth, clipW);

    let d0 = vUv * u.resolution;   // gl_FragCoord.xy

    let viewNormal = getViewNormal(vUv);

    var viewIncidentDir = vec3<f32>(0.0, 0.0, -1.0);
    if (perspective) { viewIncidentDir = normalize(viewPosition); }
    let viewReflectDir = reflect(viewIncidentDir, viewNormal);

    let maxReflectRayLen = u.maxDistance / dot(-viewIncidentDir, viewNormal);

    var d1viewPosition = viewPosition + viewReflectDir * maxReflectRayLen;
    if (perspective) {
        if (d1viewPosition.z > -u.cameraNear) {
            //https://tutorial.math.lamar.edu/Classes/CalcIII/EqnsOfLines.aspx
            let t = (-u.cameraNear - viewPosition.z) / viewReflectDir.z;
            d1viewPosition = viewPosition + viewReflectDir * t;
        }
    }
    let d1 = viewPositionToXY(d1viewPosition);

    let totalLen = length(d1 - d0);
    let xLen = d1.x - d0.x;
    let yLen = d1.y - d0.y;
    let totalStep = max(abs(xLen), abs(yLen));
    let xSpan = xLen / totalStep;
    let ySpan = yLen / totalStep;
    let resolution = u.resolution;
    for (var i = 0.0; i < u.maxStep; i += 1.0) {
        if (i >= totalStep) { break; }
        let xy = vec2<f32>(d0.x + i * xSpan, d0.y + i * ySpan);
        if (xy.x < 0.0 || xy.x > resolution.x || xy.y < 0.0 || xy.y > resolution.y) { break; }
        let s = length(xy - d0) / totalLen;
        let uv = xy / resolution;

        let d = getDepth(uv);
        let vZ = getViewZ(d);
        if (-vZ >= u.cameraFar) { continue; }
        let cW = u.cameraProjectionMatrix[2][3] * vZ + u.cameraProjectionMatrix[3][3];
        let vP = getViewPosition(uv, d, cW);

        var viewReflectRayZ: f32;
        if (perspective) {
            // https://comp.nus.edu.sg/~lowkl/publications/lowk_persp_interp_techrep.pdf
            let recipVPZ = 1.0 / viewPosition.z;
            viewReflectRayZ = 1.0 / (recipVPZ + s * (1.0 / d1viewPosition.z - recipVPZ));
        } else {
            viewReflectRayZ = viewPosition.z + s * (d1viewPosition.z - viewPosition.z);
        }

        if (viewReflectRayZ <= vZ) {
            var hit = true;
            if (u.infiniteThick < 0.5) {
                let away = pointToLineDistance(vP, viewPosition, d1viewPosition);

                let xyNeighbor = vec2<f32>(xy.x + 1.0, xy.y);
                let uvNeighbor = xyNeighbor / resolution;
                let vPNeighbor = getViewPosition(uvNeighbor, d, cW);
                let minThickness = (vPNeighbor.x - vP.x) * 3.0;
                let tk = max(minThickness, u.thickness);

                hit = away <= tk;
            }

            if (hit) {
                let vN = getViewNormal(uv);
                if (dot(viewReflectDir, vN) >= 0.0) { continue; }
                let distance = pointPlaneDistance(vP, viewPosition, viewNormal);
                if (distance > u.maxDistance) { break; }
                var op = u.opacity;
                if (u.distanceAttenuation > 0.5) {
                    let ratio = 1.0 - (distance / u.maxDistance);
                    let attenuation = ratio * ratio;
                    op = u.opacity * attenuation;
                }
                if (u.fresnel > 0.5) {
                    let fresnelCoe = (dot(viewIncidentDir, viewReflectDir) + 1.0) / 2.0;
                    op *= fresnelCoe;
                }
                let reflectColor = textureLoad(tDiffuse, texel_at(uv, textureDimensions(tDiffuse)), 0);
                return vec4<f32>(reflectColor.xyz, op) + none;
            }
        }
    }
    return none;
}
