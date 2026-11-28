# RedPill3 — Test Suite & Rendering Contracts

> How to run the test suite, and the rendering/state contracts the tests pin.

## Overview

The saver renders with **Metal** (`MTKView` + a manual render encoder in
`MetalRenderEngine`); the legacy OpenGL 1.x path was migrated out and
deleted on 2026-12-15. GLKit stays linked for matrix math only.

The suite validates the current pipeline. Two things make the Metal output
trustworthy without a GPU reference to compare against:

- **`MetalAbstraction`** (`MetalStripState` / `MetalRenderState` /
  `MetalRenderEngine`'s draw plan) is an API-agnostic model of the strip and
  the render state. It was audited against `MatrixStrip` and the GL
  pipeline, and the divergences it used to have are closed. It is kept
  permanently as the documented equivalence anchor — see
  **MetalAbstraction fidelity** below.
- **GPU goldens.** `MetalRenderEngineTests` runs offscreen probes that assert
  actual rendered pixels for modulate, alpha test, blend, fog and trails, so
  the shader's behavior is pinned, not just its inputs.

## Test File Index

Run order is the order of `main.m`'s class list (single-threaded; a fresh
test-case instance per test; `setUp`/`tearDown` around every test; a throwing
assertion fails that test only and `tearDown` always runs):

| #   | File                       | What it tests                                                                                                                                                                                                                                                                                                                      |
| --- | -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | `MatrixMacrosTests.*`      | All constants, macros, derived values                                                                                                                                                                                                                                                                                              |
| 2   | `GLUtilsTests.*`           | `LogError` per-call-site rate limiting (budget + site isolation) — stderr capture                                                                                                                                                                                                                                                  |
| 3   | `MatrixPrefsWindowTests.*` | Preferences window: nib-loaded outlets, reset/cancel/about/ok/spoonclick                                                                                                                                                                                                                                                           |
| 4   | `MatrixViewTests.*`        | Parameter mapping, coordinate math, screen assignment, pinned constants                                                                                                                                                                                                                                                            |
| 5   | `MatrixTextureTests.*`     | PNG loading, decode, memory safety                                                                                                                                                                                                                                                                                                 |
| 6   | `MatrixStripTests.*`       | **Core:** strip state machine, vertex/color/texture generation, lifecycle                                                                                                                                                                                                                                                          |
| 7   | `MetalAbstractionTests.*`  | Abstraction models (quad/strip/render-state) and the equivalence anchors                                                                                                                                                                                                                                                           |
| 8   | `MetalRenderEngineTests.*` | Metal engine: draw-plan goldens, buffer-packing memcmp, persistent MVP verbatim upload, 7 offscreen GPU probes (modulate / alpha test / blend / fog / trails)                                                                                                                                                                      |
| 9   | `MetalGlyphTextureTests.*` | Glyph atlas: dimensions/format, exact byte-compare readback, alpha == source intensity, `rowBytes == 768` tight-rows pin, R==G==B atlas pin, reload/unload lifecycle, failure paths, nil-device safety                                                                                                                             |
| 10  | `MatrixMetalViewTests.*`   | Metal host view: config pins (paused / `enableSetNeedsDisplay` / BGRA8Unorm / real frame), `drawRect:` NO-OP (structural + behavioral), zero-size and nil-device safety, headless full render path (drawable → descriptor → encode via the `lastMvpBuffer` seam), frame/resize, ~1 s runloop quiet probe, layer-configuration sync |

`RedPillTests.{h,m}` (an earlier "master suite") was deleted 2026-12-08: it
was compiled by nothing — not `run_tests.sh`, not `project.pbxproj`, not
`main.m` — and its only test was `XCTAssertTrue(YES)`.

## Running the Tests

The project has exactly one target (the `.saver` bundle) — **no XCTest
target, no test scheme**. `Command-U` and `xcodebuild test` cannot run these
tests. The suite is a standalone runner:

```bash
./run_tests.sh
```

It compiles the sources + test files with the project's clang/SDK
(`-fobjc-arc -fmodules -Wall`, universal arm64 + x86_64), links against
Foundation/AppKit/ScreenSaver/Metal/MetalKit/GLKit/Accelerate/Cocoa, and runs
`./RedPillTests` **from the repo directory** — the `Glyphs.png` and
`Matrix.nib` lookups resolve via `[NSBundle mainBundle]` only from there.
Exit code: 0 = all passed, 1 = failures (each failure is printed with class,
method, and reason).

Assertion style: the local `XCTest/XCTest.h` stub shadows the framework and
**throws** on every failed assertion, so a failing test can never fall
through into a crash; silent skips are not acceptable anywhere in the suite
(resource-dependent tests `XCTFail` when the resource is missing).

### Expected behavior

All tests pass: **174/174** (verified 2026-12-30). A single failure indicates
the rendering pipeline or the strip state machine has diverged, or a
regression was introduced.

## MetalAbstraction fidelity

