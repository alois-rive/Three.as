// three.js's webgpu_lights_clustered, ported: a grid of glowing spheres,
// each holding a point light of its own colour (about 860 lights) that
// bob in a wave over a glossy floor and four big spheres. ClusteredLighting
// (Forward+) lists the lights of each screen tile and depth slice, so each
// fragment shades only the few lights that reach it. Not ported: the
// inspector GUI and the cluster heat map overlay (three.js's
// getClusterLightCount), the FXAA pass, and instanceMatrix.setUsage
// (ThreeAS has no buffer usage hints).
//
// `--arg grid=N`: an N x N grid instead of 30 x 30; `--arg clustered=0`:
// without ClusteredLighting (every light lights every draw, at most 32), to
// compare the two on a small grid.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { ClusteredLighting } from "lib:threeas/three/addons/lighting/ClusteredLighting";
import { Context } from "rive/host";

const SPACING: f64 = 5;
const RADIUS: f64 = 0.5;
const WAVE_HEIGHT: f64 = 4;
const BIG_RADIUS: f64 = 6;
const BASE_POWER: f64 = 45;

class Ball {
    x: f64 = 0;
    z: f64 = 0;
    phase: f64 = 0;
    light: THREE.PointLight;

    constructor(light: THREE.PointLight) {
        this.light = light;
    }
}

export class LightsClustered extends THREE.ThreeLayout {
    balls: Array<Ball> = [];
    spheresMesh: THREE.InstancedMesh? = null;
    dummy: THREE.Object3D = new THREE.Object3D();
    time: f64 = 0;

    override setup(context: Context): bool {
        const gridArg = context.arg("grid");
        const GRID: i32 = gridArg != null ? max(1, <i32>parseFloat(gridArg!)) : 30;
        const clusteredArg = context.arg("clustered");

        const camera = new THREE.PerspectiveCamera(50, 1, 1, 200);
        camera.position.set(36, 18, 36);
        this.camera = camera;

        const renderer = this.renderer!;
        renderer.toneMapping = THREE.NeutralToneMapping;
        renderer.toneMappingExposure = 1;
        if (clusteredArg == null || clusteredArg! != "0") {
            renderer.lighting = new ClusteredLighting();   // set lighting system
        }
        const scene = this.scene;

        // ground

        const ground = new THREE.Mesh(
            new THREE.PlaneGeometry(1000, 1000).rotateX(-Math.PI / 2),
            new THREE.MeshPhongMaterial({ color: 0x2a2a2a, shininess: 80 }),
        );
        scene.add(ground);

        // four big spheres in the middle for the surrounding lights to play across

        const bigPositions: Array<THREE.Vector3> = [
            new THREE.Vector3(-9, BIG_RADIUS, -9),
            new THREE.Vector3(9, BIG_RADIUS, -9),
            new THREE.Vector3(-9, BIG_RADIUS, 9),
            new THREE.Vector3(9, BIG_RADIUS, 9),
        ];
        const bigGeometry = new THREE.SphereGeometry(BIG_RADIUS, 64, 32);
        const bigMaterial = new THREE.MeshPhongMaterial({ color: 0xdddddd, shininess: 80 });
        for (let i = 0; i < bigPositions.length; i++) {
            const bigSphere = new THREE.Mesh(bigGeometry, bigMaterial);
            bigSphere.position.copy(bigPositions[i]);
            scene.add(bigSphere);
        }

        // a grid of coloured spheres drawn as a single InstancedMesh; each is
        // unlit in its own colour and holds a matching point light at its centre

        const maxCount = GRID * GRID;
        const spheresMesh = new THREE.InstancedMesh(new THREE.SphereGeometry(RADIUS, 32, 16),
            new THREE.MeshBasicMaterial(), maxCount);
        scene.add(spheresMesh);
        this.spheresMesh = spheresMesh;

        const color = new THREE.Color();
        const span = <f64>(GRID - 1) * SPACING;
        const dummy = this.dummy;
        let i = 0;
        for (let ix = 0; ix < GRID; ix++) {
            for (let iz = 0; iz < GRID; iz++) {
                const x = <f64>ix * SPACING - span / 2;
                const z = <f64>iz * SPACING - span / 2;

                // leave a clearing where a big sphere sits
                let clearing = false;
                for (let b = 0; b < bigPositions.length; b++) {
                    const p = bigPositions[b];
                    if (Math.hypot(x - p.x, z - p.z) < BIG_RADIUS + 1) clearing = true;
                }
                if (clearing) continue;

                const phase = <f64>(ix + iz) * 0.5;

                dummy.position.set(x, RADIUS, z);
                dummy.updateMatrix();
                spheresMesh.setMatrixAt(i, dummy.matrix);

                color.setHSL(<f64>(ix * GRID + iz) / <f64>(GRID * GRID), 1.0, 0.5);
                spheresMesh.setColorAt(i, color);

                const light = new THREE.PointLight(color.getHex(), 1, 9);
                light.power = BASE_POWER;
                light.position.set(x, RADIUS, z);
                scene.add(light);

                const ball = new Ball(light);
                ball.x = x;
                ball.z = z;
                ball.phase = phase;
                this.balls.push(ball);

                i++;
            }
        }
        spheresMesh.count = i;

        // controls

        const controls = new OrbitControls(camera, renderer);
        controls.enableDamping = true;
        controls.target.set(0, 6, 0);
        controls.maxPolarAngle = Math.PI * 0.49;
        controls.minDistance = 4;
        controls.maxDistance = 400;
        controls.update();
        this.controls = controls;
        return true;
    }

    override animate(seconds: f64): void {
        const time = (this.time += seconds);
        const spheresMesh = this.spheresMesh!;
        const dummy = this.dummy;
        for (let i = 0; i < this.balls.length; i++) {
            const ball = this.balls[i];
            const y = RADIUS + (0.5 + 0.5 * Math.sin(time * 1.5 + ball.phase)) * WAVE_HEIGHT;
            dummy.position.set(ball.x, y, ball.z);
            dummy.updateMatrix();
            spheresMesh.setMatrixAt(i, dummy.matrix);
            ball.light.position.y = y;
        }
        spheresMesh.instanceMatrix.needsUpdate = true;
    }
}
