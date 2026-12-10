# Working on ThreeAS

ThreeAS is three.js ported to Rive: AnimaScript (`.as`) scripts that render
with Rive's `GPUCanvas` and WGSL shaders. Read these before changing code:

- [docs/DEVIATIONS.md](docs/DEVIATIONS.md): every difference from three.js.
  **Read it before porting anything from three.js sources**, and update it
  in the same change when you add, remove or alter a deviation.
- [PLAN.md](PLAN.md): milestones and what is in scope now.
- [README.md](README.md): the two projects and how they fit.
- `rive docs animascript/protocols`, `rive docs gpu`,
  `rive docs animascript/api/<module>`, `rive docs project/rive-yaml`
  (Libraries): the language and the Rive APIs.

## Two projects

The repository root is not a Rive project. Each package is one, with its
own `rive.yaml`, and every `rive` command runs in (or names) a package:

- **`packages/threeas/`**: the engine, published as the Rive library
  `threeas` (production, the default: file 2738936, library 5221, in
  project 2062040 "Rive Public Libraries", workspace "Rive" 40887; UAT:
  file 38630, library 761, in project 44599; see
  `packages/threeas/bindings/` and `tools/publish.sh`).
  `three/` is the library, `tests/` its suites and `tests/fixtures/` the
  blobs they read by file stem. No example or gallery content here.
- **`packages/gallery/`**: the gallery page (`gallery/`) and the examples
  (`examples/<name>/`: `<name>.as`, `<name>.rml` with its artboards, and
  the assets only it uses; `examples/shared/` for what several use). Bound
  to the production file 2754626 (in project 2062040, next to the library:
  the only project that may import it, Library Sharing being off) and the
  `threeas` web page (https://threeas-7ak11s.rive.to, workspace 40887).

The gallery imports the engine as a library, through `threeas.rml` (the
`LibraryAsset`), `rive.yaml`'s `libraries:` and `.libraries/` (the
downloaded snapshot of that version; git-ignored, so after a clone run
`rive library update packages/gallery`: on the newest version it
only downloads, otherwise it also moves the import, so review the diff).
Modules are named `lib:threeas/` plus their path in the library:

```as
import * as THREE from "lib:threeas/three/Three";
import { OrbitControls } from "lib:threeas/three/addons/controls/OrbitControls";
```

Inside the engine, modules import each other by relative path, and the
renderer finds its shaders by asset name (`three/shaders/three` ...), from
the gallery as well. `override: ../threeas` under the library in the
gallery's `rive.yaml` builds the gallery against the engine sources, so an
engine edit shows in the gallery without publishing:

- It is honoured only while `packages/threeas/rive.yaml` pushes to the
  library's file (2738936, the production binding). Keep that binding
  committed; `tools/publish.sh` swaps in UAT's for a UAT publish.
- The build says `library override ../threeas provides none of the N
  components`: that line counts markup components; the override's scripts
  and shaders are used all the same.
