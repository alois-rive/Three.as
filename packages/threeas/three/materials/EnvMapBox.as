// Box-projected environment maps (three.js's BPCEM: TSL's
// getParallaxCorrectNormal, src/nodes/functions/material/). three.js
// passes `getParallaxCorrectNormal(reflectVector, cubeSize, cubePos)` as
// the lookup vector of `pmremTexture(...)` in a node material's envNode;
// here a material's `envMapBox` asks the renderer to do the same for the
// environment it samples (see docs/DEVIATIONS.md, "Materials").
//
// A cube map captured inside a room shows the room as if infinitely far
// away: reflections slide over the floor as the camera moves. Intersecting
// the reflected ray with the room's box and looking the cube up toward
// that hit, from where the cube was captured, pins them in place.

import { Vector3 } from "../math/Vector3";

/// three.js's EPSILON node: keeps axis-aligned directions away from zero.
const EPSILON: f64 = 1e-6;

/// The axis-aligned box (in world space) a material's environment was
/// captured in, for box projection: `material.envMapBox = new
/// THREE.EnvMapBox(new THREE.Vector3(200, 100, 100), new THREE.Vector3(0, 0, 0))`.
export class EnvMapBox {
    /// The box's size (three.js's `cubeSize`).
    size: Vector3;
    /// The box's centre (three.js's `cubePos`).
    position: Vector3;
    /// Where the environment was captured (a CubeCamera's world position);
    /// null: at `position`, as three.js assumes.
    capturePosition: Vector3? = null;

    constructor(size: Vector3 = new Vector3(1, 1, 1), position: Vector3 = new Vector3(0, 0, 0),
        capturePosition: Vector3? = null) {
        this.size = size;
        this.position = position;
        this.capturePosition = capturePosition;
    }

    /// Sets the size, centre and capture position (the vectors are copied).
    set(size: Vector3, position: Vector3, capturePosition: Vector3? = null): EnvMapBox {
        this.size.copy(size);
        this.position.copy(position);
        this.capturePosition = capturePosition != null ? capturePosition.clone() : null;
        return this;
    }

    copy(box: EnvMapBox): EnvMapBox {
        this.size.copy(box.size);
        this.position.copy(box.position);
        const c = box.capturePosition;
        this.capturePosition = c != null ? c.clone() : null;
        return this;
    }

    clone(): EnvMapBox {
        return new EnvMapBox().copy(this);
    }

    /// The capture position in effect: `capturePosition`, else `position`.
    getCapturePosition(target: Vector3): Vector3 {
        const c = this.capturePosition;
        return target.copy(c != null ? c : this.position);
    }

    /// The environment lookup direction for `dir` reflected at world point
    /// `positionWorld` (normalized; `dir` itself, normalized, when the point
    /// is outside the box), as the shader computes it.
    project(dir: Vector3, positionWorld: Vector3, target: Vector3): Vector3 {
        const c = this.capturePosition;
        return boxProjectedDirection(dir, positionWorld, this.size, this.position, c != null ? c : this.position, target);
    }
}

/// three.js's getParallaxCorrectNormal (TSL, as three.js dev writes it):
/// where the ray from `positionWorld` along `normal` leaves the box of size
/// `cubeSize` centred at `cubePos`, minus `cubePos`; into `target`, not
/// normalized. `positionWorld` is explicit here (TSL reads the fragment's).
/// The point should be inside the box. (three.js r170 bounds the box at
/// ±(cubeSize - cubePos) / 2, which is only right for a box at the origin.)
export function getParallaxCorrectNormal(normal: Vector3, cubeSize: Vector3, cubePos: Vector3,
    positionWorld: Vector3, target: Vector3): Vector3 {
    const len = Math.sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z);
    const inv = len > 0 ? 1 / len : 0;
    const nx = normal.x * inv, ny = normal.y * inv, nz = normal.z * inv;
    const dx = boxDistance(nx, cubeSize.x, cubePos.x, positionWorld.x);
    const dy = boxDistance(ny, cubeSize.y, cubePos.y, positionWorld.y);
    const dz = boxDistance(nz, cubeSize.z, cubePos.z, positionWorld.z);
    const t = Math.min(dx, Math.min(dy, dz));
    return target.set(positionWorld.x + nx * t - cubePos.x, positionWorld.y + ny * t - cubePos.y,
        positionWorld.z + nz * t - cubePos.z);
}

/// The distance along one axis from `p` to the box face the direction `n`
/// heads for (dev's `safeDir`: `n` kept at least EPSILON from zero).
function boxDistance(n: f64, size: f64, center: f64, p: f64): f64 {
    const positive = n >= 0;
    const safe = positive ? Math.max(n, EPSILON) : Math.min(n, -EPSILON);
    const face = center + (positive ? size * 0.5 : -size * 0.5);
    return (face - p) / safe;
}

/// What three.wgsl's `box_project` returns: the hit of the ray from
/// `positionWorld` along `dir` with the box, seen from `capture`,
/// normalized; `dir` normalized when the point is outside the box (beyond a
/// 1e-4 relative tolerance) or the hit is the capture point.
export function boxProjectedDirection(dir: Vector3, positionWorld: Vector3, size: Vector3, center: Vector3,
    capture: Vector3, target: Vector3): Vector3 {
    const len = Math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z);
    const inv = len > 0 ? 1 / len : 0;
    const nx = dir.x * inv, ny = dir.y * inv, nz = dir.z * inv;
    if (!insideBox(positionWorld.x, size.x, center.x) || !insideBox(positionWorld.y, size.y, center.y)
        || !insideBox(positionWorld.z, size.z, center.z)) {
        return target.set(nx, ny, nz);
    }
    const dx = boxDistance(nx, size.x, center.x, positionWorld.x);
    const dy = boxDistance(ny, size.y, center.y, positionWorld.y);
    const dz = boxDistance(nz, size.z, center.z, positionWorld.z);
    const t = Math.max(0, Math.min(dx, Math.min(dy, dz)));
    const hx = positionWorld.x + nx * t - capture.x;
    const hy = positionWorld.y + ny * t - capture.y;
    const hz = positionWorld.z + nz * t - capture.z;
    const h = Math.sqrt(hx * hx + hy * hy + hz * hz);
    if (h < 1e-6) return target.set(nx, ny, nz);
    return target.set(hx / h, hy / h, hz / h);
}

function insideBox(p: f64, size: f64, center: f64): bool {
    return Math.abs(p - center) <= Math.abs(size) * 0.5 * (1 + 1e-4);
}
