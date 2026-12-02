// three.js examples/jsm/helpers/RectAreaLightHelper.js: a RectAreaLight as
// its outline and a filled rectangle on its emitting side, in the light's
// colour (scaled by its intensity, no hue shift) or a fixed one. Add it to
// the light (`light.add(helper)`); it follows the light's rotation and
// position, not its scale.

import { Line } from "../../objects/Line";
import { Mesh } from "../../objects/Mesh";
import { BufferGeometry } from "../../core/BufferGeometry";
import { Float32BufferAttribute } from "../../core/BufferAttribute";
import { LineBasicMaterial } from "../../materials/LineBasicMaterial";
import { MeshBasicMaterial } from "../../materials/MeshBasicMaterial";
import { RectAreaLight } from "../../lights/RectAreaLight";
import { BackSide } from "../../constants";

export class RectAreaLightHelper extends Line {
    light: RectAreaLight;
    /// A fixed colour (hex); -1 follows the light's colour x intensity
    /// (three.js's `undefined`).
    color: i32;
    /// The filled rectangle (three.js's children[0]).
    fill: Mesh;

    constructor(light: RectAreaLight, color: i32 = -1) {
        const geometry = new BufferGeometry();
        geometry.setAttribute("position", new Float32BufferAttribute([1, 1, 0, -1, 1, 0, -1, -1, 0, 1, -1, 0, 1, 1, 0], 3));
        geometry.computeBoundingSphere();
        super(geometry, new LineBasicMaterial({ fog: false }));
        this.type = "RectAreaLightHelper";
        this.light = light;
        this.color = color;
        const geometry2 = new BufferGeometry();
        geometry2.setAttribute("position", new Float32BufferAttribute(
            [1, 1, 0, -1, 1, 0, -1, -1, 0, 1, 1, 0, -1, -1, 0, 1, -1, 0], 3));
        geometry2.computeBoundingSphere();
        this.fill = new Mesh(geometry2, new MeshBasicMaterial({ side: BackSide, fog: false }));
        this.add(this.fill);
    }

    override updateMatrixWorld(force: bool = false): void {
        this.scale.set(0.5 * this.light.width, 0.5 * this.light.height, 1);
        const line = this.material as LineBasicMaterial;
        const fill = this.fill.material as MeshBasicMaterial;
        if (this.color >= 0) {
            line.color.setHex(<u32>this.color);
            fill.color.setHex(<u32>this.color);
        } else {
            const c = line.color.copy(this.light.color).multiplyScalar(this.light.intensity);
            // Prevent a hue shift.
            const m = Math.max(c.r, Math.max(c.g, c.b));
            if (m > 1) c.multiplyScalar(1 / m);
            fill.color.copy(c);
        }
        // Ignore the light's world scale.
        this.matrixWorld.extractRotation(this.light.matrixWorld).scale(this.scale).copyPosition(this.light.matrixWorld);
        this.fill.matrixWorld.copy(this.matrixWorld);
    }

    dispose(): void {
        this.geometry.dispose();
        this.material.dispose();
        this.fill.geometry.dispose();
        this.fill.material.dispose();
    }
}