- Local engine scripts are all compiled, new ones included. A **new
  engine shader** (a new `.wgsl` under `three/`) does not reach the
  gallery until the library is republished and the gallery updated (baked
  variants are the gallery's own files, so they do). Nor does an **edit
  to an existing one**: the snapshot's asset of the same name in
  `.libraries/` wins, so the gallery runs the edited scripts on the
  published `three.wgsl` (a new entry point the scripts ask for resolves
  to nothing and the draw vanishes, silently). To preview a three.wgsl
  change in the gallery, copy it over
  `.libraries/threeas@*/three_shaders_three.wgsl` for the run and
  `git checkout` it after. Until then, an
  example that needs it can carry a copy under the engine's asset name
  (`packages/gallery/three/shaders/...`; M16's addon shaders were
  carried that way until library v6, M19's `misc/gpu_computation.wgsl`
  until v13, M21's SSR shaders until production v12, M21c's SSRNode shaders
  until production v13), deleted once the library has it.
- Likewise an example importing an engine module the published library
  lacks only builds with the override: `tools/release_build.sh` without
  `--override` (and tools/publish.sh's pre-publish release build) fails
  on it until the engine is republished.
- `rive library update` keeps the previous version's `LibraryAsset` in
  `threeas.rml` when the new version dropped a script (M18 removed
  `BakedShaders`): the gallery then needs the old snapshot, ships the
  engine's shaders twice and runs the suites twice. Delete that block and
  the old `.libraries/threeas@<asset>/`; tools/publish.sh stops on it.
- The gallery's `rive . --test` runs the engine's suites too (the override
  brings them), without `tests/fixtures/`: a suite skips a fixture it
  cannot find, and `tests/fixtures_test.as` checks, in packages/threeas,
  that every fixture in `tests/fixtures/fixtures.txt` is there.
- A release build with the override carries the library's shaders twice;
  `tools/release_build.sh` builds the gallery without it, as it ships.

## Rules

- **Keep three.js names and signatures.** Port from three.js's source
  (`src/` layout is mirrored under `packages/threeas/three/`), keeping
  method names, argument order, defaults and constants. Where AnimaScript
  forces a change (no unions, overloads, closures or `undefined`), use the
  patterns already in the code: generic methods for "number or object"
  arguments, typed `*Parameters` classes for parameter objects, `T?` +
  `null`.
- **Prefer an existing Rive API to new code**: `Mat4` (projection, multiply,
  invert), `Image`/`Canvas` for textures, `context.image/blob/shader` for
  assets, `advance` for time, Rive pointer events for input.
- **Rive-only features go in `three/rive/`** (e.g. `ArtboardTexture`,
  `ThreeLayout`); ports of three.js addons (`examples/jsm/...`) go in
  `three/addons/` with three.js's folder names, and are not re-exported from
  `Three.as` (import them by path, as three.js's `three/addons/...`).
- **Export every public class from `three/Three.as`.**
- Engine files under `three/` declare no protocol classes (no `Layout`,
  `Node` ...), so they never become script assets of their own.
- A script's name in the library is its file stem, and its module path its
  folder plus stem: keep stems unique across `three/` and `tests/` (a test
  suite's stem ends in `_test`; those are not published).
- WGSL lives in `three/shaders/`; its uniform layouts are mirrored by hand in
  `three/renderers/gpu/Layout.as` (keep both in sync). After editing
  `three.wgsl`, run `python3 tools/make_shader_chunks.py` (from the root):
  it regenerates the ShaderChunk library (`three/shaders/lib/three_chunks.wgsl`),
  the gallery's `examples/custom_shader/lit.wgsl` and
  `three/renderers/gpu/ShaderSourceHash.as` (baked variants are named from
  that hash, so those of an older three.wgsl are then never found). Read
  fragment features through the `v_*` functions between
  `// @variant-begin` and `// @variant-end` (tools/threeas_bake.sh replaces
  them with constants), and keep `GPURenderer.programKey` in step with them
  (and the tool's `variant_block`, which parses the key).
- Baked shader variants belong to the project that draws, never the engine:
  `tools/threeas_bake.sh <project>` writes `<project>/threeas_baked/`
  (`v_<h>.wgsl`, h the FNV-1a hash of `THREE_WGSL_HASH|<programKey>`,
  `gpu/ShaderVariants.as`). Its hash and `tests/shader_variants_test.as`
  share test vectors (`tools/threeas_bake.sh --self-test`): change both or
  neither. The engine ships no variants and no registry.
- No WGSL identifier named `gl` or starting with `gl_` (WebGL2 reserves them).
- No WGSL `sampler_comparison` (`textureSampleCompare*`): naga makes it a
  GLSL shadow sampler (`sampler2DArrayShadow` ...), and Rive's web runtime
  (threaded WebGL2), after linking such a program, queries each of its
  sampler uniforms with `glGetUniformiv` while no program is bound:
  WebGL2's `getUniform` throws ("parameter 2 is not of type
  'WebGLUniformLocation'"), the render worker dies and the whole page is
  blank. Read depth with `textureLoad` and compare in the shader (as
  three.wgsl's `shadow_compare` does, filtering as a linear comparison
  sampler would); plain depth reads (`textureLoad`, or `textureSampleLevel`
  with a plain sampler) are fine. `tools/check_glsl.py` fails on any GLSL
  shadow sampler, `tools/validate_manifest.py` on any `sampler_comparison`.
- No WGSL `@builtin(instance_index)` (nor anything else the GL translator
  emulates with a plain uniform), as a precaution: naga emits `uniform
  uint naga_vs_first_instance;` for it, which was blamed for the crash
  above, but the program that showed it also had a comparison sampler; it
  is not confirmed to crash on its own. Feed a per-instance vertex
  attribute instead (as three.wgsl's `vs_morph_instanced` does).
  `tools/check_glsl.py` fails on any plain uniform in the GLSL.
- Write `T?`, never `T | null` (a union is a compile error in parameters).
- Renderer state for an object, material, geometry, texture, skeleton or
  render target lives on it (`_gpu`, a `core/RendererData` per renderer
  index; `renderers/gpu/Disposal.as`), as three.js's WeakMaps: no renderer
  `Map` keyed by their ids, which would keep dropped objects' GPU handles.
  Free it at once from their "dispose" event (a listener queued for the
  next render); only pooled indices (uniform arena slots) are swept.

- A new example is a folder `packages/gallery/examples/<name>/` with
  `<name>.as` and `<name>.rml` (its artboard with `isComponent="true"`, so
  the gallery can nest it, and its `ScriptAsset`; ids unique across the
  gallery), plus a line in `gallery/make_gallery.py`'s `EXAMPLES`; then run
  `python3 gallery/make_gallery.py --thumbs` in packages/gallery. Its
  assets go in its folder, or `examples/shared/` when several examples use
  them. Shader assets are named by path: `examples/<name>/<shader>`.
- A new test fixture goes in `packages/threeas/tests/fixtures/` and its
  stem in `fixtures.txt`; a generated one gets a line in
  `tools/sample_paths.py` (with the gallery folders that need a copy).

## Commands

```bash
cd packages/threeas
rive . --verify                                  # compile the engine and its tests
rive . --test                                    # tests/*.as, headless

cd packages/gallery
rive . --verify                                  # compile scripts, RML, shaders (engine via the override)
rive . --screenshot=build/s.png --advance=1s     # render the main artboard (Gallery)
rive . --artboard=HelloCube --screenshot=build/h.png --advance=1s
rive .                                           # live preview window
```

From the repository root:

```bash
tools/bench.sh                     # CI: verify and test both packages, bake tool self-test
                                   # and freshness, release GLSL checks, Benchmark interp +
                                   # AOT against tools/bench_baseline.txt (--bake-e2e: also
                                   # tools/bake_e2e.sh)
tools/bench.sh --update            # refresh the baseline after an intended change
rive packages/gallery --artboard=Benchmark --bench=300 --arg profile=1   # per-stage render times
tools/screenshots.sh build/shots/before                   # every example, twice
python3 tools/compare_shots.py build/shots/before build/shots/after
tools/threeas_bake.sh packages/gallery --engine=packages/threeas   # optional "optimized"
                                   # mode: bake the gallery's shader variants (any project:
                                   # tools/threeas_bake.sh <dir>; README.md)
tools/threeas_bake.sh packages/gallery --clean   # back to the uber-shader (the default)
tools/bake_e2e.sh                  # the bake tool end to end on tools/bake_fixture/, a
                                   # project outside the repository (3 minutes)
python3 tools/validate_manifest.py --all   # every example's --gpu-manifest checked against
                                           # WebGPU rules and the web limits (no GPU)
python3 tools/check_audio.py       # audio: --render-audio the gallery's AudioCheck scenarios
                                   # and measure panning, distance, cones, loops, fades
python3 tools/make_audio_samples.py        # regenerate the Audio example's sounds
tools/release_build.sh build/release       # release .rivs of the engine and the gallery
python3 tools/check_glsl.py build/release/gallery/three_as.riv
tools/publish.sh                   # publish the engine library and the gallery (below)
```

Rive's own WebGPU validator (`tools/webgpu_validate`, named by `rive --help`
for `--gpu-manifest`) does not ship with the CLI; validate_manifest.py checks
the descriptors (see its docstring for what it cannot see). Run it after
changing bindings, layouts, vertex layouts or shaders, and before
publishing.

Optimizations must not change pixels: capture `tools/screenshots.sh` before
and after and compare (the uber-shader path is pixel-identical across M14;
baked variants differ at a few edge pixels, see docs/DEVIATIONS.md). The
same capture order matters: a session's first artboards can differ by a
level or two at 1 s. To compare a bake with the uber-shader, capture with
`--arg threeUberShader=1` and without, and pass `--tolerance=2
--max-differing=1` to compare_shots.py. The repository commits the gallery
unbaked; a committed bake is checked by `tools/threeas_bake.sh
packages/gallery --engine=packages/threeas --check` (tools/bench.sh and
tools/publish.sh run it; it passes when nothing is baked).

`--verify` does not compile the GL backend's GLSL either. Before publishing
after a shader change, build release `.riv`s (`tools/release_build.sh
build/release`) and run `python3 tools/check_glsl.py` on both (needs
glslangValidator; tools/publish.sh does): WebGL2 rejects what the native
backends accept, e.g. a WGSL local named `gl` (escaped to the reserved
`gl_1`), and it fails on GLSL shadow samplers (a WGSL `sampler_comparison`,
see Rules), which compile but crash the web runtime, and on naga's
emulation uniforms (`naga_vs_first_instance`, a precaution). The gallery's
release has 159 GLSL shaders (the engine's 134 and the examples' 25).

## Publishing

`tools/publish.sh` publishes the engine library, then the gallery:

```bash
tools/publish.sh --dry-run                 # print the steps
tools/publish.sh                           # engine to production, then the gallery
tools/publish.sh --env=uat                 # engine to UAT only
tools/publish.sh --env=both --description="v1.2"   # both, then the gallery
tools/publish.sh --no-gallery              # the engine only
```

In order: verify and test both packages; release builds and
`check_glsl.py` on both; for each environment, swap
`packages/threeas/bindings/<env>.yaml` into the engine's `rive.yaml`
(`rive.yaml` has one `push:` binding), create the library file on a first
publish (`rive push --project=<id>`, its fileId saved to the bindings
file), and run `rive library publish` (a second time when the first run
only pushed); put the production binding back; then, unless the run is
UAT only, in packages/gallery `rive library update`, verify, a release
build and `check_glsl.py`, `rive push` (file 2754626) and `--publish=web`
to workspace 40887 (from a copy without the override). Commit what it
changed: `packages/gallery/{threeas.rml,rive.yaml}` (`.libraries/` is
ignored), any `.rml` ids the push wrote and, if a fileId changes,
`packages/threeas/bindings/<env>.yaml`. The gallery always imports the
production library; the UAT page (https://threeas-inksqd.uat.rive.to,
gallery file 38626) is no longer updated.

## Notes

`--verify` does not look at pixels: after a rendering change, take a
screenshot and look at it. Captures run the native runtime, not the web's
(threaded WebGL2): to see the web, load the published page in Chromium
with Playwright (headless, `--use-angle=metal`) and swap its `file.riv`
for a local `tools/release_build.sh` build (`page.route`), so nothing is
published. The web runtime compiles shaders in parallel and loses the
GPU work of the frames in which a new pipeline still compiles: a mip
chain built then stayed empty (M22c's colormap, PLAN.md), so chains are
now rebuilt 1, 2, 4 ... 256 frames later; other GPU work done once and
cached may need the same. Interaction can be scripted headless:
`--pointer=click@x,y`, `--pointer='drag@x1,y1>x2,y2:steps'` (quote it: `>`
is a shell redirect), `--pointer=wheel@x,y:dx,dy`, `--touch=down:1@x,y`
(multi-touch), and `--probe=x,y` prints a pixel. Headless runs advance
without drawing, so world matrices can be stale between frames.

Rive GPU limits that shape the renderer: bindings 0-7 in each bind group
(textures, samplers and buffers together), 4 bind groups, 8 vertex
buffers a pipeline (`context.features()` has the rest). Texture uploads
of block-compressed data: `bytesPerRow` is a row of blocks, but the data
must be at least `bytesPerRow x texel rows` long (pad it).

Gotchas: integer `/` truncates and `<f64>(a / b)` divides as floats (see
DEVIATIONS.md); `Array.splice` cannot insert; arrays are invariant; Rive
paints the first-declared shape on top; `Layout` already has an `update()`
hook; generic code is only type-checked once instantiated, so test it.
Keys need a focused `FocusData`: the `rive` player focuses the first one
it finds, no other host does, so an example taking keys focuses its
ScriptedLayout itself (a `FocusActionTarget` in its entry state, and on a
pointer-up listener; see `examples/games_fps/games_fps.rml`). Test keys
on it nested in another artboard, where the player's focus does not reach.
A `Raycaster` tests layers: an object on another layer needs
`raycaster.layers.enable(n)` to be hit.
`context.viewModel()` on an artboard with no view model stops the script
silently (nothing renders): go through `context.dataContext()`. A
script's `init` and each `advance`/`draw` have a time budget (about
200 ms headless): spread heavy setup over frames. `context.blob(name)`
returns a `BlobAsset` (Rive CLI 1.10): `toArrayBuffer()` copies its bytes.
Test blobs (`this.blob(name)` in a suite) are found by file stem.
`gallery/make_gallery.py`, `tools/make_effects_ui.py` and
`tools/make_rive_driven_ui.py` regenerate markup without the ids the
editor added when the file was published; review the diff before
committing their output.

## Layout

```
packages/threeas/   the engine (Rive library project; see PLAN.md for the module list)
  three/            the library
  tests/            rive --test suites; fixtures/ they read
  bindings/         push bindings per environment (tools/publish.sh)
  tools/            make_ltc_tables.py
packages/gallery/   the gallery (Rive project, imports the engine library)
  gallery/          the landing page and its generator
  examples/<name>/  one example each; shared/ for common content
  tools/            make_effects_ui.py, make_rive_driven_ui.py
  threeas.rml, .libraries/   the library import (.libraries/ git-ignored)
tools/              cross-package scripts (publish, bench, screenshots, shaders, samples)
docs/               DEVIATIONS.md, PERFORMANCE.md
```