`MetalStripState` / `MetalRenderState` are a reference model of `MatrixStrip`
and the render state. Every divergence found during the migration was fixed;
what is left is deliberate and documented:

- **Texture `ty`** — `collectQuadsFromStrip` matches
  `MatrixStrip.computeTextureVertices` (`iy = 224 - 32*((g*32)/256) + 1`),
  including the `+ 1`.
- **Aging** fires on `_framecounter++ == N`, exactly like `MatrixStrip`
  (not `++counter >= N`).
- **Cursor life state** — `advanceFrame` stores a `cursorState` re-picked by
  `randomizeCursorState:` (safeRandom-guarded), and the cursor glyph is
  re-rolled inside the aging cycle, like `MatrixStrip`. The drawing-flip on
  the `cursorChangeProbability` roll does NOT happen in either path;
  draw → erase happens only at the bottom/off-screen check.
- **Per-cell color** — `computeColorVertices` mirrors `MatrixStrip`: cycling
  from `startColor` with whitening above 0.7, the `startColor` fall
  (`−colorFallSpeed`, wrap < 0.2 → 1.0), and the cursor glow pass (decay 0.8
  by `colorCycleSpeed` per cell behind the cursor while drawing, condition
  `colorArray[16*i+1] < cursorglow`, bound `cursorglow > 0.2`). Called every
  frame before the drift.
- **`GLYPH_TEX_SIZE`** is the single canonical `31.0/256.0` in
  `MatrixMacros.h` (no local approximation anywhere); golden-pinned.

### Equivalence anchors

- `testBridgeColorVerticesMatchMatrixStrip` — **primary anchor.** Identical
  deterministic state injected into `MatrixStrip` (via `MatrixStrip+Tests`)
  and `MetalStripState`; `computeColorVertices` uses no RNG, so the full
  `colorArray` must agree float-for-float (all 8 cells — the cursor cell
  included: neither path writes it, the cursor quad is drawn separately at
  draw time). Absolute goldens (green/RB/alpha per cell) are pinned on the
  Metal side too, so drift in _either_ path fails loudly even if both drifted
  together.
- `testBridgeQuadGeometryAndTexCoordsMatchMatrixStrip` — pins the vertex and
  texcoord formulas that `collectQuadsFromStrip` duplicates **inline**
  against `MatrixStrip`'s `computeQuadVertices` / `computeTextureVertices`
  (quads matched by unique `glyphIndex`, so the z-sort order cannot matter).

### Accepted divergences (documented, not fixed)

- **One-frame geometry lag.** `MatrixStrip`'s off-screen check reads
  `quadArray[12*cursorPos + 10]` — computed from the PREVIOUS frame's `z`
  (`quadArray` is rebuilt at the end of `animateSelfIsComplete`).
  `MetalStripState` uses current-frame geometry. Perfect random-stream
  lockstep is therefore unattainable; fidelity is covered by golden and
  behavioral tests, not RNG alignment.
- **Superset visible range in `collectQuadsFromStrip`.** The scaffold
  iterates `firstVisibleCell..lastVisibleCell` with an `i < 0` guard but does
  not bail out when `firstVisibleCell < 0`. The scaffold deliberately keeps
  the superset (mirroring the clamp would change
  `testRenderStateMultipleStripsSorted` expectations); the **shipping engine**
  does mirror the bail-out — `drawPlanForStrip` returns an empty plan when
  `firstVisibleCell < 0` (and when `count == 0`), skipping the trails too,
  pinned by `testDrawPlanSkipAboveScreen` / `testDrawPlanSkipCountZero`.
- `MetalTextureData.loadFromFile` only stores the `NSData` and hardcodes
  256×256. The real decode/upload path is `MetalGlyphTexture`; the scaffold
  class stays as-is (not a fidelity bug).

## Key Behavioral Contracts (must be preserved)

### Strip animation

| Contract              | Value / Description                                                                                                        |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Cursor fall           | 1 cell per `framesPerLivingCellChange` frames                                                                              |
| State machine         | Empty(0) → {Live, Static}, Static(1) → {Live, Empty}, Live(n>1) → {Static, Empty}                                          |
| Color cycle           | `g += colorCycleSpeed`, wrap at 1.0 → 0.2                                                                                  |
| Color fall            | `startColor -= colorFallSpeed`, wrap at 0.2 → 1.0                                                                          |
| Cursor glow           | Decays from 0.8 by `colorCycleSpeed` per cell behind cursor                                                                |
| Cell aging            | `cellState` decremented when `framecounter++ == framesPerLivingCellChange`                                                 |
| Cell life propagation | Cell(n) ≥ Cell(n+1) (never less alive than cell below), guarded by `c + 1 < stripSize`                                     |
| Near-front zap        | At `(-z - minDepth) < 5.0`, random cells cleared by probability                                                            |
| Completion            | Strip completes when: (a) z >= -minDepth, (b) cursor falls off screen, or (c) all cells erased and cursor is in erase mode |

