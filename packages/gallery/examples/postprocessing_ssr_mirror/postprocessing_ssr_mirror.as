// three.js's webgpu_postprocessing_ssr_mirror, ported: mirror screen space
// reflections (SSRNode, its non-stochastic path) followed by the
// roughness-dependent blur, on a circular metal floor (metalness 1,
// roughness 0.5) under a stand-in for three.js's Steampunk Camera model
// (a 3.9 MB glTF, not carried): a camera body, brass lens, rings, a
// viewfinder and a wheel of varied metalness and roughness, and three
// metal spheres from mirror-smooth to rough. Lit by a RoomEnvironment
// (environmentIntensity 1.25), ACES tone mapping, three.js's radial
// gradient background.
//
// three.js's pipeline: a pre-pass writes view normals, metalness and
// roughness and F0 (an MRT) and depth; a beauty pass renders the scene;
// SSR marches the pre-pass from the (reprojected) beauty; the output adds
// the reflections (raw or blurred) to the beauty, then SMAA. Here the
// pre-pass is renderer.setMRT, the beauty renders first and SSR reads it
// (no reprojection), and there is no SMAA.
//
// The camera circles until the first press; then drag to orbit. A tap (a
// press without a drag) cycles the output: Beauty, SSR, SSR DN (the
// blurred reflections) and Coverage. Not ported: the inspector panel
// (its options are the inputs below and these `--arg`s).
//
// `--arg output=N` starts on output N (0 Beauty, 1 SSR, 2 SSR DN, 3
// Coverage); `--arg angle=A` places the circling camera at A radians (0:
// three.js's (3, 2, 3)); `--arg ssr=0` renders the beauty only; `--arg
// quality=Q`, `intensity=I`, `maxDistance=D`, `thickness=T`,
// `binaryRefine=1`, `blur=0`, `blurQuality=N` and `roughness=R` (applied to
// the model, as the panel's slider) set the panel's options.

import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
import { RoomEnvironment } from "lib:threeas/three/addons/environments/RoomEnvironment";
import { OutputPass } from "lib:threeas/three/addons/postprocessing/OutputPass";
import { FullScreenQuad } from "lib:threeas/three/addons/postprocessing/Pass";
import { SSRNode, SSRNodeOptions, ssr } from "lib:threeas/three/addons/tsl/display/SSRNode";
import { Context } from "rive/host";
import { PointerEvent } from "rive/events";

const OUTPUT_NAMES: Array<string> = ["Beauty", "SSR", "SSR DN", "Coverage"];
// The camera's distance from the target at three.js's (3, 2, 3).
const RADIUS: f64 = Math.sqrt(18);

function flag(context: Context, name: string, fallback: bool): bool {
    const v = context.arg(name);
    if (v == null) return fallback;
    return v! != "0" && v! != "false";
}

function num(context: Context, name: string, fallback: f64): f64 {
    const v = context.arg(name);
    return v != null ? parseFloat(v!) : fallback;
}

function linear(hex: i32, k: i32): f64 {
    return THREE.SRGBToLinear(<f64>((hex >> k) & 0xff) / 255);
}

/// three.js's `screenUV.distance(.5).remap(0, 0.5).mix(color(0x888877),
/// color(0x776666))`: the mix in linear colour (extrapolated past 0.5 from
/// the centre, as the unclamped remap), stored as sRGB.
function gradient(size: i32): THREE.DataTexture {
    const data = new Uint8Array(size * size * 4);
    const a = 0x888877, b = 0x776666;
    for (let y = 0; y < size; y++) {
        for (let x = 0; x < size; x++) {
            const u = (<f64>x + 0.5) / <f64>size - 0.5, v = (<f64>y + 0.5) / <f64>size - 0.5;
            const t = Math.sqrt(u * u + v * v) / 0.5;
            const o = (y * size + x) * 4;
            for (let c = 0; c < 3; c++) {
                const k = 16 - c * 8;
                const l = linear(a, k) + (linear(b, k) - linear(a, k)) * t;
                const s = THREE.LinearToSRGB(Math.max(0, Math.min(1, l)));
                data[o + c] = <u8>Math.round(s * 255);
            }
            data[o + 3] = 255;
        }
    }
    const texture = new THREE.DataTexture(data, size, size);
    texture.colorSpace = THREE.SRGBColorSpace;
    texture.magFilter = THREE.LinearFilter;
    texture.minFilter = THREE.LinearFilter;
    texture.needsUpdate = true;
    return texture;
}

