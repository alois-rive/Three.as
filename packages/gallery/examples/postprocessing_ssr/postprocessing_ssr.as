// three.js's webgl_postprocessing_ssr, ported: screen space reflections
// (SSRPass) on the Draco bunny (examples/shared/bunny.drc, decoded in a
// Rive job), a box, a sphere and a cone standing on a ground mirror
// (ReflectorForSSRPass, the pass's groundReflector); only the selected
// objects (`selects`) reflect. The camera circles the bunny until the
// first press; then drag to orbit. A tap (a press without a drag) cycles
// the pass's OUTPUT: Default, SSR, Beauty, Depth, Normal, Metalness.
// Not ported: the stats panel and the lil-gui panel (its options are the
// inputs below and these `--arg`s).
//
// `--arg output=N` starts on SSRPass.OUTPUT N (0, 1, 3, 4, 5 or 7);
// `--arg angle=A` places the circling camera at A radians;
// `--arg ssr=0` renders without the composer (three.js's "Enable SSR" off);
// `--arg groundReflector=0`, `--arg bouncing=1`, `--arg blur=0`,
// `--arg infiniteThick=1`, `--arg otherMeshes=0` as the panel's options.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { EffectComposer } from "lib:threeas/three/addons/postprocessing/EffectComposer";
import { OutputPass } from "lib:threeas/three/addons/postprocessing/OutputPass";
import { SSRPass, SSRPassParameters } from "lib:threeas/three/addons/postprocessing/SSRPass";
import { ReflectorForSSRPass, ReflectorForSSRPassOptions } from "lib:threeas/three/addons/objects/ReflectorForSSRPass";
import { DRACOLoader } from "lib:threeas/three/addons/loaders/DRACOLoader";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";
import { Promise } from "rive/promise";

const OUTPUTS: Array<i32> = [0, 1, 3, 4, 5, 7];

function flag(context: Context, name: string, fallback: bool): bool {
    const v = context.arg(name);
    if (v == null) return fallback;
    return v! != "0" && v! != "false";
}

export class PostprocessingSsr extends THREE.ThreeLayout {
    /// three.js's "Enable SSR": render through the composer.
    @input enableSSR: bool = true;
    @input autoRotate: bool = true;
    @input otherMeshes: bool = true;
    @input groundReflector: bool = true;

    composer: EffectComposer? = null;
    ssrPass: SSRPass? = null;
    reflector: ReflectorForSSRPass? = null;
    otherMeshList: Array<THREE.Mesh> = [];
    selects: Array<THREE.Object3D> = [];
    angle: f64 = 0;
    private appliedGround: bool = true;
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        const renderer = this.renderer!;
        const camera = new THREE.PerspectiveCamera(35, 1, 0.1, 15);
        camera.position.set(0.13271600513224902, 0.3489546826045913, 0.43921296427927076);
        this.camera = camera;

        const scene = this.scene;
        scene.background = new THREE.Color(0x443333);
        scene.fog = new THREE.Fog(0x443333, 1, 4);

        // Ground
        const plane = new THREE.Mesh(
            new THREE.PlaneGeometry(8, 8),
            new THREE.MeshPhongMaterial({ color: 0xcbcbcb }),
        );
        plane.rotation.x = -Math.PI / 2;
        plane.position.y = -0.0001;
        scene.add(plane);

        // Lights
        const hemiLight = new THREE.HemisphereLight(0x8d7c7c, 0x494966, 3);
        scene.add(hemiLight);

        const spotLight = new THREE.SpotLight();
        spotLight.intensity = 8;
        spotLight.angle = Math.PI / 16;
        spotLight.penumbra = 0.5;
        spotLight.position.set(-1, 1, 1);
        scene.add(spotLight);

        // Decoded in a Rive job; the bunny appears a frame or two later.
        this.loadBunny(new DRACOLoader(context));