### Rendering

The right-hand column is the contract the Metal path reproduces; the
left-hand vocabulary is the OpenGL 1.x fixed-function state it came from and
is kept because it is the permanent record of _what_ is reproduced.

| Contract     | Value / Description                                                                                                                                                                                                                                                                                                       |
| ------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Projection   | 45° FOV, near=40, far=250                                                                                                                                                                                                                                                                                                 |
| Alpha test   | `GL_ALPHA_FUNC(GL_GEQUAL, 0.0625)` applied to the **combined** fragment alpha after MODULATE (`tex.a × color.a`) — NOT texel.a alone. `0.0625 = 1/16 = 16/256` exactly in 8-bit quantization.                                                                                                                             |
| Texture env  | `output.rgb = texel.rgb * color.rgb` (modulate); `a = tex.a * color.a`                                                                                                                                                                                                                                                    |
| Blending     | `GL_SRC_ALPHA` / `GL_ONE_MINUS_SRC_ALPHA` on all components                                                                                                                                                                                                                                                               |
| Fog          | `GL_LINEAR`, color black, START=40 (`CLIP_NEAR`), END=300 (`CLIP_FAR`×1.2). **`GL_FOG_DENSITY` is INERT under `GL_LINEAR`** — the fog slider's only visual effect is enable/disable at density == 0 (`MatrixView.loadDefaults`). Reproduce faithfully; do NOT "fix" the inertness. Fog affects RGB only, alpha unchanged. |
| Fog distance | Measured from the true eye position (`-z_eye` by default; `fogDistanceMode == 1` flips to `\|eye_pos\|`). Computed in EYE space, not clip space — GL translated the modelview before fog read it.                                                                                                                         |
| Draw order   | Back-to-front (by z)                                                                                                                                                                                                                                                                                                      |
| Quad size    | `cellSize = 2.0`, squished by `QUAD_SQUISH_FACTOR = 1.02`                                                                                                                                                                                                                                                                 |
| Vertices     | 4 per cell (quad), 3 floats each (x,y,z)                                                                                                                                                                                                                                                                                  |
| Colors       | 4 floats per corner (RGBA)                                                                                                                                                                                                                                                                                                |
| TexCoords    | 2 floats per corner (x,y)                                                                                                                                                                                                                                                                                                 |

### Memory layout

| Array          | Size                | Stride              |
| -------------- | ------------------- | ------------------- |
| `quadArray`    | `cells × 12` floats | 3 floats per vertex |
| `colorArray`   | `cells × 16` floats | 4 floats per corner |
| `textureArray` | `cells × 8` floats  | 2 floats per corner |

`x` and per-cell `y` are constant after init; the per-frame pass writes only
the z components (`MatrixStrip.refreshQuadVerticesZ:`).

### Known bugs (already fixed, tests guard against regression)

References are by function, not line number (line refs go stale):

| Bug                                                                                                          | Location                                 | Fix                                                                   | Regression test                                                                                                                                               |
| ------------------------------------------------------------------------------------------------------------ | ---------------------------------------- | --------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| #1 Infinite recursion in `init`                                                                              | `MatrixStrip.init`, `MatrixTexture.init` | Calls `super init` instead of `self init`                             | init tests                                                                                                                                                    |
| #2 OOB read in glow loop (`c` leaked as 4 → `colorArray[16*i+17]`, next cell / past the end at the boundary) | `MatrixStrip.computeColorVertices`       | Glow condition reads the current cell's green: `colorArray[16*i + 1]` | `testComputeColorVerticesNoOobRead` — golden-value checks at cursorPos=7 and the cursorPos=8 boundary (the old crash-only test could not catch a silent read) |
| #3 OOB read `cellState[c+1]` at `c = stripSize-1`                                                            | `MatrixStrip.animateSelfIsComplete`      | Guard `c + 1 < stripSize`                                             | `testAnimateSelfIsCompleteNoOobRead` — pins the exact aged value (5→4 on frame 4), glyph range, and state bounds                                              |
| #4 Missing `glClear` on secondary screen                                                                     | `MatrixView.drawRect:`                   | Clear added to the (now Metal) present path                           | —                                                                                                                                                             |

### Field-proven fix: layer-configuration sync

`MatrixMetalView.renderFrame` resyncs the `CAMetalLayer` from `MTKView`'s
authoritative `drawableSize` / `contentsScale` **before** calling
`nextDrawable`. The sandboxed `legacyScreenSaver` host does not always run
MTKView's own layer-configuration sync, so the layer's `drawableSize` can
stay `(0,0)` and `contentsScale` `0.0` while `MTKView.drawableSize` is
correct — `nextDrawable` then fails on EVERY frame ("allocation failed"),
which is what made the screensaver intermittently black ("works sometimes" =
the activations whose layer _did_ get configured). Proven on-device
2026-12-15 and user-confirmed. Pinned by
`testRenderFrameSyncsZeroedLayerConfiguration`. **Do not remove it.**