function standard(color: i32, metalness: f64, roughness: f64): THREE.MeshStandardMaterial {
    return new THREE.MeshStandardMaterial({ color: color, metalness: metalness, roughness: roughness });
}

export class PostprocessingSsrMirror extends THREE.ThreeLayout {
    /// three.js's "Enabled": SSR on (off: the beauty alone).
    @input enableSSR: bool = true;
    @input autoRotate: bool = true;
    @input quality: f64 = 0.5;
    @input intensity: f64 = 1;
    @input maxDistance: f64 = 1;
    @input thickness: f64 = 0.03;
    @input binaryRefine: bool = false;
    @input blur: bool = true;
    @input blurQuality: f64 = 1;

    /// 0 Beauty, 1 SSR, 2 SSR DN, 3 Coverage.
    output: i32 = 0;
    angle: f64 = 0;
    model: THREE.Group = new THREE.Group();

    mrt: THREE.MRT = THREE.mrt();
    prePass: THREE.RenderTarget? = null;
    beauty: THREE.RenderTarget? = null;
    combined: THREE.RenderTarget? = null;
    reflection: SSRNode? = null;
    combine: THREE.ShaderMaterial = new THREE.ShaderMaterial({ shader: "examples/postprocessing_ssr_mirror/ssr_mirror_combine" });
    quad: FullScreenQuad = new FullScreenQuad();
    outputPass: OutputPass = new OutputPass();
    private size: THREE.Vector2 = new THREE.Vector2();
    private downX: f64 = 0;
    private downY: f64 = 0;
    private moved: bool = false;