        let mesh = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.05, 0.05),
            new THREE.MeshStandardMaterial({ color: 0x008000 }));   // 'green'
        mesh.position.set(-0.12, 0.025, 0.015);
        scene.add(mesh);
        this.otherMeshList.push(mesh);
        this.selects.push(mesh);

        mesh = new THREE.Mesh(new THREE.IcosahedronGeometry(0.025, 4),
            new THREE.MeshStandardMaterial({ color: 0x00ffff }));   // 'cyan'
        mesh.position.set(-0.05, 0.025, 0.08);
        scene.add(mesh);
        this.otherMeshList.push(mesh);
        this.selects.push(mesh);

        mesh = new THREE.Mesh(new THREE.ConeGeometry(0.025, 0.05, 64),
            new THREE.MeshStandardMaterial({ color: 0xffff00 }));   // 'yellow'
        mesh.position.set(-0.05, 0.025, -0.055);
        scene.add(mesh);
        this.otherMeshList.push(mesh);
        this.selects.push(mesh);

        const size = renderer.getDrawingBufferSize(new THREE.Vector2());
        const w = <i32>Math.max(1, size.x), h = <i32>Math.max(1, size.y);
        const options = new ReflectorForSSRPassOptions();
        options.clipBias = 0.0003;
        options.textureWidth = w;
        options.textureHeight = h;
        options.color = 0x888888;
        options.useDepthTexture = true;
        const groundReflector = new ReflectorForSSRPass(new THREE.PlaneGeometry(1, 1), options);
        groundReflector.material.depthWrite = false;
        groundReflector.rotation.x = -Math.PI / 2;
        groundReflector.visible = false;
        scene.add(groundReflector);
        this.reflector = groundReflector;

        const controls = new OrbitControls(camera, renderer);
        controls.enableDamping = true;
        controls.target.set(0, 0.0635, 0);
        controls.update();
        this.controls = controls;

        // composer

        this.groundReflector = flag(context, "groundReflector", this.groundReflector);
        this.appliedGround = this.groundReflector;
        const composer = new EffectComposer(renderer);
        const params = new SSRPassParameters();
        params.renderer = renderer;
        params.scene = scene;
        params.camera = camera;
        params.width = size.x;
        params.height = size.y;
        params.groundReflector = this.groundReflector ? groundReflector : null;
        params.selects = this.groundReflector ? this.selects : null;
        const ssrPass = new SSRPass(params);
        composer.addPass(ssrPass);
        composer.addPass(new OutputPass());
        this.composer = composer;
        this.ssrPass = ssrPass;

        // The panel's settings, as three.js's example sets them.
        ssrPass.thickness = 0.018;
        ssrPass.infiniteThick = flag(context, "infiniteThick", false);
        ssrPass.maxDistance = 0.1;
        groundReflector.maxDistance = ssrPass.maxDistance;
        ssrPass.opacity = 1;
        groundReflector.opacity = ssrPass.opacity;
        ssrPass.bouncing = flag(context, "bouncing", false);
        ssrPass.blur = flag(context, "blur", true);
        const output = context.arg("output");
        if (output != null) ssrPass.output = <i32>parseFloat(output!);
        this.enableSSR = flag(context, "ssr", this.enableSSR);
        this.otherMeshes = flag(context, "otherMeshes", this.otherMeshes);
        const angle = context.arg("angle");
        if (angle != null) this.angle = parseFloat(angle!);
        return true;
    }

    async loadBunny(loader: DRACOLoader): Promise<void> {
        const settled = await loader.loadAsync("bunny").settled();
        if (!settled.ok) {
            this.context!.log("bunny.drc: " + settled.error);
            return;
        }
        const geometry = settled.value;
        geometry.computeVertexNormals();
        const material = new THREE.MeshStandardMaterial({ color: 0xa5a5a5 });
        const mesh = new THREE.Mesh(geometry, material);
        mesh.position.y = -0.0365;
        this.scene.add(mesh);
        this.selects.push(mesh);
        // Release decoder resources.
        loader.dispose();
    }

    override onResize(width: f64, height: f64): void {
        const r = this.renderer;
        const reflector = this.reflector;
        if (r == null || reflector == null) return;
        const size = r.getDrawingBufferSize(new THREE.Vector2());
        reflector.getRenderTarget().setSize(<u32>Math.max(1, size.x), <u32>Math.max(1, size.y));
        reflector.resolution.set(size.x, size.y);
    }

    override animate(seconds: f64): void {
        const camera = this.camera;
        if (this.autoRotate) {
            this.angle += seconds * 0.3;   // three.js: Date.now() * 0.0003
            camera.position.x = Math.sin(this.angle) * 0.5;
            camera.position.y = 0.2135;
            camera.position.z = Math.cos(this.angle) * 0.5;
            camera.lookAt<THREE.Vector3>(new THREE.Vector3(0, 0.0635, 0));
        }
        for (let i = 0; i < this.otherMeshList.length; i++) this.otherMeshList[i].visible = this.otherMeshes;
        const pass = this.ssrPass;
        const reflector = this.reflector;
        if (pass != null && reflector != null && this.appliedGround != this.groundReflector) {
            this.appliedGround = this.groundReflector;
            pass.groundReflector = this.groundReflector ? reflector : null;
            pass.selects = this.groundReflector ? this.selects : null;
        }
    }

    override onPointerDown(event: PointerEvent): void {
        this.autoRotate = false;
        this.downX = <f64>event.position.x;
        this.downY = <f64>event.position.y;
        this.moved = false;
    }

    override onPointerMove(event: PointerEvent): void {
        const dx = <f64>event.position.x - this.downX, dy = <f64>event.position.y - this.downY;
        if (dx * dx + dy * dy > 16) this.moved = true;
    }

    override onPointerUp(event: PointerEvent): void {
        const pass = this.ssrPass;
        if (this.moved || pass == null) return;
        let next = 0;
        for (let i = 0; i < OUTPUTS.length; i++) {
            if (OUTPUTS[i] == pass.output) next = (i + 1) % OUTPUTS.length;
        }
        pass.output = OUTPUTS[next];
    }

    override renderFrame(): void {
        const c = this.composer;
        if (this.enableSSR && c != null) {
            // TODO (three.js): groundReflector has full ground info, need use it to solve reflection gaps problem
            // on objects when camera near ground.
            c.render(this.delta);
        } else {
            this.renderer!.render(this.scene, this.camera);
        }
    }
}
