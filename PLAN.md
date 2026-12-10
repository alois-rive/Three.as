# ThreeAS plan

ThreeAS ports the three.js API to Rive: scenes are written in AnimaScript,
rendered with Rive's `GPUCanvas` (WebGPU-style passes and WGSL shaders), and
composited into the artboard like any other drawing.

## Principles

1. **Keep three.js signatures.** A three.js snippet should port by adding
   types and swapping `new WebGLRenderer()` for `new GPURenderer(context)`.
   AnimaScript has no unions or overloads, so three.js "number or vector"
   parameters become generic methods (`lookAt<T>(x: T, y, z)`), and
   parameter objects become typed classes filled by object literals
   (`new MeshStandardMaterial({ color: 0xff8800, roughness: 0.4 })`).
2. **Use Rive where Rive already has it.** `Matrix4` is backed by
   `rive/mat4`'s `Mat4` (projection, multiply and invert run there);
   `Texture.image` is a Rive `Image` (`context.image(name)`);
   `CanvasTexture` wraps a Rive 2D `Canvas`; time comes from `advance`;
   input comes from Rive pointer events; `Color.setHex` accepts a Rive
   `Color` (`0xAARRGGBB`, alpha ignored) so script inputs plug straight in.
3. **Rive-only helpers live in `three/rive/`**: things three.js cannot have,
   such as an artboard as a live texture.
4. **Same coordinate system as three.js**: right handed, Y up, cameras look
   down -Z, radians, linear working colour space, sRGB output. The one
   difference: projection matrices map depth to [0, 1] (WebGPU), as three.js
   does with `WebGPUCoordinateSystem`.

## Layout

Two Rive CLI projects (see README.md); the root holds docs/ and tools/.

```
packages/threeas/   the engine, published as the Rive library "threeas"
  three/            the library (no protocol classes; import "three/Three",
                    from another project "lib:threeas/three/Three")
    Three.as        re-exports everything: import * as THREE from "../three/Three"
    constants.as    three.js's constants
    math/ core/ objects/ scenes/ cameras/ lights/ materials/ geometries/
    textures/ loaders/ animation/ extras/ audio/
                    as three.js's src/
    renderers/      GPURenderer, RenderTarget (+ gpu/ internals)
    rive/           Rive-only: ArtboardTexture, ThreeLayout, Rive paths/nodes
    shaders/        WGSL (three.wgsl, mips, post/)
    addons/         three.js's examples/jsm ports, imported by path:
                    controls/, loaders/, postprocessing/, shaders/, math/, misc/ ...
  tests/            rive --test suites, fixtures/
packages/gallery/   the gallery page and the example artboards
  gallery/          the landing page (gallery.rml, make_gallery.py)
  examples/<name>/  one example each (<name>.as, <name>.rml, its assets)
tools/              cross-package scripts (publish, bench, screenshots, ...)
docs/               DEVIATIONS.md, screenshots
```

## Milestones

### M1: first scene (done)

Goal: the classic three.js "rotating cube" running in Rive, with a live
Rive artboard as the cube's texture.

- Math: Vector2, Vector3, Vector4, Quaternion, Euler, Matrix3, Matrix4
  (on `Mat4`), Color, MathUtils.
- Core: Object3D (hierarchy, transforms, lookAt, traverse), BufferAttribute,
  BufferGeometry (attributes, index, transforms, computeVertexNormals).
- Scene, Group, Mesh; PerspectiveCamera, OrthographicCamera.
- Geometries: BoxGeometry, PlaneGeometry, SphereGeometry.
- Materials: MeshBasicMaterial, MeshNormalMaterial, MeshLambertMaterial,
  MeshStandardMaterial (metal/roughness GGX, as three.js), with `map`,
  `side`, `transparent`, `opacity`, `depthTest`, `depthWrite`.
- Lights: AmbientLight, DirectionalLight, PointLight (three.js physical
  intensities and distance falloff), up to 8.
- Textures: Texture (from a Rive `Image`), DataTexture (raw RGBA8),
  CanvasTexture (a Rive `Canvas`), TextureLoader (image assets by name).
- `GPURenderer`: `setSize`, `setPixelRatio`, `setClearColor`, `render(scene,
  camera)`, `present(renderer)`, MSAA (`antialias`), depth, opaque then
  sorted transparent draws, sRGB output, premultiplied compositing.
- Rive: `ArtboardTexture` draws an artboard instance into a canvas and feeds
  it to a material; redrawn only after an advance changed it.
- Example `FirstScene`: lit, rotating cube textured with an animated
  artboard, on a procedural checker floor.
- Example `HelloCube`: three.js's "Creating a scene" tutorial, ported.
- Tests: math round trips (compose/decompose, invert, Euler/Quaternion),
  colours, geometry counts.

### M2: breadth of the core API

In steps, each committed with tests and a screenshot check:

- **M2a, bounds and culling (done).** Math: Box3, Sphere, Plane, Ray, Line3,
  Triangle, Frustum, Spherical, Cylindrical. `computeBoundingBox` /
  `computeBoundingSphere`, Layers, frustum culling in the renderer.
- **M2b, geometries (done).** Circle, Ring, Cylinder, Cone, Torus, TorusKnot,
  Capsule, Lathe, Polyhedron/Icosahedron/Octahedron/Tetrahedron/
  Dodecahedron, EdgesGeometry, WireframeGeometry.
- **M2c, shading (done; tone mapping from M5 came along).** Geometry groups with material arrays, vertexColors,
  MeshPhongMaterial, MeshToonMaterial, MeshMatcapMaterial,
  MeshDepthMaterial; `normalMap`, `roughnessMap`, `metalnessMap`, `aoMap`,
  `emissiveMap`, `alphaMap`; SpotLight, HemisphereLight; Fog, FogExp2;
  background texture; mipmap generation and anisotropy.
- **M2d, other primitives (done).** Line, LineSegments, LineLoop, Points, Sprite,
  InstancedMesh, LOD; LineBasicMaterial, LineDashedMaterial,
  PointsMaterial, SpriteMaterial; `wireframe`.