    override setup(context: Context): bool {
        const renderer = this.renderer!;
        renderer.toneMapping = THREE.ACESFilmicToneMapping;

        const camera = new THREE.PerspectiveCamera(35, 1, 0.1, 50);
        camera.position.set(3, 2, 3);
        this.camera = camera;

        const scene = this.scene;
        scene.background = gradient(128);

        this.buildModel();
        this.model.position.y = 0.1;
        scene.add(this.model);

        // Add a reflective plane under the camera

        const floorGeometry = new THREE.CircleGeometry(2, 64);
        const floorMaterial = new THREE.MeshStandardMaterial({ color: 0xffffff, metalness: 1, roughness: 0.5 });
        const floor = new THREE.Mesh(floorGeometry, floorMaterial);
        floor.rotation.x = -Math.PI / 2;
        floor.position.y = -0.8;
        scene.add(floor);

        const pmremGenerator = new THREE.PMREMGenerator(renderer);
        scene.environment = pmremGenerator.fromScene(new RoomEnvironment(), 0.04).texture;
        scene.environmentIntensity = 1.25;

        // Pre-pass: provides the data SSR needs (three.js also writes
        // velocity, for its reprojected beauty).
        this.mrt.set("normal", THREE.MRTOutput.normalView)
            .set("metalrough", THREE.MRTOutput.metalnessRoughness)   // vec2(metalness, roughness)
            .set("specular", THREE.MRTOutput.specularColorBlended);   // the material's F0
        const depth = new THREE.DepthTexture(1, 1);
        const prePass = new THREE.RenderTarget(1, 1, { type: THREE.HalfFloatType, count: 3, depthTexture: depth });
        const beauty = new THREE.RenderTarget(1, 1, { type: THREE.HalfFloatType });
        this.prePass = prePass;
        this.beauty = beauty;
        this.combined = new THREE.RenderTarget(1, 1, { type: THREE.HalfFloatType });

        // SSR
        const metalRough = prePass.textures[this.mrt.getIndex("metalrough")];
        const options = new SSRNodeOptions();
        options.camera = camera;
        options.metalnessNode = metalRough;   // .r
        options.roughnessNode = metalRough;
        options.roughnessChannel = 1;          // .g
        options.specularNode = prePass.textures[this.mrt.getIndex("specular")];
        this.binaryRefine = flag(context, "binaryRefine", this.binaryRefine);
        options.binaryRefine = this.binaryRefine;
        this.reflection = ssr(beauty.texture, depth, prePass.textures[this.mrt.getIndex("normal")], options);

        const combine = this.combine;
        combine.uniforms.set("mode", new THREE.Uniform<f64>(0));
        combine.uniforms.set("blur", new THREE.Uniform<f64>(1));
        combine.uniforms.set("tBeauty", new THREE.Uniform<THREE.Texture>(beauty.texture));
        combine.uniforms.set("tRaw", new THREE.Uniform<THREE.Texture>(this.reflection!.getRenderTarget().texture));
        combine.uniforms.set("tBlurred", new THREE.Uniform<THREE.Texture>(this.reflection!.getTextureNode()));
        combine.depthTest = false;
        combine.depthWrite = false;
        combine.blending = THREE.NoBlending;
        this.quad.material = combine;
        this.outputPass.renderToScreen = true;

        const controls = new OrbitControls(camera, renderer);
        controls.enableDamping = true;
        controls.update();
        this.controls = controls;

        // The panel's settings.
        this.enableSSR = flag(context, "ssr", this.enableSSR);
        this.quality = num(context, "quality", this.quality);
        this.intensity = num(context, "intensity", this.intensity);
        this.maxDistance = num(context, "maxDistance", this.maxDistance);
        this.thickness = num(context, "thickness", this.thickness);
        this.blur = flag(context, "blur", this.blur);
        this.blurQuality = num(context, "blurQuality", this.blurQuality);
        const roughness = context.arg("roughness");
        if (roughness != null) this.setModelRoughness(parseFloat(roughness!));
        this.output = <i32>num(context, "output", 0) % OUTPUT_NAMES.length;
        this.angle = num(context, "angle", 0);
        this.placeCamera();
        return true;
    }

    /// The stand-in for three.js's Steampunk Camera: about its size, of
    /// brass, steel, copper, leather and glass.
    private buildModel(): void {
        const brass = standard(0xc8a060, 1, 0.3);
        const steel = standard(0xb8bcc4, 1, 0.15);
        // The body: leather over a brass frame.
        this.part(new THREE.BoxGeometry(1.3, 0.8, 0.7), standard(0x4a2e1c, 0, 0.7), 0, 0, 0);
        this.part(new THREE.BoxGeometry(1.36, 0.08, 0.76), brass, 0, 0.44, 0);
        this.part(new THREE.BoxGeometry(1.36, 0.08, 0.76), brass, 0, -0.44, 0);
        // The lens: a brass barrel, a polished steel ring, dark glass.
        this.part(new THREE.CylinderGeometry(0.3, 0.34, 0.5, 48), brass, 0, 0, 0.6).rotation.x = Math.PI / 2;
        this.part(new THREE.TorusGeometry(0.3, 0.045, 16, 64), steel, 0, 0, 0.85);
        const glass = this.part(new THREE.SphereGeometry(0.27, 48, 24), new THREE.MeshPhysicalMaterial({
            color: 0x10141c, metalness: 0, roughness: 0.05, clearcoat: 1,
        }), 0, 0, 0.84);
        glass.scale.set(1, 1, 0.3);
        // A copper viewfinder on top, a steel winding wheel and a brass knot on the side.
        this.part(new THREE.CylinderGeometry(0.11, 0.11, 0.6, 32), standard(0xb87333, 1, 0.4), 0.38, 0.6, 0.05)
            .rotation.x = Math.PI / 2;
        this.part(new THREE.CylinderGeometry(0.26, 0.26, 0.08, 48), standard(0x9a9ea6, 1, 0.25), -0.72, 0, 0)
            .rotation.z = Math.PI / 2;
        this.part(new THREE.TorusKnotGeometry(0.1, 0.03, 96, 12), brass, -0.8, 0, 0).rotation.y = Math.PI / 2;
        // Three spheres on the floor, from mirror-smooth to rough.
        const sphere = new THREE.SphereGeometry(0.22, 48, 24);
        this.part(sphere, standard(0xffd27a, 1, 0.05), 1.05, -0.68, 0.75);
        this.part(sphere, standard(0xe0a080, 1, 0.35), -0.55, -0.68, 1.15);
        this.part(sphere, standard(0xd8dde6, 1, 0.7), 0.95, -0.68, -0.85);
    }

