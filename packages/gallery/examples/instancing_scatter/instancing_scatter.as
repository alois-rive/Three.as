// InstancingScatter: three.js's webgl_instancing_scatter. MeshSurfaceSampler
// scatters 2000 flowers over a torus knot (10, 3, 100, 16, non-indexed),
// by area ("random") or weighted by the surface's uv ("weighted"). The
// flowers are an InstancedMesh pair, stems and blossoms sharing instance
// matrices, blossoms coloured from three.js's palette. Each flower grows on
// an ease-out-cubic curve, holds near full size, shrinks and is resampled
// elsewhere (ages += 0.005 a frame, as three.js). The scene sways
// (rotation x = sin(t / 4), y = sin(t / 2)); a point light (0xaa8899, 2.5,
// no decay) and an ambient light (3) light it.
//
// three.js loads its flower from Flower.glb (not carried here): this one is
// procedural, a stem with a leaf and a blossom of five petals around a
// heart, along +z (where dummy.lookAt points it) as three.js's model after
// its rotation and scale.
//
// A tap switches the distribution (random / weighted) and resamples
// (three.js's GUI: distribution and resample). `--arg count=N` shows N
// flowers (0 to 2000, the GUI's count); `--arg distribution=weighted`
// starts weighted; `--arg surface=box` scatters over three.js's
// commented-out alternative, a 10 x 10 x 10 box.

import * as THREE from "lib:threeas/three/Three";
import { MeshSurfaceSampler } from "lib:threeas/three/addons/math/MeshSurfaceSampler";
import { mergeGeometries } from "lib:threeas/three/addons/utils/BufferGeometryUtils";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";

const COUNT = 2000;
const blossomPalette: Array<u32> = [0xF20587, 0xF2D479, 0xF2C879, 0xF2B077, 0xF24405];

const _position = new THREE.Vector3();
const _normal = new THREE.Vector3();
const _scale = new THREE.Vector3();

// Source: https://gist.github.com/gre/1650294
function easeOutCubic(t: f64): f64 {
    t -= 1;
    return t * t * t + 1;
}

// Scaling curve causes particles to grow quickly, ease gradually into full scale, then
// disappear quickly. More of the particle's lifetime is spent around full scale.
function scaleCurve(t: f64): f64 {
    return Math.abs(easeOutCubic((t > 0.5 ? 1 - t : t) * 2));
}

/// The stand-in for Flower.glb's "Stem": a stalk along +z with a leaf.
function stemGeometry(): THREE.BufferGeometry {
    const stalk = new THREE.CylinderGeometry(0.025, 0.04, 1, 6, 1);
    stalk.rotateX(Math.PI / 2);
    stalk.translate(0, 0, 0.5);
    const leaf = new THREE.SphereGeometry(0.5, 8, 6);
    leaf.scale(0.14, 0.045, 0.3);
    leaf.rotateY(-0.6);
    leaf.translate(0.12, 0, 0.42);
    return mergeGeometries([stalk.toNonIndexed(), leaf.toNonIndexed()])!;
}

/// The stand-in for Flower.glb's "Blossom": five petals and a heart, facing +z at the stem's top.
function blossomGeometry(): THREE.BufferGeometry {
    const parts: Array<THREE.BufferGeometry> = [];
    for (let k = 0; k < 5; k++) {
        const petal = new THREE.SphereGeometry(0.5, 10, 6);
        petal.scale(0.44, 0.26, 0.07);
        petal.translate(0.24, 0, 0);
        petal.rotateY(-0.25);   // tipped up, a cup
        petal.rotateZ(<f64>k * Math.PI * 2 / 5);
        petal.translate(0, 0, 1.0);
        parts.push(petal.toNonIndexed());
    }
    const heart = new THREE.SphereGeometry(0.11, 10, 8);
    heart.scale(1, 1, 0.7);
    heart.translate(0, 0, 1.04);
    parts.push(heart.toNonIndexed());
    return mergeGeometries(parts)!;
}