- **M2e, curves and shapes (done).** Curves (2D and 3D, CatmullRomCurve3,
  Béziers, ellipses, splines), CurvePath/Path/Shape/ShapePath, Earcut,
  ShapeGeometry, ExtrudeGeometry (bevels, path extrusion), TubeGeometry,
  and Rive `Path`s as shapes. (MeshPhysicalMaterial came in M2c; cube
  textures moved to M5, uniform chunks with dynamic offsets to M6;
  RectAreaLight dropped: it needs three.js's LTC lookup tables.)

### M3: Rive integration (done)

- `ThreeLayout`: lifecycle, resize, pixel ratio, present, controls and
  pointer forwarding handled; scripts override `setup` and `animate`.
- Raycaster (meshes with groups, instances, lines, points, sprites) on Rive
  pointer events; `ArtboardTexture` takes pointer events at the hit UV, so
  artboard UIs on 3D surfaces are interactive (clicks reach their state
  machines).
- OrbitControls and MapControls on Rive pointer and scroll events (one
  pointer rotates or pans, two pinch and pan, the wheel zooms).
- `RenderTarget` (WebGLRenderTarget): render to a texture, use it as a map,
  or draw its Rive `Image` in 2D.
- `Clock` / `Timer` fed by `advance`; `copyNodeTransform` drives objects
  from animated Rive nodes. Script inputs drive the scene directly (any
  `@input` field read in `animate`).
- Publishing as a Rive library is documented in the README (it needs a
  Rive account: `rive login`, `rive library publish`), not done from here.
- Not ported: TrackballControls, FlyControls, PointerLockControls,
  TransformControls, DragControls.

### M4: assets and animation (done)

- Animation: KeyframeTracks (number, vector, quaternion, colour, boolean;
  discrete, linear, smooth, glTF cubic spline), AnimationClip,
  PropertyBinding, AnimationMixer/AnimationAction (weights, loops, fades,
  cross-fades).
- SkinnedMesh, Skeleton, Bone (GPU skinning, 256 bones); morph targets
  (CPU blended).
- GLTFLoader from a BlobAsset (.glb): hierarchy, meshes, PBR materials and
  extensions, embedded textures, skins, morphs, animations, cameras,
  KHR_lights_punctual. A generated sample (tools/make_sample_glb.py).
- OBJLoader. (ObjectLoader dropped: three.js JSON scenes are rare in Rive
  projects.) meshopt/Draco/KTX2 decoding are left for later.

### M5: lighting quality (done)

- Shadows: directional, spot and point (six faces) shadow maps in a depth
  array texture, Basic/PCF/PCFSoft filtering, bias, normalBias, radius,
  intensity.
- Environment: equirectangular `scene.environment` / `envMap` lighting with
  three.js's IBL maths over the map's mip chain (not a GGX-prefiltered
  PMREM), environmentIntensity/Rotation, PMREMGenerator shim.
- Tone mapping (came in M2c).
- ShaderMaterial / RawShaderMaterial with WGSL shader assets and typed
  uniforms.
- Later: cube textures and cube environment maps, a real PMREM (GGX
  prefiltering pass), alpha-tested shadows.

### M6: post-processing and performance (done)

- (M6a, done) EffectComposer with RenderPass, ShaderPass, UnrealBloomPass,
  OutputPass, FXAAPass over HalfFloat (rgba16float) render targets. Later:
  SMAA, SSAO, bokeh.
- (M6b, done) Per-object blocks in one uniform buffer bound at dynamic
  offsets (one upload per draw list), redundant vertex/index/material binds
  skipped, InstancedMesh matrices uploaded as is (colours in their own
  buffer). The Benchmark artboard (1000 meshes, 10000 moving instances,
  interpreter tier) went from 6.1 ms to 4.2 ms of render script time:
  `rive . --artboard=Benchmark --bench=300`.
- Later: BatchedMesh; skipping unchanged object blocks; geometry uploads
  from `Blob`s (GPUBuffer.fromBlob) in the loaders; comparing against
  three.js in a browser; validating `--gpu-manifest` output with Rive's
  WebGPU validator (not installed here) before `--publish=web`.

### Coming next

Each milestone is split into steps committed one at a time, each with its
tests, an example artboard (or an addition to one), a screenshot check and
docs/DEVIATIONS.md updated. The Rive APIs each one relies on are named, so
a step can start by checking them (`rive docs animascript/api/<module>`).

### M7: textures and environments (done)

Goal: environments and textures as three.js has them, so glTF scenes and
three.js lighting setups look the same.

- **M7a, per-map sampling (done).** Every map its own sampler and UV transform
  (`offset`, `repeat`, `rotation`, `center`, `wrapS/T`, filters) and
  `channel` (uv, uv1, uv2), as three.js's `*MapTransform` uniforms; the
  "one sampler per material" deviation goes away.
- **M7b, cube textures (done).** CubeTexture, CubeTextureLoader (six image
  assets), cube backgrounds and `envMap`s, `CubeReflectionMapping` /
  `CubeRefractionMapping`; WebGLCubeRenderTarget and CubeCamera (six passes
  into a cube texture: `TextureType.cube`).
- **M7c, a real PMREM (done; an equirectangular GGX mip chain rather
  than three.js's cube-UV atlas).** PMREMGenerator ported (cube-UV layout, GGX
  importance-sampled blur passes): `fromEquirectangular`, `fromCubemap`,
  `fromScene`; RoomEnvironment (addon). Rough reflections then match
  three.js; the mip-chain approximation goes away.
- **M7d, HDR and data textures (done).** Float/half-float DataTexture
  (both upload as `rgba16float`), RGBELoader / HDRLoader (Radiance .hdr
  from a BlobAsset) and EXRLoader (NO/RLE/ZIPS/ZIP; PIZ later),
  DataArrayTexture, Data3DTexture. DepthTexture moved to M12b.
- **M7e, compressed textures (done; no Basis transcoding).** CompressedTexture with BC, ETC2 and ASTC
  (Rive's `bc` / `etc2` / `astc` features), KTX2Loader for KTX2 files that
  hold those formats directly (Basis transcoding later, if feasible in a
  job). Since: a CPU decoding fallback (BC1-5, BC7, ETC1/2, EAC, ASTC LDR
  in every footprint, in a job for large textures) for devices without the
  format, browsers included.
- Examples `Environments` (cube, .hdr and .exr environments, a roughness
  sweep, CubeCamera reflections) and `Textures` (uv transforms, uv1, KTX2).

### M8: materials completeness (done)

Goal: every three.js material option, so ported scenes and glTF assets
render as authored.

- **M8a, more maps (done).** `bumpMap`, `displacementMap` (vertex stage),
  `lightMap`, `specularMap`, object-space normal maps (`normalMapType`),
  the `tangent` attribute (and `computeTangents`), Lambert/Phong `envMap`
  with `combine`, `reflectivity`, `refractionRatio`; clearcoat reflecting
  the environment; the physical maps (clearcoat, sheen, specular,
  iridescence).
- **M8b, physical extensions (done).** MeshPhysicalMaterial `transmission`,
  `thickness`, `attenuationColor/Distance` (the opaque scene rendered to a
  mipmapped transmission target first, as three.js), `iridescence`,
  `anisotropy`, `dispersion`.
- **M8c, clipping and stencil (done).** `renderer.clippingPlanes`,
  `localClippingEnabled`, `material.clippingPlanes`, `clipIntersection`,
  `clipShadows`; material stencil state (`stencilWrite`, `stencilFunc`,
  `stencilRef`, masks and ops) on Rive's stencil pipelines.
- **M8d, shadow and alpha options (done; alphaToCoverage as alphaHash).** ShadowMaterial, MeshDistanceMaterial,
  alpha-tested shadows and `customDepthMaterial` /
  `customDistanceMaterial`, `shadowSide`, `alphaHash`, `alphaToCoverage`.
- **M8e, shader material reach (done; no `defines`: Rive has no
  pipeline-overridable constants).** A WGSL chunk library (three.js's
  ShaderChunk counterpart: lights, fog, tone mapping, colour space
  functions) ShaderMaterials can reuse, `lights: true` / `fog: true`
  support, and `defines` as WGSL pipeline-overridable constants if Rive
  exposes them.
- Example `MaterialsPlus`: glass, iridescent and anisotropic spheres, a
  clipped and capped model (stencil), bump and displacement.

### M9: lighting at scale (done)

- **M9a, many lights (done: 32 a render, 31 per draw, culled by range).** Lift the 8-light cap (light data in a storage or
  larger uniform buffer, per-object light lists or clustered lighting).
- **M9b, area and probe lights (done; LTC tables at 32 x 32; probes from
  equirectangular data).** RectAreaLight with three.js's LTC tables
  shipped as a blob asset (RectAreaLightUniformsLib), LightProbe,
  SphericalHarmonics3, LightProbeGenerator, HemisphereLightProbe.
- **M9c, shadows at scale (done: 24 layers in a 64 MB budget, CSM; real
  VSM and SpotLight.map left out, see DEVIATIONS).** More than 12 shadow layers (atlas sizing per
  light), CSM (cascaded shadow maps addon), real VSM, spot light `map`
  (projected textures, three.js r162+).
- Example `Lights`: a night street of point and area lights with cascaded
  sun shadows.

### M10: scene tools (done)

Goal: the helpers, utilities and controls that three.js examples lean on.

- **M10a, helpers (done).** AxesHelper, GridHelper, PolarGridHelper, BoxHelper,
  Box3Helper, PlaneHelper, ArrowHelper, CameraHelper,
  Directional/Point/Spot/HemisphereLightHelper, SkeletonHelper,
  VertexNormalsHelper (addon), ViewHelper (addon: the axis gizmo in a
  corner that turns the camera along a clicked axis).
- **M10b, object and geometry utilities (done; events take listener objects).** Deep `Object3D.clone/copy`,
  `BufferGeometry.clone/copy/toNonIndexed`, InterleavedBuffer and
  InterleavedBufferAttribute, EventDispatcher with typed events (`change`
  on controls, `added`/`removed`, `dispose`), BufferGeometryUtils
  (`mergeGeometries`, `mergeVertices`, `computeMikkTSpaceTangents`),
  SceneUtils, SkeletonUtils (`clone`, `retarget`).
- **M10c, more geometries (done; TeapotGeometry left out).** RoundedBoxGeometry, ParametricGeometry,
  ConvexGeometry (ConvexHull), DecalGeometry, TeapotGeometry, and
  TextGeometry: FontLoader's typeface JSON, plus Rive-only text from a Rive
  `Font`'s glyph outlines (`rive/text`).
- **M10d, wide lines (done; no worldUnits).** Line2, LineSegments2, LineMaterial, LineGeometry
  (screen-space quads with width in pixels or world units, dashes), so
  lines need not be one pixel wide.
- **M10e, more controls (done; ArcballControls left out).** TrackballControls, ArcballControls,
  FlyControls, FirstPersonControls, DragControls, TransformControls (with
  its gizmo), on Rive pointer events (PointerLockControls has no Rive
  counterpart).
- **M10f, BatchedMesh (done).** Many geometries in one draw (per-instance
  geometry ranges, visibility, matrices and colours), with its
  `optimize` and sorting.
- Examples `Editor` (TransformControls, ViewHelper, helpers, wide lines,
  addon geometry) and `Batched` (600 instances of four geometries).

### M11: loaders and formats (done)

- **M11a, glTF breadth (done; Draco, Basis and variants left out).** KHR_texture_transform, KHR_materials_*
  (transmission, volume, ior, specular, iridescence, anisotropy,
  emissive_strength, dispersion, unlit), KHR_mesh_quantization, sparse
  accessors, multiple UV sets, texture samplers per texture,
  EXT_meshopt_compression (meshopt decoder ported to AnimaScript).
  Draco and Basis later (decoder size and speed to be measured).
- **M11b, loading off the main lane (done: decoding in a job; Blob
  uploads left for later).** Parsing and decoding in Rive jobs
  (`rive/jobs`), vertex and index buffers created from Blobs
  (`GPUBuffer.fromBlob`), `loadAsync` returning a Rive `Promise`, so big
  models stay within the init budget and never stall a frame.
- **M11c, URLs (done).** `load(url)` through `rive/net` `fetch` where the host
  allows it (LoadingManager, `setPath`, progress callbacks as a listener
  interface).
- **M11d, other formats.** STLLoader, PLYLoader (done), SVGLoader (done: to
  ShapePaths, createShapes, strokes; also usable straight as Rive paths
  with `rivePathFromShapePath`; XML through `addons/libs/dom_parser`),
  FontLoader, ObjectLoader and `toJSON` (round trips of scenes, geometries,
  materials; **done**: toJSON returns a Dynamic, `THREE.JSON.stringify`
  writes it; ObjectLoader, MaterialLoader, BufferGeometryLoader; BatchedMesh
  and addon geometries' parameters left out), FBXLoader (binary and ASCII; done),
  GLTFExporter (**done**: r170's writer and default plugins, .glb bytes or
  .gltf text; images as PNGs encoded from pixels in memory, so Rive images,
  canvases and compressed textures are left out; no JPEG, no compression
  of PNGs, no KHR_mesh_quantization output).
- Example `Models`: a glTF with the extensions above, an STL and an SVG
  extruded, loaded asynchronously with a progress bar artboard.

### M12: rendering features and post-processing breadth (done)

- **M12a, views (done; example `Views`).** `setViewport`, `setScissor`, `setScissorTest` (split
  screens, insets), ArrayCamera, StereoCamera, multiple scenes in one
  canvas, `renderer.compile`, `info.memory`.
- **M12b, render target features (done; no readRenderTargetPixels: Rive has no GPU readback; logarithmic depth, not reversed).** Multiple render targets (`count`,
  textures array), depth textures, `readRenderTargetPixels`,
  `copyFramebufferToTexture`, `copyTextureToTexture`, reversed or
  logarithmic depth for large scenes.
- **M12c, anti-aliasing and AO passes (done; prepasses as three.js r170, MRT only through GTAOPass.setGBuffer).** SMAAPass, SSAARenderPass,
  TAARenderPass, SSAOPass, GTAOPass, SAOPass (normal and depth prepass
  via MRT).
- **M12d, effect passes (done; masks emulated without stencil).** OutlinePass, BokehPass, AfterimagePass,
  FilmPass, GlitchPass, DotScreenPass, HalftonePass, LUTPass (+ LUT
  loaders), RenderPixelatedPass, TexturePass, ClearPass,
  MaskPass/ClearMaskPass (stencil), selective bloom with layers.
- Example `Effects` (done): a pass picker (a Rive layout and view model) over one scene.

### M13: animation depth and Rive integration (done)

- **M13a, animation utilities (done).** AnimationUtils (`subclip`,
  `makeClipAdditive`), additive blending, AnimationObjectGroup, morph
  targets on the GPU (target texture, any number of targets),
  InstancedMesh morphs (`setMorphAt`), skeletons above 256 bones (bone
  texture).
- **M13b, 2D overlays (done).** The CSS2DRenderer / CSS3DRenderer counterpart:
  Rive artboards drawn in 2D at projected 3D positions (labels, tooltips,
  HUD markers), occluded on request (by raycast: scripts cannot read
  depth back), taking pointer events.
- **M13c, data binding (done).** Helpers that bind scene properties (transforms,
  material colours, light intensities, animation weights) to Rive view
  model properties both ways, so a Rive state machine or the editor can
  drive a three.js scene without script changes.
- **M13d, Rive-driven animation (done, within the scripting API: bones
  by name, timelines sampled; see DEVIATIONS).** Retarget Rive skeleton/bone animations
  onto three.js Skeletons, and Rive timelines onto Object3D transforms
  (beyond `copyNodeTransform`).
- Examples `Animation` (done) and `RiveDriven` (done).
- Not planned: XR, node materials and TSL (WGSL is the shading language here;
  spatial audio was added in M17).

### M14: performance and shipping (done)

Numbers, method and the three.js comparison recipe: [docs/PERFORMANCE.md](docs/PERFORMANCE.md).

- **M14a, measure (done).** `renderer.info.timings` (CPU per render
  stage), Benchmark `--arg profile|meshes|instances|still|serialcull`,
  `tools/screenshots.sh` + `tools/compare_shots.py` (every example, twice,
  before/after). Baseline: interpreted render 7.21 ms, AOT 2.46 ms.
- **M14b, CPU work per frame (done).** Object blocks keep their arena slot
  and are rewritten and uploaded (in runs) only when they change; material
  blocks once a view per material; per-view caches (geometries, material
  state, ShaderMaterial pipelines), pooled draw items, no per-frame garbage
  in the renderer's frame path. Interpreted render 7.21 -> 3.7 ms (still
  boxes 7.43 -> 3.24). From M13: morph texel conversion in a Rive job
  joined before the first pass (115 ms on the main lane interpreted for the
  Animation blob), MorphU blocks in one shared buffer at dynamic offsets,
  big bone textures upload only moved bones, overlay occlusion stops at
  the first hit. Pixel-identical (58 screenshots).
- **M14c, parallelism (done, partial by measurement).** Frustum culling in
  a `rive/parallel` call from 2048 candidates (pays from about that size
  compiled; interpreted from 1000). Skinning is on the GPU and
  Skeleton.update uses native Mat4 (parts cannot call the host); the CPU
  morph blend is a rare fallback: neither moved.
- **M14d, prebaked shader variants (done, optional).** As planned below:
  three.wgsl reads its fragment features through `v_*` functions;
  `GPURenderer.programKey`; `tools/bake_shaders.sh` (bash: record with
  `--arg threeShaderKeys=1`, generate `three/shaders/baked/*.wgsl` with
  only the key's two entry points, write `gpu/BakedShaders.as` with
  three.wgsl's hash; `--check`, `--clean`, `--max`, `--keys`); runtime
  fallback to the uber-shader, unbaked keys logged once unless
  `THREE_RELEASE`; same bind group layouts; `renderer.compile` pre-warms
  baked pipelines. AOT render with all 94 example keys baked: Benchmark
  2.43 -> 0.98 ms, Lights 2.71 -> 0.99, Environment 0.82 -> 0.08; the
  .riv grows about 0.5 MB a variant (9.2 -> 58.7 MB). Baked renders differ
  from the uber-shader at a few edge pixels (no `discard` plus folded
  constants; each feature alone is bit-exact). The repository ships no
  bake; WebGL2 and mobile timing still to do before recommending it.
- **M14e, CI (done).** `tools/bench.sh`: verify, test, bake freshness,
  release-build GLSL check, Benchmark interpreted and AOT against
  `tools/bench_baseline.txt` (30% + 0.1 ms), optional `--manifests`.
  `make_gallery.py --thumbs` fails on blank or tiny thumbnails.
- **M14f, WebGPU validation (done, own validator).** Rive's
  `tools/webgpu_validate` is not shipped; `tools/validate_manifest.py`
  checks every example's `--gpu-manifest` descriptors against WebGPU rules
  and the web limits (all pass). Not covered: draw-time dynamic offsets,
  same-pass read/write hazards, device-specific format support.
- **M14g, three.js comparison (documented, not run).** The matching
  scenes and what to measure: docs/PERFORMANCE.md.
- Not done: `--publish=web` and publishing the library (left to the main
  session), three.js measurements, baked-mode timing on WebGL2 and mobile.
- **Packaging (done).** The repository is two Rive projects:
  packages/threeas (the engine, published as the library `threeas`, on
  production; UAT optional) and packages/gallery (the page and the examples, one folder
  each), which imports the engine with `lib:threeas/...` and builds it from
  the sources next door through a library override. `tools/publish.sh`
  publishes the library (UAT or production) and the gallery.

The plan this milestone started from:

- Skip unchanged object blocks and uploads; per-frame allocation audit
  (no garbage in steady state).
- Skinning, morphs and culling of big scenes in parallel calls
  (`rive/parallel`) or compute, where Rive exposes it.
- Benchmarks with the ahead-of-time tier (`--aot`), against the same
  scenes in three.js in a browser; a regression bench in CI.
- **Prebaked shader variants (optional, "optimized" mode).** The default
  stays the uber-shader (one `three.wgsl`, features chosen by uniform
  flags), which always works. A bash script, `tools/bake_shaders.sh`, bakes
  specialized variants for what a project actually draws:
  1. The renderer computes a program key per draw, as three.js's
     `getProgramCacheKey`: material kind, maps present, skinning, morphs,
     fog, shadows, clipping, light counts by type.
  2. The script runs every artboard headless with a recording flag
     (`--arg`), collecting the keys the renderer logs.
  3. It generates WGSL per key from `three.wgsl`, the features as `const`
     booleans and constant light counts, so the compiler drops dead
     branches and unrolls loops (three.js's `#ifdef`s), as entry points of
     one generated asset (or one asset each), plus a registry module
     (key -> module and entry point, and a hash of `three.wgsl`).
  4. At runtime the renderer uses a baked variant when the key is in the
     registry and the hash matches, else falls back to the uber-shader
     (logging the unbaked key once in development builds).
  5. Variants keep the uber-shader's bind group layout first, so groups
     and the pipeline cache stay shared; stripping unused bindings per
     variant (more texture slots) comes after.
  Check freshness in CI (rerun the script, fail on a diff, then
  `tools/check_glsl.py` on the release .riv), cap the variant count, and
  benchmark both modes (load time and frame time, WebGL2 and mobile
  especially) before making it the recommended setup. `renderer.compile`
  pre-warms baked pipelines.
- From M13: morph textures are converted to half floats on the main lane
  when first drawn (the Animation example spreads its setup over frames
  to stay in the per-call budget: move the conversion into a job, or
  cache it); a big skeleton's bone texture is re-uploaded every
  frame; the MorphU block is a 16 KB buffer per morphed mesh; overlay
  occlusion raycasts the whole scene per label (pass `occluders`). The
  morph, bone-texture and instanced-morph paths are uniform branches in
  the uber-shader's vertex stage: candidates for baked variant flags.
- WebGPU validation of every example's `--gpu-manifest`, then
  `--publish=web` and publishing the library to the Rive community.

### M15: Draco geometry compression (done)

Done as below. The decoder is in `packages/threeas/three/addons/libs/draco/`
(Draco 1.5.7's decode paths, Apache 2.0); tests in `tests/draco_test.as`
against Draco's testdata (OBJ ground truth, bitstreams 1.1 to 2.3),
three.js's `bunny.drc` (Stanford bunny reference numbers) and Khronos
glTF-Draco samples beside their glTF variants (Box, Avocado, WaterBottle
for valence Edgebreaker, RiggedSimple for integer joints). Decode times
(bunny.drc, 69451 faces): 56 ms interpreted, 5.4 ms AOT. Ported but not
exercised by any fixture (old encoders wrote them): the deprecated predictive
Edgebreaker, multi-parallelogram and float tex-coord predictors, the
non-canonical octahedron transform with geometric normals, kd-tree levels
below 6. Not ported: kd-tree point clouds before bitstream 2.3.

- **DRACOLoader** (three.js `examples/jsm/loaders/DRACOLoader.js` API:
  `setDecoderPath` / `setDecoderConfig` / `preload` kept as no-ops or
  documented, `parse`, `load(name)`, `loadAsync(url)`,
  `decodeDracoFile`), with the decoder itself **ported to AnimaScript**
  (`packages/threeas/three/addons/libs/draco/`, from Google's Draco C++
  decoder or its spec): the `.drc` container, sequential and Edgebreaker
  (standard and valence) connectivity, the attribute decoders with
  quantization, the prediction schemes (delta, parallelogram,
  multi-parallelogram, constrained multi-parallelogram, tex-coords
  portable, geometric normal) and transforms (octahedron normals,
  wrap), and the rANS entropy coder. Point clouds too.
- Decoding runs in a Rive job (the pattern of GLTFLoader's `decodeGLTF`),
  so big meshes stay off the main lane.
- **GLTFLoader `KHR_draco_mesh_compression`** through
  `setDRACOLoader(dracoLoader)`, as three.js, in `load`, `parse` and the
  async path.
- Fixtures: real Draco files (Khronos glTF-Sample-Assets' `glTF-Draco`
  variants, three.js's `bunny.drc`), downloaded as data, licences noted;
  tests compare decoded attributes with the uncompressed versions.
- Example: the Models example gains a Draco-compressed glTF and a `.drc`
  point cloud.

### M16: popular addons (done)

All from three.js r170 `examples/jsm/objects/`, faithful ports in
`packages/threeas/three/addons/objects/`, each in the gallery:
- **Reflector**: planar mirror (virtual camera, clip plane, render target,
  texture matrix), `getRenderTarget`, `dispose`.
- **Refractor**: planar refraction, same machinery.
- **Water** (`Water.js`: mirror + normal map scrolling, sun light,
  distortion) and **Water2** (`Water2.js`: Reflector + Refractor + flow
  map or flow direction).
- **Sky** (Preetham model: turbidity, rayleigh, mie, sun position),
  usable with PMRemGenerator for environment lighting, as three.js's
  `webgl_shaders_sky` example.
- **Lensflare** and `LensflareElement` (occlusion through
  `copyFramebufferToTexture`, no readback needed).
- **MarchingCubes** (`MarchingCubes.js`: metaballs, planes, the field,
  `update()`), with its geometry built on the CPU each frame and uploaded.
- Example `Addons`: a scene with a mirror, refractive glass, an ocean
  (Water) under a Sky with a lens flare on the sun, and animated
  metaballs.

Done: all seven, plus WaterRefractionShader (webgl_refraction's rippled
glass), with tests of the MarchingCubes field and polygonization, the
Reflector / Refractor matrices and oblique clipping, and the shaders'
uniform layouts (tests/marching_cubes_test.as, tests/objects_test.as). The
renderer gained `Object3D.onBeforeRender` / `onAfterRender` (called before
and after a render's pass: a hook that renders makes the render collect
again) and `renderBufferDirect`, and now reads the camera's position from
its `matrixWorld` (it used to recompute `matrixWorld` from `matrix`, which
put cameras with `matrixAutoUpdate` off, a StereoCamera's eyes and the
Refractor's camera, at the origin; the Views example's stereo half is lit
from the right place now); the gallery's `Addons` example (a Water
ocean under a Sky lighting the scene through a PMREM, a Lensflare on the
sun, a Reflector, a Refractor with WaterRefractionShader, a Water2 pool on
a flow map, MarchingCubes metaballs) takes about 4.5 ms advance and 5.8 ms
render a frame interpreted, 0.3 ms and 2.3 ms ahead of time (800 x 600). The
new shaders (`three/shaders/objects/`) are now part of the published engine
library; see docs/DEVIATIONS.md.

### M17: spatial audio (done)

three.js's audio API (`src/audio/`), on Rive's audio API (`rive/audio`)
instead of Web Audio:
- **AudioListener** (an Object3D, usually on the camera: `setMasterVolume`,
  `getMasterVolume`, `context` replaced by the Rive audio engine, filters).
- **Audio** (non-positional: `setBuffer` / `setMediaElementSource`
  replaced by Rive audio assets, `play`, `pause`, `stop`, `setLoop`,
  `setLoopStart/End`, `setVolume`, `setPlaybackRate`, `setDetune`,
  `offset`, `duration`, `autoplay`, `onEnded` as a listener).
- **PositionalAudio** (panner and distance model as Web Audio's
  PannerNode: `setRefDistance`, `setRolloffFactor`, `setDistanceModel`
  linear / inverse / exponential, `setMaxDistance`,
  `setDirectionalCone(inner, outer, outerGain)`; equal-power stereo
  panning, plus a simple interaural delay and head-shadow low-pass for
  depth; no HRTF).
- **AudioAnalyser** (`getFrequencyData`, `getAverageFrequency`: an FFT on
  the mixed signal of an Audio, results back through a snapshot).
- **AudioLoader** (Rive audio assets by name; `loadAsync`; urls where the
  host allows fetching and decoding them).
- **PositionalAudioHelper**.
- How: each source decodes to PCM in a job (`AudioSource.toBlob`); one
  `AudioProcessor` mixes every playing voice on the audio thread (looping,
  playback rate, gain ramps to avoid clicks); the main lane computes each
  voice's gains, pan, delay and filter from the listener's and the
  object's world matrices every frame and publishes them through a
  `Snapshot`. Checked headless with `--render-audio` (levels and panning
  per channel against expected values).
- Example `Audio`: a few sound emitters moving around the camera (one
  with a cone), a non-positional ambience, an analyser bar graph, and
  the PositionalAudioHelper cones.

Done: `three/audio/` (AudioListener, Audio, PositionalAudio,
AudioAnalyser, AudioContext, the Web Audio node stand-ins in AudioNodes,
AudioMath, the mixer in AudioMixer, a WAV decoder), `loaders/AudioLoader`,
`addons/helpers/PositionalAudioHelper`; the gallery's `Audio` example and
its `AudioCheck` artboard; `tools/make_audio_samples.py` (the example's
original sounds) and `tools/check_audio.py` (panning, the three distance
models, cones, seamless loops, click-free stop and pause, the analyser's
peak, measured from `--render-audio` WAVs); `tests/audio_test.as`. The
listener publishes in `updateMatrixWorld` (as three.js) and in an explicit
`listener.update()` for frames without a render. The mixer costs about
0.03 ms per 512-frame block for eight panned, delayed and shadowed voices
compiled (0.3% of the block), 0.47 ms interpreted (4.4%). Left out: HRTF
convolution (equal-power panning plus an interaural delay and a head-shadow
low-pass instead), media streams, Web Audio nodes beyond gain, panner,
biquad, oscillator and analyser, `fftSize` above 4096, MP3 / FLAC from
fetched bytes (Rive decodes them only from audio assets). Still to do by
ear: a listening pass on desktop and on the web (a page with cross origin
isolation, where processors run; elsewhere the fallback plays assets
through Rive's `Audio.play` without panning). `three/audio/` is now published
in the engine library.

### M18: shader baking for any project (done)

As built (the plan it started from follows):

- **Engine.** `three/renderers/gpu/ShaderVariants.as` (`fnv1a64`,
  `bakedShaderName`): a key's variant is the shader asset
  `threeas_baked/v_<FNV-1a 64 of THREE_WGSL_HASH|key>`. `GPURenderer`
  looks a new key up once (`context.shader`) and caches the answer;
  `gpu/BakedShaders.as` and the stale check are gone. `--arg
  threeShaderKeys=1` logs `three shader key: <key> <asset> baked|uber`; a
  project with a bake logs its misses once in dev builds.
  `tests/shader_variants_test.as` (2 cases, vectors shared with the tool).
- **Checked first.** A missing `context.shader` name returns null in
  about 0.8 µs interpreted (the string included), with no log; a project
  file `threeas_baked/v_x.wgsl` is the asset `threeas_baked/v_x`, found
  from library code both through the override and from the downloaded
  snapshot (the published v5 ShaderMaterial drew it). So the planned
  naming stands.
- **`tools/threeas_bake.sh <project>`** (bash 3.2): options as planned
  plus `--max`, `--self-test` and `-h`. Artboards come from the project's
  `.rml` files (not `.libraries/`, `build/` or dot folders); one `rive
  --commands` run, each artboard drawn at 1 s and at `--time`; each
  source's keys are those logged before its own capture. It checks that
  the renderer named each key as the tool does (else the project runs
  another three.wgsl: an error naming `--engine`), warns when the engine
  predates M18, moves an old bake aside while recording. The snapshot is
  `.libraries/*/three_shaders_three.wgsl` (the `LibraryAsset` assetId
  picks one of several), its hash checked against its
  `ShaderSourceHash.as`. `tools/bake_shaders.sh` is gone.
- **Checks.** `tools/bake_e2e.sh` (bench.sh `--bake-e2e`): a copy of
  `tools/bake_fixture/` (two artboards, a `--scenario`) outside the
  repository, baked (9 keys), `--check`ed, run (every key found its
  variant), compared with the uber-shader, benched, a stale edit caught,
  cleaned, and a dry run against the downloaded snapshot. Gallery: 106
  keys over 39 artboards in 24 s; all baked (`--max=200`), the 64
  screenshots against `--arg threeUberShader=1`: up to 2.7% of a scene's
  pixels differ (Batched), at most 0.64% by more than 2 levels (Deform's
  flat shading), within M14d's "few edge pixels". Miss cost: Benchmark AOT
  render 2.54-2.55 ms unbaked with lookups vs 2.56-2.60 with them off
  (`threeUberShader`), noise; the fixture's Lit interpreted 1.89 vs 1.88
  and 3.47 vs 3.58 ms in two runs on a loaded machine (1.05-1.11 baked).
  The fixture's baked release: 9.4 MB, 215 GLSL shaders, 0 failing. Baked Benchmark AOT render 1.15 vs 2.46 ms
  (p50). Release `.riv` (override): 15.6 MB, 222 GLSL shaders unbaked;
  68.9 MB, 434 with 106 variants (0.50 MB and 2 GLSL shaders a variant),
  0 failing; the engine's 108. The gallery is committed unbaked;
  `tools/bench.sh` and `tools/publish.sh` run `--check` (passes with no
  bake) and bench.sh `--self-test`.
- Open: WebGL2 and mobile timing of baked variants (as M14d); keys that
  only interaction reaches still need a scenario or `--keys` (no static
  analysis is possible).

M14d bakes variants for the gallery only: `tools/bake_shaders.sh` records
the gallery's example artboards and writes the variants and a compiled-in
registry (`gpu/BakedShaders.as`) into the engine library. A project that
imports `lib:threeas` can do neither: it cannot edit the library, and the
library's variants would be the gallery's, not its own. M18 moves baking
into the project that draws.

Scenes cannot be analysed statically: materials, lights, fog and shadows
are built by script code at runtime, and loaded models (glTF, FBX ...)
add their own. So "analysing the project" means running it with the
renderer recording, as M14d does, on whatever the project contains.

- **Content-addressed variants, no registry.** A variant's shader asset is
  named `threeas_baked/v_<h>`, `<h>` a 64-bit FNV-1a hash (16 hex digits)
  of `THREE_WGSL_HASH + "|" + programKey`. On a program key it has not
  seen, `GPURenderer` computes the name, asks `context.shader(name)` once
  and caches the answer (`null`: the uber-shader). The asset can be
  anywhere the host file's assets are: the project (the normal case) or
  the engine library. A variant baked from another `three.wgsl` is never
  found, so a stale bake falls back by itself. `gpu/BakedShaders.as` and
  the stale-hash check go; `--arg threeShaderKeys=1` keeps logging keys
  (and says, per key, whether a variant was found). The bash tool and an
  engine test share test vectors for the hash.
- **`tools/threeas_bake.sh <project-dir>`**, bash, replacing
  `tools/bake_shaders.sh` (which becomes a thin wrapper on the gallery, or
  goes):
  - The `three.wgsl` to bake from: the project's library snapshot
    (`.libraries/threeas@<v>/three_shaders_three.wgsl`, the version the
    project runs) by default; `--engine=DIR` for engine sources (the
    gallery with its override, or the engine project itself).
  - Scenes: every artboard in the project's RML (`--artboard=A,B` to
    choose, `--main` for the main one only), each run headless for a set
    time (`--time=3s`); `--scenario=FILE` (repeatable) adds `rive
    --commands` scripts for states reached by interaction (pointer
    events, view model changes, later frames); `--keys=FILE` adds keys
    from logs of live sessions (`rive <dir> --arg threeShaderKeys=1` while
    someone plays it, or a web build's console).
  - Writes `<project>/threeas_baked/v_<h>.wgsl` (the M14d specialisation:
    the `@variant` block replaced by the key's constants, only the key's
    two entry points) and `threeas_baked/keys.txt` (key, asset, the
    artboards that drew it; for people and `--check`, not read at
    runtime).
  - Prints a report: keys per artboard, keys shared, variants written,
    the estimated .riv growth (about 0.5 MB a variant), what `--max`
    (default 48, most shared first) left out.
  - `--check` (CI: re-record, fail when keys.txt or a variant differs, or
    a variant is stale for the project's `three.wgsl`), `--clean`,
    `--dry-run`. Works on a project outside this repository.
- **Gallery and engine.** The engine ships no variants. The gallery bakes
  as any project (`tools/threeas_bake.sh packages/gallery
  --engine=packages/threeas`), still optional: the uber-shader stays the
  default. `tools/bench.sh`'s freshness check and `tools/publish.sh`
  follow; `tools/check_glsl.py` on a baked release build.
- **Checks.** Pixel comparison with and without a bake
  (`tools/screenshots.sh` + `compare_shots.py`, same tolerance as M14d);
  a test project outside `packages/` (a minimal scene importing the
  engine) baked end to end; a miss costs one `context.shader` lookup per
  key, measured with `--bench`.
- **Docs.** README: "Optimizing shaders for your project" (for library
  users, with the commands); AGENTS.md, DEVIATIONS.md, PERFORMANCE.md.

### M19: GPGPU (`GPUComputationRenderer`) (done)

three.js's `examples/jsm/misc/GPUComputationRenderer.js`: state kept in
float textures, computed each frame by fullscreen fragment passes that
read the previous state (two render targets a variable, ping-ponging), as
three.js's `webgl_gpgpu_*` examples use it.

- **Addon** `three/addons/misc/GPUComputationRenderer.as`, three.js's API
  (`addVariable`, `setVariableDependencies`, `init` returning an error or
  null, `compute`, `getCurrentRenderTarget`, `getAlternateRenderTarget`,
  `createShaderMaterial`, `createRenderTarget`, `createTexture`,
  `renderTexture`, `doRenderTarget`, `addResolutionDefine`,
  `setDataType`, `dispose`), a typed `GPUComputationVariable` for the
  variable literal.
- **Shaders are WGSL assets** on the ShaderMaterial contract: `resolution`
  first (three.js's define), then the caller's uniforms, then one texture
  per dependency in declared order and their sampler; texels read with
  `textureLoad`. A pass-through shader (`three/shaders/misc/gpu_computation`)
  copies the initial values and is the template of compute shaders.
- **Full precision.** FloatType state in rgba32float targets where the
  device renders 32-bit floats (`features().colorBufferFloat`), rgba16float
  otherwise; the initial DataTextures upload as 32-bit floats. Through
  three.js's `internalFormat` ("RGBA32F") on DataTextures and FloatType
  render targets, so nothing else changes format.
- **Tests** of the CPU side (headless suites have no GPU): init's errors,
  the targets and their options, dependency uniforms, ping-pong, the 32-bit
  formats and uploads. Pixels on the example.
- **Example** `GpgpuBirds`: `webgl_gpgpu_birds` (1024 birds, position and
  velocity variables, the pointer as the predator, separation / alignment
  / cohesion as script inputs).

As built:

- **Engine.** `three/addons/misc/GPUComputationRenderer.as` (exported from
  `Addons.as`), `three/shaders/misc/gpu_computation.wgsl`. 32-bit floats
  through three.js's `texture.internalFormat`: `DataUpload` keeps
  "RGBA32F" / "RG32F" / "R32F" FloatType data as floats; a FloatType
  `RenderTarget` with it is rgba32float when `features().colorBufferFloat`
  (asked only for such targets, at each render), rgba16float otherwise;
  the renderer drops blending (and MSAA) for rgba32float passes.
  `RenderTargetOptions` gained `internalFormat`, `wrapS`, `wrapT`,
  `minFilter`, `magFilter`; a target's textures carry its `type`.
- **Checked first.** Rive's layouts mark a texture only `textureLoad`ed as
  `unfilterable-float`, so rgba32float binds there (the manifest validates);
  an unused declared sampler is dropped from the layout, so the contract's
  sampler is kept with `_ = s_tex;`. Rive also compiles WGSL to HLSL,
  which cannot place a `vec3` after a float at WGSL's offset: the birds'
  `predator` uniform goes first.
- **Deviations** (docs/DEVIATIONS.md, "GPGPU"): WGSL assets holding both
  stages, the `resolution`-first binding order, `textureLoad`, `init()`
  queuing the initial copies for the next `compute()` (renders only from
  `draw()`), a nullable renderer for the headless suites, 0 for three.js's
  null wrap and filter arguments.
- **Tests.** `tests/gpu_computation_renderer_test.as` (10 cases) and
  `tests/float_targets_test.as` (2); 529 in all pass.
- **Example.** `GpgpuBirds` (artboard ids 0:4300-0:4390, card 29): the
  flock gathers within 4 s, the pointer opens a hole in it (checked with
  `--commands` frame by frame: plain `--advance` steps do not draw, so a
  screenshot shows one compute step). 0.27 ms render p50 a frame
  interpreted, 0.29 ms AOT (CPU: three renders; the GPU cost is the
  1024 x 1024 neighbour loop). Release GLSL: engine 112 shaders, gallery
  (override) 236, 0 failing; `validate_manifest.py --all` passes;
  the other examples' screenshots are unchanged.
- **Publish.** The gallery carries the new shader under its asset name
  (`packages/gallery/three/shaders/misc/gpu_computation.wgsl`) and builds
  only with the override until the engine library is republished; then
  update the gallery and delete the copy.

### M20: collisions (`Octree` + `Capsule`) (done)

three.js's `examples/jsm/math/Octree.js` and `Capsule.js` with
`examples/jsm/helpers/OctreeHelper.js`: a world's triangles in an octree,
spheres, capsules and boxes pushed out of it, rays cast into it, as
three.js's `games_fps` uses them. CPU only.

- **Addons** `three/addons/math/Capsule.as` (`start`, `end`, `radius`,
  `set`, `clone`, `copy`, `getCenter`, `translate`, `intersectsBox`),
  `three/addons/math/Octree.as` (`box`, `bounds`, `layers`,
  `trianglesPerLeaf`, `maxLevel`, `subTrees`, `triangles`, `addTriangle`,
  `calcBox`, `split`, `build`, the `get*Triangles` queries, the
  `triangle*Intersect` tests, `sphereIntersect`, `capsuleIntersect`,
  `boxIntersect`, `rayIntersect`, `fromGraphNode`, `clear`),
  `three/addons/helpers/OctreeHelper.as`. three.js's object literals or
  `false` become typed results or null.
- **Budget.** `fromGraphNode` runs in one call: measure it on the
  example's level against a script's ~200 ms budget.
- **Tests** of the geometry (sphere, capsule and box against known
  triangles: depth, normal, point), queries, build and split, transforms,
  layers, `clear` and the helper.
- **Example** `GamesFps`: `games_fps` on a level made of boxes, a ramp,
  stairs, platforms and pillars (three.js's collision-world.glb is not
  used): the capsule player with gravity, jumps and wall sliding, 100
  thrown spheres colliding with the world, the player and each other.

As built:

- **Engine.** `three/addons/math/Capsule.as`, `three/addons/math/Octree.as`
  (`OctreeCollision`, `OctreeTriangleCollision`, `OctreeRayHit`) and
  `three/addons/helpers/OctreeHelper.as`, exported from `Addons.as`; from
  three.js dev, so `triangleBoxIntersect`, `getBoxTriangles` and
  `boxIntersect` too. No WGSL.
- **A fix.** `split` ends the upper cells at the parent's max: three.js's
  `min + 2 * half` can round below it and drop the triangles on the max
  faces of the bounds (a test found the top of a level lost).
- **Speed.** `split` checks a triangle's bounds against a cell before the
  SAT test, and `Box3.intersectsTriangle` no longer allocates three axis
  arrays a call (same arithmetic): `fromGraphNode` on the example's level
  (37 meshes, ~650 triangles) went from 105 ms to 50 ms interpreted, 11
  ms to 3.4 ms AOT. Well inside the budget, so no incremental variant;
  DEVIATIONS says how to spread a larger world over frames.
- **Deviations** (docs/DEVIATIONS.md, "Collisions"): the typed results,
  the `split` fix, `fromGraphNode` reading through the index (no
  `toNonIndexed`), `box` nullable.
- **Tests.** `tests/capsule_test.as` (2 cases), `tests/octree_test.as`
  (12, with `Box3.intersectsTriangle`); 543 in all pass.
- **Example.** `GamesFps` (artboard ids 0:4400-0:4413, script 0:4490,
  card 30): three.js's player and sphere physics as written (5 substeps,
  capsule against the octree, spheres against the octree, the player and
  each other). Input: drag to look (no pointer lock in Rive), click or
  tap to throw (held longer, harder), WASD / arrows and Space through a
  FocusData child, H for the OctreeHelper (three.js's debug checkbox);
  an on-screen stick and jump button for touch; a gamepad's sticks,
  south button and right trigger. Until the first input it looks around
  and throws by itself, so the stage and its thumbnail show spheres.
  `--arg fpsTrace=1` logs the player twice a second, which the checks
  used: stairs climbed (0.2 m steps), wall sliding (x pinned at the
  wall, z moving), jumps, the stick and button. `--bench` (autoplay,
  spheres flying): advance p50 2.8 ms interpreted, 0.32 ms AOT; render
  p50 0.85 ms / 1.0 ms. Release GLSL: engine 112 shaders, gallery
  (override) 236, 0 failing (no new shader); `validate_manifest.py
  --all` passes.
- **Publish.** The example imports addons the published library lacks:
  it builds only with the override until the engine is republished.

### M21: reflections

Local reflections, in parts.

#### M21a, box-projected environment maps (done)

three.js's BPCEM (TSL `getParallaxCorrectNormal`, used by
`webgpu_materials_envmaps_bpcem`): a cube map captured inside a room,
looked up toward where the reflected ray leaves the room's box, so the
reflected walls stay where they are instead of sliding with the camera.

- **API**: a typed `EnvMapBox` (`size`, `position`, optional
  `capturePosition`) as `material.envMapBox` on the materials with
  `envMap`, for whichever environment the draw samples; a CPU
  `getParallaxCorrectNormal` for parity and tests.
- **Fix three.js's problems rather than copy them**: dev's box bounds
  (r170's are wrong off the origin), radiance only and after the
  roughness bend (r170's lookup also replaces the irradiance's and drops
  the bend), a capture position (three.js assumes the box's centre).
- **Shader**: one helper in three.wgsl, the box in the draw's uniforms
  (no binding: all 16 fragment textures are used), a `v_env_box` variant
  answer and `;box=1` in the program key only when on, so scenes without
  a box keep their pixels and their baked variants' names.
- **Tests** of the CPU maths, the material plumbing, the uniform layout
  and the key; pixel identity of every existing example.
- **Example** `EnvmapsBpcem`: three.js's room, two RectAreaLights with
  RectAreaLightHelpers (ported), the CubeCamera at the floor, procedural
  textures in place of three.js's images, a tap toggling the projection;
  the cube captured once, not every frame.

As built:

- **Engine.** `three/materials/EnvMapBox.as` (`EnvMapBox` with `set`,
  `copy`, `clone`, `getCapturePosition`, `project`;
  `getParallaxCorrectNormal(normal, cubeSize, cubePos, positionWorld,
  target)`; `boxProjectedDirection`, the shader's maths), exported from
  `Three.as`. `envMapBox` on MeshBasic, Lambert, Phong and Standard (so
  Physical) materials and their parameters; `copy()` clones it.
  `MaterialUniforms.envMapBox`; `renderers/gpu/EnvBox.as` writes it into
  the material block (ObjU `env_box`, `env_box_half`, `env_box_capture`
  at 1296-1343: `OBJ_USED` 1344 of 1536).
- **Shader.** three.wgsl's `box_project(dir, world)`: dev's bounds and
  safeDir, the hit minus the capture point, normalized; uncorrected outside
  the box (1e-4 relative tolerance) or on a zero hit. Called on the IBL
  radiance direction after the roughness (and anisotropy) bend, on the
  clearcoat's radiance and in `env_combine` when reflecting; irradiance
  and refraction untouched. World space, before `environmentRotation`.
- **Variants.** `v_env_box()`; the program key gains `;box=1` (after
  `;clustered=1`) only with a box. The key is now built by
  `ShaderVariants.programKeyOf`, a pure function the tests call;
  `tools/threeas_bake.sh` parses `box=`. Its self-test vectors are
  unchanged. Baking EnvmapsBpcem gives 5 keys, one `;box=1`; baked and
  uber renders differ at 7 pixels (2 above 2 levels), as other bakes.
- **Addon.** `three/addons/helpers/RectAreaLightHelper.as` (three.js's,
  with the `-1` colour convention of the light helpers), exported from
  `Addons.as`, for the example.
- **Deviations** (docs/DEVIATIONS.md, "Materials", "Shader programs",
  "Helpers"): the property instead of a TSL lookup node, dev's bounds,
  radiance only after the roughness bend, normalized, the capture
  position, uncorrected outside the box, the rotation order.
- **Tests.** `tests/env_map_box_test.as` (10 cases: centred and
  off-centre boxes with r170's wrong answer spelled out, axis-aligned
  directions, a point outside, the capture position, copy/clone through
  every material, the block layout and the bytes written, the key with
  and without `;box=1`, the shared vector unchanged) and a
  RectAreaLightHelper case in `helpers_test.as`; 572 in all pass (engine
  and gallery).
- **Pixels.** `tools/screenshots.sh` before (the base commit and its
  three.wgsl) and after (this three.wgsl copied over the snapshot's): all
  72 captures identical. One Editor capture differs by 4 pixels of one
  level between two runs of the base itself (noise; the second base run
  matches every after capture).
- **Example.** `EnvmapsBpcem` (artboard ids 0:4800-0:4811, script
  0:4890, card 32): three.js's room (walls at x ±100, z ±50, y -50..50),
  so the box is size (200, 100, 100) at the origin, captured at the floor
  (0, -49, 0); three.js's (0, -50, 0) only looked right through r170's
  bug. Procedural brick colour and bump maps and a Voronoi-tile roughness
  map (DataTextures) replace three.js's images; the bricks are made at the
  first frame (both maps in one call came close to the ~200 ms budget
  interpreted). The 256 cube is captured once, after the room is built
  (`recapture()` to redo it). A tap toggles the projection (`--arg box=0`
  starts off); roughness is an input. With it on, the floor mirrors the
  back wall's bricks continuing below its base at their size; off, it
  shows them magnified and smeared. `--bench`: render p50 0.61 ms
  interpreted.
- **Publish.** Published with M21b as production library v12 (the
  gallery imports it): before that the example built only with the
  override and drew box projection only with this three.wgsl copied into
  the snapshot.

#### M21b, screen-space reflections (done)

three.js r170's `examples/jsm/postprocessing/SSRPass.js` with
`shaders/SSRShader.js` (`SSRShader`, `SSRDepthShader`, `SSRBlurShader`)
and `objects/ReflectorForSSRPass.js`, the ground mirror SSRPass's
`groundReflector` draws.

- **Addons** `three/addons/postprocessing/SSRPass.as` (three.js's
  constructor fields, defaults, `OUTPUT` values, the `selects`,
  `bouncing`, `distanceAttenuation`, `fresnel`, `infiniteThick`
  properties, `renderPass`, `renderOverride`, `renderMetalness`,
  `setSize`, `dispose`), `three/addons/shaders/SSRShader.as`,
  `three/addons/objects/ReflectorForSSRPass.as` (`doRender`,
  `getRenderTarget`, `maxDistance`, `opacity`, `fresnel`,
  `distanceAttenuation`, `useDepthTexture`); WGSL in
  `three/shaders/post/` and `three/shaders/objects/`. Exported from
  `Addons.as`.
- **Platform.** Linear HDR targets for what three.js keeps in 8-bit ones,
  explicit writes where GLSL leaves the output unwritten, `textureLoad`
  in the march, the camera re-read every render, a composite matching
  three.js's SrcAlpha blend over premultiplied buffers.
- **Tests** of construction, `OUTPUT`, the setters' uniforms, `setSize`,
  `dispose` and the uniform layouts; renders are checked in the example
  (suites have no GPU).
- **Example** `PostprocessingSsr`: three.js's webgl_postprocessing_ssr.

As built:

- **Engine.** `SSRPass` (`SSRPassParameters`, `SSRPassOutput`,
  `SSRCompositeShader`), `SSRShader.as`, `ReflectorForSSRPass`
  (`ReflectorForSSRPassOptions`); `ssr.wgsl`, `ssr_depth.wgsl`,
  `ssr_blur.wgsl`, `ssr_composite.wgsl` (Rive-only) and
  `objects/reflector_for_ssr.wgsl` (the output chunk, refreshed by
  `tools/make_shader_chunks.py`).
- **Deviations** (docs/DEVIATIONS.md, "Render targets and
  post-processing"): the typed parameters and options; defines as
  uniforms (`perspective` follows the camera, r170 leaves it on); SSR,
  blur and history targets HalfFloatType, the history cleared before its
  first use; `vec4(0)` where three.js writes nothing, the blur's 0 / 0
  guarded; the composite shader (three.js's colour, premultiplied
  "over" alpha); the SSR output premultiplied; sprites hidden from the
  metalness pass; ReflectorForSSRPass's `resolution` defaulting to its
  texture size, its world matrices updated in `doRender`, `dispose()`.
- **A fix found by the example.** SSRPass calls `doRender` before the
  render that updates world matrices; three.js reads the previous
  frame's. A headless first frame has none (the mirror rendered from the
  origin, the reflection black), so `doRender` updates the reflector's
  and the camera's world matrices first.
- **Tests.** `tests/postprocessing_ssr_test.as` (8 cases); 569 in all
  pass.
- **Example.** `PostprocessingSsr` (artboard ids 0:4900-0:4911, script
  0:4990, card 33): the scene, lights, camera and pass settings of three.js's
  example (`thickness` 0.018, `maxDistance` 0.1, `opacity` 1, the bunny
  and the three primitives selected). The bunny is `examples/shared/bunny.drc`
  (moved from `examples/models/`, Models uses it too), decoded in a job.
  The camera circles until the first press, then OrbitControls; a tap
  cycles the output; `--arg output=N`, `angle`, `ssr`, `groundReflector`,
  `bouncing`, `blur`, `infiniteThick`, `otherMeshes` set the panel's
  options. Screenshots of every output: the ground mirror under the
  objects, fading with height; the bunny reflecting the box (green) and
  the sphere (cyan) beside them; nothing on the background.
- **Cost.** `--bench=300` at 800 x 600 (MAX_STEP 1000): render mean
  1.8 ms (p50 1.5 ms) against 0.75 ms without the composer; with every
  object reflecting (no ground reflector, the floor marches too) 3.2 ms.
  Script work is a handful of passes; the march is GPU time, so MAX_STEP
  stays the diagonal.
- **Release.** GLSL: the engine 122 shaders (112 before: five new WGSL
  shaders, a vertex and a fragment stage each), the gallery with the
  override 263 (the engine's twice and the examples' 19; 141 once
  published and the carried copies gone), 0 failing;
  `validate_manifest.py --all` passes (PostprocessingSsr: 6 pipelines,
  17 layouts, 7 shaders). Every other example's screenshots are
  unchanged (`compare_shots.py`; the Gallery's differ by its "33 LIVE
  DEMOS" title).
- **Publish.** Production library v12 (with M21a). Until then the
  example built only with the override and the gallery carried the new
  shaders under their engine asset names (`packages/gallery/three/shaders/`);
  those copies were deleted once the gallery imported v12.

#### M21c, SSRNode (mirror and roughness blur)

three.js r188dev's `examples/jsm/tsl/display/SSRNode.js`, its mirror path
(`stochastic = false`) with the roughness blur, and the G-buffer it reads:
`renderer.setMRT(mrt)` (three.js's MRTNode) for the built-in materials.

- **Engine.** `renderer.setMRT` / `getMRT` and `three/renderers/common/MRT`
  (`MRT`, `mrt()`, `MRTOutput`), exported from `Three.as`;
  `three/addons/tsl/display/SSRNode.as` (`SSRNode`, `ssr()`,
  `SSRNodeOptions`), exported from `Addons.as`; WGSL
  `three/shaders/post/ssr_node.wgsl`, `ssr_node_blur.wgsl`,
  `ssr_node_resolve.wgsl`.
- **Tests** of the MRT API, its codes and program keys, and SSRNode's
  defaults, options, uniforms, sizes, layouts and dispose; renders are
  checked in the example.
- **Example** `PostprocessingSsrMirror`: three.js's
  webgpu_postprocessing_ssr_mirror.

As built:

- **The MRT pass.** three.wgsl gets `gbuffer()` (the inputs half of
  `surface()`: maps, normal / bump mapping, flat shading, cut-outs and
  clipping, PBR metalness / roughness with geometric AA, physical F0 /
  F90) and fragment entry points `fs_mrt1` to `fs_mrt4`, which write the
  outputs the frame block's `shadow_params.w` names (three bits a
  location; that lane was unused and stays 0 without an MRT, so the frame
  layout, `Layout.as`, the generated chunks and every other shader are
  unchanged). The pipeline key has `KEY_MRT` (bit 19), set on built-in
  materials' draws while an MRT is set at the top level; the entry is
  `fs_mrt<target count>` (`ShaderVariants.fragmentEntryOf`), and the
  program key reads `fs=fs_mrt<n>` (other keys unchanged, so the bake
  tool's self-test vectors stand; its key parsing now allows digits in
  entry names). Such pipelines have no blending; the render skips the
  background and the transmission pass. Renders nested in it (hooks'
  mirrors, PMREM / CubeCamera captures) shade: the example found the
  RoomEnvironment PMREM, captured inside the first MRT render, written as
  normals.
- **SSRNode.** three.js's fields and defaults, `getTextureNode`,
  `getRenderTarget`, `setSize` (`resolutionScale`), `updateBefore`
  (restores target, MRT, clear colour / alpha, autoClear), `dispose`;
  the march, `binaryRefine` bisection and luminance clamp as dev's TSL;
  DFGApprox for the DFG LUT; five blur levels (the raw target and four
  box-blurred targets at half, quarter ... size) resolved by roughness
  into one texture.
- **Deviations** (docs/DEVIATIONS.md, "Render target features" and
  "Render targets and post-processing"): the fixed MRT vocabulary (no
  `output`), unpacked normals, no blending / background / transmission,
  window depth; textures for nodes with channels, typed options, uniforms
  as fields, `updateBefore` called by hand after the beauty (no
  reprojection), mirror path only, DFGApprox, separate blur targets plus
  a resolve, `vec4(0)` for discard.
- **Tests.** `tests/ssr_node_test.as` (8 cases); 588 in all pass.
- **Example.** `PostprocessingSsrMirror` (artboard ids 0:5000-0:5011,
  script 0:5090, card 34): camera 35° at (3, 2, 3), a radial gradient
  background, RoomEnvironment PMREM (environmentIntensity 1.25), ACES; a
  metal disc floor (radius 2, metalness 1, roughness 0.5); the panel's
  defaults (quality 0.5, intensity 1, maxDistance 1, thickness 0.03,
  blur on, blurQuality 1; the roughness slider, 1, applies to the
  model only when moved: `--arg roughness`). Pre-pass MRT (normal,
  metalness / roughness, F0, depth), beauty, SSR, a combine shader
  (`ssr_mirror_combine.wgsl`: beauty + mix(raw, blurred, blur)) and an
  OutputPass. **The Steampunk Camera (`steampunk_camera.glb`) is not
  shipped**: a procedural stand-in (a leather and brass body, a lens,
  a viewfinder, three spheres of rising roughness) takes its place. No
  SMAA (three.js's example ends with it). A
  tap cycles Beauty / SSR / SSR DN / Coverage; OrbitControls after the
  first press; `--arg output`, `angle`, `ssr`, `quality`, `intensity`,
  `maxDistance`, `thickness`, `binaryRefine`, `blur`, `blurQuality`,
  `roughness`. Screenshots of every output: the spheres and the lens
  mirrored in the floor, softer as roughness rises; nothing on the
  background.
- **Cost.** `--bench=300` at 800 x 600: render mean 1.32 ms (p50 1.30
  ms) with SSR (pre-pass, beauty, march, four blur levels, resolve,
  combine, OutputPass) against 0.60 ms with the beauty alone (`--arg
  ssr=0`); PostprocessingSsr (SSRPass) takes 1.53 ms on the same machine.
- **Release.** GLSL: the engine 132 shaders (122 before: three new post
  shaders, a vertex and a fragment stage each, and four `fs_mrt`
  fragment stages), the gallery with the override 285 (153 once
  published and the carried copies gone: the engine's 132 and the
  examples' 21), 0 failing;
  `validate_manifest.py --all` passes (PostprocessingSsrMirror: 13
  pipelines, 18 layouts, 10 shaders). Every other example's
  screenshots are unchanged against a fresh capture of the base commit
  (`compare_shots.py`; the Gallery's differ by its card and "34 LIVE
  DEMOS"). With the edited three.wgsl copied over the snapshot's, one
  capture session differs at 26 edge pixels of the Editor's ViewHelper
  "Z" sprite by one level; Editor rendered alone is identical with either
  three.wgsl, so it is the session's order, not the shader.
- **Publish.** Production library v13. Until then the example built
  only with the override, the gallery carried the new shaders under their
  engine asset names (`packages/gallery/three/shaders/post/ssr_node*.wgsl`)
  and ran the edited three.wgsl only when it was copied over the
  snapshot's; the copies were deleted once the gallery imported v13.

### M22: sampling, noise and volumes

CPU sampling and noise addons, and volume rendering, in parts.

#### M22a, MeshSurfaceSampler and noise (done)

three.js's `examples/jsm/math/SimplexNoise.js`, `ImprovedNoise.js` and
`MeshSurfaceSampler.js`: 2D / 3D / 4D simplex noise from a random source,
Ken Perlin's improved noise, and weighted random points on a mesh's
surface, as three.js's `webgl_geometry_terrain` and
`webgl_instancing_scatter` use them. CPU only.

- **Addons** `three/addons/math/SimplexNoise.as` (`grad3`, `grad4`, `p`,
  `perm`, `simplex`, `noise`, `noise3d`, `noise4d`, `_dot*`),
  `three/addons/math/ImprovedNoise.as` (`noise`),
  `three/addons/math/MeshSurfaceSampler.as` (`setWeightAttribute`,
  `setRandomGenerator`, `build`, `sample`, the binary search).
- **Tests** against values from three.js's own files, the sampler's
  geometry (points on the triangles, normals, colours, uvs), weights and
  its distribution.
- **Examples** `GeometryTerrain` and `InstancingScatter`.

As built:

- **Engine.** The three addons and `three/addons/math/RandomFunction.as`
  (`RandomFunction`, `mathRandom`), exported from `Addons.as`; from three.js
  dev, so MeshSurfaceSampler reads indexed geometries through their index.
  No WGSL, no change to the engine outside these files.
- **Deviations** (docs/DEVIATIONS.md, "Sampling and noise"): random sources
  are `RandomFunction`s (SimplexNoise's `r` is an object with `random()`
  in three.js), `sample`'s optional targets are null, `setWeightAttribute()`
  takes "" for none, `distribution` is null before `build`. SSAOPass and
  GTAOPass keep their uniform random noise textures (three.js samples
  SimplexNoise), so their pixels are unchanged; DEVIATIONS says so.
- **Tests.** `tests/noise_test.as` (5 cases: seeded SimplexNoise 2D, 3D and
  4D values and its permutation, ImprovedNoise values, to 1e-12, from
  three.js's files run under node with the same Park-Miller source; ranges;
  zero at lattice points), `tests/mesh_surface_sampler_test.as` (7: points
  on an indexed plane and a box, normals of their faces, the face normal
  without a normal attribute, colours and uvs interpolated, zero-weight
  faces never sampled, a 3 : 1 area split within 0.72-0.78 over 8000
  samples, a seeded generator reproducible, the binary search); 600 in all
  pass.
- **Example** `GeometryTerrain` (artboard ids 0:5100-0:5117, script
  0:5190, card 35): three.js's heightmap (worldWidth / Depth 256, four
  octaves, summed as a Uint8Array sums them), three.js's seeded
  Math.random for z and the grain, the 7500 x 7500 displaced plane,
  generateTexture's shading, 4x bilinear scale and grain into a 1024 x 1024
  DataTexture (sRGB, mipmapped, flipY as the canvas), FogExp2 and a
  MeshBasicMaterial; z, the first heights and the sum of the map match
  three.js's under node exactly, and the 1 s frame matches three.js's
  screenshot. The heightmap and texture take ~0.4-0.5 s interpreted, so
  they are made over the first 16-21 frames at ~20 ms a frame (`clock()`),
  then the terrain appears. FirstPersonControls (movementSpeed 150,
  lookSpeed 0.2) take over at the first press or key (FocusData child,
  the focus listener as GamesFps); until then the camera glides on a wide
  circle 120 above the ground ahead. `--arg noise=simplex` makes the
  heightmap of SimplexNoise.noise3d, `autoplay=0`, `fog=0`,
  `terrainTrace=1`.
- **Example** `InstancingScatter` (artboard ids 0:5200-0:5211, script
  0:5290, card 36): MeshSurfaceSampler over the non-indexed torus knot
  (10, 3, 100, 16), 2000 flowers as a stem and a blossom InstancedMesh
  sharing matrices, blossoms coloured from three.js's palette, three.js's
  ease-out-cubic scale curve, ages += 0.005 a frame, resampling, the
  swaying scene, the point and ambient lights. **Flower.glb is not
  shipped**: a procedural stand-in (a stem with a leaf; five petals and a
  heart) takes its place. A tap switches random / weighted (uv) and
  resamples (three.js's GUI); `--arg count`, `distribution=weighted`,
  `surface=box` (three.js's commented-out box). No `setUsage`
  (DynamicDrawUsage): instance buffers re-upload on `needsUpdate` anyway.
- **Cost.** `--bench=300` interpreted at 800 x 600: InstancingScatter
  advance p50 2.6 ms (2000 instances updated and two bounding spheres a
  frame), render p50 0.14 ms; GeometryTerrain (after its generation)
  advance p50 0.02 ms, render p50 0.31 ms.
- **Release.** No new shader: GLSL counts unchanged (`release_build.sh
  --override`: the engine 132, the gallery 285, 0 failing);
  `validate_manifest.py --all` passes (GeometryTerrain: 3 pipelines, 6
  layouts, 3 shaders; InstancingScatter: 1, 5, 2). Every other
  example's screenshots match a capture of the base commit
  (`compare_shots.py`) but the Gallery's (its two cards and "36 LIVE
  DEMOS"), Editor's ViewHelper sprite (12 pixels by one level, the
  session order as in M21c) and Effects at 3 s, which differs between two
  captures of one build too (random noise).
- **Publish.** Production library v14 (with M22b and M22c). Until then
  the examples imported addons the published library (v13) lacked and
  built only with the override.
#### M22b, ray-marched volumes (done)

three.js's `webgl_volume_cloud` and `webgl_volume_perlin`: a 128^3
`Data3DTexture` of ImprovedNoise ray-marched in a unit box drawn from its
back faces by a ShaderMaterial. Examples only: the engine already had what
they need (Data3DTexture as `texture_3d<f32>`, RedFormat UnsignedByte as a
filterable r8unorm with LinearFilter, `side: BackSide` and `transparent`
on ShaderMaterials, per-frame uniforms, CanvasTexture).

As built:

- **Engine.** No change. `texture.unpackAlignment` is not a field (Rive
  uploads are tightly packed); the examples keep three.js's line as a
  comment, and DEVIATIONS.md says so.
- **Deviations** (docs/DEVIATIONS.md, "Ray-marched volumes"): the volume
  is made over the first frames; WGSL has no `inverse()` (the shaders
  invert the affine model matrix to bring `cameraPos` into the box);
  marching samples use `textureSampleLevel` (WGSL refuses `textureSample`
  in the data-dependent loop); the jitter seed's `gl_FragCoord` y runs
  down; the cloud writes premultiplied colour (three.js's SRC_ALPHA
  blending done in the shader); perlin's `bool refine` is an f32; lil-gui
  becomes inputs, `--arg`s and a tap.
- **Example** `VolumeCloud` (artboard ids 0:5400-0:5413, script 0:5440,
  card 39): three.js's camera (60, 0.1-100, at (0, 0, 1.5)),
  OrbitControls, the sky sphere (radius 10, BackSide MeshBasicMaterial)
  mapped with the 1 x 32 gradient drawn on a Rive Canvas with a linear
  Gradient into a CanvasTexture (sRGB), the noise (`(128 + 128 *
  noise(x * 0.05 / 1.5, y * 0.05, z * 0.05 / 1.5)) * d * d`, d the
  falloff from the centre), `examples/volume_cloud/cloud.wgsl` (hitBox,
  wang_hash jitter on `frame`, smoothstep threshold / range, opacity,
  `shading`, front-to-back compositing to 0.95, linearToSRGB) with
  three.js's uniforms and values (base 0x798aa0, threshold 0.25, opacity
  0.25, range 0.1, steps 100), rotation.y = -ms / 7500. Inputs and `--arg
  threshold`, `opacity`, `range`, `steps`; a tap cycles the threshold
  (0.25, 0.35, 0.45, 0.15); `cloudTrace=1` logs the generation.
- **Example** `VolumePerlin` (artboard ids 0:5450-0:5463, script 0:5490,
  card 40): camera at (0, 0, 2), OrbitControls (autoRotate, speed 1,
  until the first press: the autoplay), the noise (`noise(v * 6.5) * 128
  + 128`), `examples/volume_perlin/perlin.wgsl` (hitBox, the first sample
  over `threshold`, 4 bisection steps with `refine`, the gradient normal
  with the face normals at the box's walls, colour `normal * 0.5 + p *
  1.5 + 0.25`), threshold 0.6, steps 200, refine on. Inputs and `--arg
  threshold`, `steps`, `refine=0`, `autoplay=0`; a tap cycles the
  threshold (0.6, 0.5, 0.4, 0.7); `perlinTrace=1`.
- **Generation.** Each volume is 2M ImprovedNoise calls: 0.44-0.51 s
  interpreted (22-26 frames at ~20 ms of work a frame, `clock()`),
  uploaded every 16 slices so the volume builds up, then once complete.
  The bytes sum as three.js's loops do in float64 (cloud 77388779, perlin
  268633924; the centre voxels 161 and 75).
- **Cost.** `--bench=300` interpreted at 800 x 600, after the
  generation: VolumeCloud advance p50 0.02 ms, render p50 0.88 ms (the
  sky and the transparent box); VolumePerlin advance p50 0.02 ms, render
  p50 0.36 ms. The march is GPU work: the cloud's 100 steps a pixel take 3
  samples each, the perlin's 200 one each (and 10 more at the surface).
- **Release.** Two new example shaders (four GLSL stages): on its own
  branch the gallery's release with the override had 289 GLSL shaders, the
  engine 132, 0 failing; with M22c merged, 293 with the override, 159
  once published (the engine's 134 and the examples' 25); `validate_manifest.py --all`
  passes (VolumeCloud: 4 pipelines, 9 layouts, 4 shaders; VolumePerlin:
  1, 8, 3). No engine change, so other examples' pixels are unchanged
  (no before / after capture). Tests: 600 in each package, all pass.
- **Publish.** Production library v14. Until then, as M22a's, the
  examples imported ImprovedNoise, which v13 lacked, and built only with
  the override.

#### M22c, volume rendering of NRRD data (done)

three.js's `examples/jsm/loaders/NRRDLoader.js`, `misc/Volume.js`,
`misc/VolumeSlice.js` and `shaders/VolumeShader.js` (VolumeRenderShader1),
for its webgl_texture3d (a CT volume ray-cast in a 3D texture) and
webgl_loader_nrrd (slices through a scan).

- **Addons** `three/addons/loaders/NRRDLoader.as` (header parsing, raw /
  gzip / text encodings, three.js's types, the space directions and the
  IJK-to-RAS matrix, `setSegmentation`, a `load(name)` / `parse` /
  `loadAsync` / `parseAsync` loader with the decode in a Rive job),
  `three/addons/misc/Volume.as` (`getData`, `access`, `reverseAccess`,
  `map`, `extractPerpendicularPlane`, `extractSlice`, `repaintAllSlices`,
  `computeMinMax`, the thresholds and window), `three/addons/misc/VolumeSlice.as`
  (the slice mesh, `repaint`, `updateGeometry`) and
  `three/addons/shaders/VolumeShader.as` over a WGSL ray-caster (MIP and
  ISO, `u_clim`, `u_renderthreshold`, the colormap, the ISO lighting),
  exported from `Addons.as`.
- **Platform.** A filterable volume texture (WebGPU filters 32-bit floats
  only with an optional feature); a slice's texels in a DataTexture in
  place of canvases; big files decoded off the main lane.
- **Tests** of the header and data parsing for each encoding, type and
  byte order, the matrices and ranges, Volume's access and planes, a
  slice's repaint, the shader's uniforms; renders are checked in the
  examples.
- **Examples** `MaterialsTexture3d` (webgl_texture3d) and `LoaderNrrd`
  (webgl_loader_nrrd).

As built:

- **Engine.** `NRRDLoader` (`NRRDHeader`, `NRRDDecoded`, the `decodeNRRD`
  job, `parseNRRDHeader`, `parseNRRDData`, `buildNRRDVolume`), `Volume`
  (`VolumePlane`, the typed array helpers `volumeValue`, `volumeMinMax`
  ...), `VolumeSlice`, `VolumeRenderShader1` (a `ShaderDefinition` over
  `three/shaders/misc/volume.wgsl`); `libs/fflate` gains `gunzipSync`
  (and `decompressSync` reads gzip). From three.js dev, so the ray-caster
  builds per-fragment rays for orthographic and perspective cameras.
- **Deviations** (docs/DEVIATIONS.md, "Volumes"): `parse` returns null
  with `error` where three.js throws; big-endian data byte-swapped
  (three.js reads every file little-endian); the typed header; `data` an
  `ArrayBufferView` read through `getData` / `getValue`; Matrix4 matrices;
  `VolumePlane` with a `sliceAccess` method in place of the closure; no
  `map` context; VolumeSlice's DataTexture in place of its two canvases;
  `u_renderstyle` a number, placeholder textures for null; the camera
  from the frame block and the model's inverse from the normal matrix;
  zero ray components nudged; three.js's ISO lighting kept as it is (only
  the diffuse term, its locals shadowing the others); the volume texture
  r16float.
- **Shader.** `volume.wgsl`'s uniform struct has a `pad` before `u_clim`
  so HLSL's packing puts it at byte 24 as WGSL's alignment does (without
  it the HLSL bake fails).
- **Tests.** `tests/volume_test.as` (11 cases: raw uchar with spacings,
  gzip float in left-posterior-superior space, gzip big-endian short,
  raw ushort with permuted axes in left-anterior-superior space, ascii
  double, errors and header quirks, the job path and segmentation,
  gunzip; Volume's constructor, access, reverseAccess, map and min / max;
  z, x and y planes of a scaled volume; a slice's mesh, texture and
  repaint under a window and thresholds, outside the data; the shader's
  uniforms, defaults and layout) on six NRRDs written by
  `tools/make_nrrd_samples.py` (fixtures, `tools/sample_paths.py`); 600
  in all pass.
- **Example.** `MaterialsTexture3d` (artboard ids 0:5300-0:5311, script
  0:5390, assets 0:5391-0:5393, card 37): three.js's stent
  (`examples/materials_texture3d/stent.nrrd`, 128 x 128 x 256 floats, 881
  KB of gzip, as three.js ships it) and its `cm_viridis` / `cm_gray`
  colormaps, the orthographic camera (frustum height 512) at (-64, -64,
  128), z up, OrbitControls (zoom 0.5 to 4, no pan). The file decodes in
  NRRDLoader's job (about 0.6 s interpreted), then a second job converts
  the 4M floats to half floats (0.1 s) for an r16float Data3DTexture; the
  volume shows about 0.7 s after the start. The camera turns slowly until
  the first press; a tap cycles ISO viridis, MIP viridis, ISO gray, MIP
  gray; `--arg renderstyle`, `colormap`, `isothreshold`, `clim1`,
  `clim2`, `angle`, `autoRotate`. Screenshots: the stent, the vessels and
  the spine as three.js's (ISO purple surfaces with the stent's mesh in
  green and yellow; MIP the bright stent over the bones).
- **Example.** `LoaderNrrd` (artboard ids 0:5320-0:5331, script 0:5394,
  asset 0:5395, card 38): three.js's I.nrrd **at half resolution**
  (`examples/loader_nrrd/head.nrrd`, 128 x 128 x 56 shorts, 0.9 MB in
  place of 7.1 MB, the same size and place in space; written from the
  original by `packages/gallery/tools/make_nrrd_head.py`), the three
  slices at three.js's indices, a BoxHelper placed by the volume's
  matrix, TrackballControls. **No VTK mesh** (three.js loads one beside
  the slices; VTKLoader is not ported). Until the first press the slices
  sweep through the scan in turn and the camera turns; a tap cycles
  windows (the full range, soft tissue, bone); `--arg indexX`, `indexY`,
  `indexZ`, `lowerThreshold`, `upperThreshold`, `windowLow`,
  `windowHigh`, `sweep`. Screenshots: the axial slice of the pelvis face
  on inside the yellow box, as three.js's.
- **Cost.** `--bench` counts frames, not time, so the volumes load only
  in long runs (`--bench=40000`, interpreted, 800 x 600):
  MaterialsTexture3d advance p50 0.019 ms, render p50 0.22 ms (the
  ray-cast is GPU time); the load's frames peak at 11 ms (advance) and 13
  ms (render: the 8 MB upload). LoaderNrrd (`--bench=20000`): advance p50
  0.25 ms while the slices sweep (a repaint a frame), 0.02 ms without;
  render p50 0.17 ms.
- **Release.** GLSL: the engine 134 shaders (132 before: the volume
  shader's two stages), the gallery with the override 289 (155 once
  published and the carried copy gone: the engine's 134 and the
  examples' 21), 0 failing; `validate_manifest.py --all` passes
  (MaterialsTexture3d: 3 pipelines, 9 layouts, 4 shaders; LoaderNrrd: 2
  pipelines, 5 layouts, 2 shaders). No
  renderer, material or texture code changed, so the other examples'
  pixels are not affected (not recaptured).
- **Publish.** Production library v14. Until then the examples built
  only with the override and the gallery carried the volume shader under
  its engine asset name (`packages/gallery/three/shaders/misc/volume.wgsl`);
  the copy was deleted once the gallery imported v14, whose release has
  159 GLSL shaders (the engine's 134 and the examples' 25), 0 failing.
- **A web fix (after v14).** On the published page MaterialsTexture3d
  stayed black in its default view (ISO, viridis) and in MIP viridis, and
  rendered in gray: whichever colormap was used in the volume's first
  frame had an empty mip chain on the web (threaded WebGL2), and the cache
  kept it, its source never changing; native runtimes and headless
  captures were fine. Not the PNG (an RGBA viridis did the same), the
  upload order in that frame, nor the mip pipeline being new (created at
  the first render, no change). The runtime enables
  KHR_parallel_shader_compile: the frames in which the volume's heavy
  pipeline still compiles lose their GPU work, for a varying number of
  frames, and Rive's API has no fence, readback or readiness flag to tell.
  `GPUTextures.view` now builds a mip chain again from the same source 1,
  2, 4 ... 256 frames after the previous build (`mipChainAction`,
  `MIP_CONFIRMS` = 9 rebuilds over about 8 s at 60 Hz, tested in
  `tests/texture_test.as`), then keeps it: one-time work for an image, none
  for textures rebuilt every frame. A single rebuild on the next frame
  (published as v15) fixed it in some runs only. Checked on the web runtime
  with the page's `file.riv` replaced by a local release build (Playwright,
  Chromium on the GPU): the default view renders in every run.

## Deviations from three.js

Every difference is listed in [docs/DEVIATIONS.md](docs/DEVIATIONS.md),
kept current with the code; agents porting three.js sources read it first
(see [AGENTS.md](AGENTS.md)).
