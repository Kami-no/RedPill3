# Instructions for AI Agents — RedPill3

Red Pill is a GPLv3 "Matrix" screensaver bundle (`RedPill3.saver`) for macOS,
written in Objective-C (ARC, C99) rendering with Metal (MTKView + a manual
render encoder). GLKit stays linked for matrix math. It is a fork of a fork;
keep changes minimal and consistent with the existing style.

`TESTS.md` is the test documentation: how to run the suite, and the
rendering/state contracts the tests pin. This file is the reference for
conventions and constraints.

## Project layout

- `MatrixView.{h,m}` — `ScreenSaverView` subclass: lifecycle, Metal init, strip spawning
- `MatrixStrip.{h,m}` — one animated glyph column (state machine; packed vertex/color/texcoord arrays consumed by the engine)
- `MatrixMetalView.{h,m}` + `MatrixMetalShaders.metal` — `MTKView` subclass, the live drawing view (`renderFrameWithStrips:...` is the only draw path; `drawRect:` is a pinned NO-OP)
- `MetalRenderEngine.{h,m}` — per-frame encode: the draw plan mirroring the old GL pipeline, PSO, fog
- `MetalGlyphTexture.{h,m}` — the glyph atlas uploaded to an MTLTexture
- `MatrixTexture.{h,m}` — CPU-side decoder for `Glyphs.png` (256x256, 8x8 grid of 32x32 glyphs); `loadBitmap:` feeds `MetalGlyphTexture`
- `MatrixPrefsWindow.{h,m}` + `Matrix.nib` (in `*.lproj`) — configuration sheet
- `GLUtils.{h,m}` — `LogError` only (rate-limited, `__private_extern__`)
- `MetalAbstraction.{h,m}` (+ `MetalStripState`) — the GL-era reference model, kept permanently as a documented equivalence anchor
- `MatrixMacros.h`, `MatrixStripParams.h` — constants and the tweakable parameter struct
- `RedPill3.xcodeproj/project.pbxproj` — build settings (see Build below)

## Build

The CLI points at Command Line Tools by default, so prefix builds with the
full Xcode path:

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project RedPill3.xcodeproj -scheme RedPill3 -configuration Release build
```

- Product: `~/Library/Developer/Xcode/DerivedData/RedPill3-*/Build/Products/Release/RedPill3.saver`
  (project, target, scheme, `PRODUCT_NAME` and the bundle are all
  `RedPill3`; the bundle identifier is `ru.kami-no.redpill3`.)
- Keep the output a **universal binary** (arm64 + x86_64).
- `MACOSX_DEPLOYMENT_TARGET` must stay **>= 12.0** (Xcode 27 rejects lower values).
- Signing must stay **ad-hoc** (`CODE_SIGN_IDENTITY = "-"`, no `DEVELOPMENT_TEAM`,
  no provisioning profile, no `--deep`). Never commit personal team IDs,
  certificate names or profile UUIDs to `project.pbxproj`.
- The production target compiles no OpenGL code, and nothing links OpenGL.
  GLKit stays linked for matrix math only.
- The "Rez"/Carbon and legacy-headermap project warnings are known; leave them
  unless explicitly asked to fix.

Run the test suite and the build after **every** code change, before moving on
to the next: `./run_tests.sh` (all tests must pass — currently 174) and the
xcodebuild Release command above (must end `** BUILD SUCCEEDED **`).

## Install

```
cp -R <DerivedData>/Build/Products/Release/RedPill3.saver ~/Library/"Screen Savers"/
```

Select it in System Settings → Screen Saver. System-wide install:
`/Library/Screen Savers/` (needs admin). Do not install unless asked.

## Code conventions

- `LogError("method","note")` on failure paths — follow the existing
  discipline (rate-limited PER CALL SITE: first 4 per distinct `func` name,
  up to 32 sites — sites can't exhaust each other). There are no GL calls
  to error-check.
- Keep `GLUtils` symbols `__private_extern__` (avoids clashes when many
  screensaver modules load together).
- Match the surrounding style: C-style `malloc`/`free` for vertex arrays,
  `NS_NONATOMIC_IOSONLY` properties, no Swift, no new frameworks/dependencies.
- Use `GLKit` (`GLKMatrix4*`) for matrix math — it stays linked as the
  sanctioned dependency (`GLKMatrix4MakePerspective(...).m` is column-major;
  `MatrixView.renderStrips:` builds the MVP per frame and hands it to the
  engine).
- Render-state facts worth knowing before touching the draw path: fog is
  START=40/END=300 with density INERT (the slider's only visual effect is fog
  on/off at density 0 — faithful to GL, do NOT "fix"); clear color (0,0,0,0);
  blending SRC_ALPHA/ONE_MINUS_SRC_ALPHA with alpha-test GEQUAL 0.0625; and
  the layer-configuration sync in `MatrixMetalView.renderFrame` is a
  permanent field-proven fix (pinned by
  `testRenderFrameSyncsZeroedLayerConfiguration`) — don't remove it.
- The prefs UI is nib-based (`Matrix.nib` in `Base.lproj`, de, ja); don't edit
  nibs by hand. `en.lproj` only carries `InfoPlist.strings`.

## Restrictions

- Local code changes only: no installing the saver, no system-wide or other
  non-local changes.
- No git changes of any kind: no `git commit`, push, tag, or history rewriting.
- Build and report; never apply changes to running systems.