    private part(geometry: THREE.BufferGeometry, material: THREE.Material, x: f64, y: f64, z: f64): THREE.Mesh {
        const mesh = new THREE.Mesh(geometry, material);
        mesh.position.set(x, y, z);
        this.model.add(mesh);
        return mesh;
    }

    /// three.js's roughness slider: every model material.
    setModelRoughness(value: f64): void {
        const children = this.model.children;
        for (let i = 0; i < children.length; i++) {
            const c = children[i];
            if (c instanceof THREE.Mesh) {
                const m = (c as THREE.Mesh).material;
                if (m instanceof THREE.MeshStandardMaterial) (m as THREE.MeshStandardMaterial).roughness = value;
            }
        }
    }

    private placeCamera(): void {
        const camera = this.camera;
        const a = this.angle + Math.PI / 4;
        camera.position.set(Math.sin(a) * RADIUS, 2, Math.cos(a) * RADIUS);
        camera.lookAt<THREE.Vector3>(new THREE.Vector3(0, 0, 0));
    }

    override animate(seconds: f64): void {
        if (this.autoRotate) {
            this.angle += seconds * 0.15;
            this.placeCamera();
        }
        const reflection = this.reflection;
        if (reflection != null) {
            reflection.quality = this.quality;
            reflection.intensity = this.intensity;
            reflection.binaryRefine = this.binaryRefine;
            reflection.maxDistance = this.maxDistance;
            reflection.thickness = this.thickness;
            reflection.blurQuality = <i32>Math.max(1, Math.min(3, Math.round(this.blurQuality)));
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
        if (this.moved) return;
        this.output = (this.output + 1) % OUTPUT_NAMES.length;
    }

    override renderFrame(): void {
        const renderer = this.renderer!;
        const scene = this.scene, camera = this.camera;
        const reflection = this.reflection;
        if (!this.enableSSR || reflection == null) {
            renderer.render(scene, camera);
            return;
        }
        const size = renderer.getDrawingBufferSize(this.size);
        const w = <u32>Math.max(1, size.x), h = <u32>Math.max(1, size.y);
        const prePass = this.prePass!, beauty = this.beauty!, combined = this.combined!;
        prePass.setSize(w, h);
        beauty.setSize(w, h);
        combined.setSize(w, h);

        // Pre-pass: normals, metalness and roughness, F0, depth.
        renderer.setMRT(this.mrt);
        renderer.setRenderTarget(prePass);
        renderer.render(scene, camera);
        renderer.setMRT(null);

        // Beauty
        renderer.setRenderTarget(beauty);
        renderer.render(scene, camera);

        // SSR (reads this frame's beauty)
        reflection.updateBefore(renderer);

        // Combine, then the output transform (none for the coverage).
        this.combine.uniform<f64>("mode").value = <f64>this.output;
        this.combine.uniform<f64>("blur").value = this.blur ? 1 : 0;
        if (this.output == 3) {
            renderer.setRenderTarget(null);
            this.quad.render(renderer);
        } else {
            renderer.setRenderTarget(combined);
            this.quad.render(renderer);
            this.outputPass.render(renderer, combined, combined, this.delta, false);
        }
        renderer.setRenderTarget(null);
    }
}