function argNumber(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

export class InstancingScatter extends THREE.ThreeLayout {
    /// The GUI's count: flowers shown (0 to 2000).
    @input count: f64 = COUNT;
    /// The GUI's distribution: false "random", true "weighted".
    @input weighted: bool = false;

    stemMesh: THREE.InstancedMesh = new THREE.InstancedMesh(stemGeometry(),
        new THREE.MeshStandardMaterial({ color: 0x3fa89a, roughness: 0.8 }), COUNT);
    blossomMesh: THREE.InstancedMesh = new THREE.InstancedMesh(blossomGeometry(),
        new THREE.MeshStandardMaterial({ color: 0xffffff, roughness: 0.6 }), COUNT);
    surface: THREE.Mesh = new THREE.Mesh();
    sampler: MeshSurfaceSampler? = null;
    ages: Float32Array = new Float32Array(COUNT);
    scales: Float32Array = new Float32Array(COUNT);
    dummy: THREE.Object3D = new THREE.Object3D();
    time: f64 = 0;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        const surfaceArg = context.arg("surface");
        const surfaceGeometry = surfaceArg != null && surfaceArg! == "box"
            ? new THREE.BoxGeometry(10, 10, 10).toNonIndexed()
            : new THREE.TorusKnotGeometry(10, 3, 100, 16).toNonIndexed();
        const surfaceMaterial = new THREE.MeshLambertMaterial({ color: 0xFFF784 });
        this.surface = new THREE.Mesh(surfaceGeometry, surfaceMaterial);

        // Assign random colors to the blossoms.
        const color = new THREE.Color();
        for (let i = 0; i < COUNT; i++) {
            color.setHex(blossomPalette[<i32>Math.floor(Math.random() * <f64>blossomPalette.length)]);
            this.blossomMesh.setColorAt(i, color);
        }

        this.count = Math.max(0, Math.min(<f64>COUNT, Math.round(argNumber(context, "count", this.count))));
        const distribution = context.arg("distribution");
        if (distribution != null) this.weighted = distribution! == "weighted";

        this.resample();

        const camera = new THREE.PerspectiveCamera(60, 1, 0.1, 100);
        camera.position.set(25, 25, 25);
        camera.lookAt<f64>(0, 0, 0);
        this.camera = camera;

        const scene = this.scene;
        scene.background = new THREE.Color(0xE39469);

        const pointLight = new THREE.PointLight(0xAA8899, 2.5, 0, 0);
        pointLight.position.set(50, -25, 75);
        scene.add(pointLight);

        scene.add(new THREE.AmbientLight(0xffffff, 3));

        scene.add(this.stemMesh);
        scene.add(this.blossomMesh);

        scene.add(this.surface);
        return true;
    }

    resample(): void {
        this.sampler = new MeshSurfaceSampler(this.surface)
            .setWeightAttribute(this.weighted ? "uv" : "")
            .build();

        for (let i = 0; i < COUNT; i++) {
            this.ages[i] = <f32>Math.random();
            this.scales[i] = <f32>scaleCurve(<f64>this.ages[i]);
            this.resampleParticle(i);
        }

        this.stemMesh.instanceMatrix.needsUpdate = true;
        this.blossomMesh.instanceMatrix.needsUpdate = true;
    }

    resampleParticle(i: i32): void {
        this.sampler!.sample(_position, _normal);
        _normal.add(_position);

        const dummy = this.dummy;
        dummy.position.copy(_position);
        const s = <f64>this.scales[i];
        dummy.scale.set(s, s, s);
        dummy.lookAt<THREE.Vector3>(_normal);
        dummy.updateMatrix();

        this.stemMesh.setMatrixAt(i, dummy.matrix);
        this.blossomMesh.setMatrixAt(i, dummy.matrix);
    }

    updateParticle(i: i32): void {
        // Update lifecycle.

        this.ages[i] += 0.005;

        if (this.ages[i] >= 1) {
            this.ages[i] = 0.001;
            this.scales[i] = <f32>scaleCurve(<f64>this.ages[i]);

            this.resampleParticle(i);

            return;
        }

        // Update scale.

        const prevScale = <f64>this.scales[i];
        this.scales[i] = <f32>scaleCurve(<f64>this.ages[i]);
        const ratio = <f64>this.scales[i] / prevScale;
        _scale.set(ratio, ratio, ratio);

        // Update transform.

        const dummy = this.dummy;
        this.stemMesh.getMatrixAt(i, dummy.matrix);
        dummy.matrix.scale(_scale);
        this.stemMesh.setMatrixAt(i, dummy.matrix);
        this.blossomMesh.setMatrixAt(i, dummy.matrix);
    }

    override animate(seconds: f64): void {
        this.time += seconds;
        const time = this.time;
        const scene = this.scene;
        scene.rotation.x = Math.sin(time / 4);
        scene.rotation.y = Math.sin(time / 2);

        const count = <i32>Math.max(0, Math.min(<f64>COUNT, Math.round(this.count)));
        this.stemMesh.count = count;
        this.blossomMesh.count = count;
        for (let i = 0; i < count; i++) {
            this.updateParticle(i);
        }

        this.stemMesh.instanceMatrix.needsUpdate = true;
        this.blossomMesh.instanceMatrix.needsUpdate = true;

        this.stemMesh.computeBoundingSphere();
        this.blossomMesh.computeBoundingSphere();
    }

    override onPointerDown(event: PointerEvent): void {
        this.downX = <f64>event.position.x;
        this.downY = <f64>event.position.y;
        this.moved = false;
        event.hit();
    }

    override onPointerMove(event: PointerEvent): void {
        const dx = <f64>event.position.x - this.downX, dy = <f64>event.position.y - this.downY;
        if (dx * dx + dy * dy > 16) this.moved = true;
    }

    override onPointerUp(event: PointerEvent): void {
        if (this.moved) return;
        // A tap: the other distribution, resampled.
        this.weighted = !this.weighted;
        this.resample();
    }
}
