//
//  MetalAbstractionTests.m
//  RedPill Tests
//

#import "MetalAbstractionTests.h"
#import "MetalAbstraction.h"
#import "MatrixMacros.h"
#import "MatrixStripParams.h"
// the equivalence tests compare MetalStripState against the real
// MatrixStrip, so this file needs MatrixStrip and its test-only exposures.
#import "MatrixStrip.h"
#import "MatrixStrip+Tests.h"

@implementation MetalAbstractionTests

- (struct MatrixStripParams)makeParamsCopy {
    struct MatrixStripParams p = {0};
    p.cellSize               = 2.0f;
    p.maxCellLife            = 120;
    p.numGlyphs              = NUM_GLYPHS;
    p.cursorChangeProbability = 20;
    p.cursorLiveProbability      = 30;
    p.cursorStaticProbability    = 30;
    p.cursorEmptyProbability     = 10;
    p.framesPerLivingCellChange  = 3;
    p.cursorSpeed                = 0.5f;
    p.maxDepth                   = 200.0f;
    p.minDepth                   = CLIP_NEAR;
    p.maxStrips                  = 50;
    p.spawnChance                = 0.2f;
    p.driftSpeed                 = 0.4f;
    p.aspectRatio                = 1.333f;
    p.minStartY                  = 1.0f;
    p.fogDensity                 = 0.15f;
    p.colorCycleSpeed            = 0.05f;
    p.colorFallSpeed             = 0.02f;
    return p;
}

#pragma mark - MetalStripState

- (void)testStripStateInitCreatesValidState {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:10 position:pos params:p];

    XCTAssertNotNil(s, @"Strip state must be created");
    XCTAssertEqual(s.stripSize, 10, @"Strip size must match");
    XCTAssertEqual(s.position.z, -100.0f, @"Position z must match");
    XCTAssertFalse(s.isComplete, @"New strip must not be complete");

    [s releaseResources];
}

- (void)testStripStateAdvancesCursor {
    struct MatrixStripParams p = [self makeParamsCopy];
    p.cursorSpeed = 1.0f;
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    for (int i = 0; i < 5; i++) {
        [s advanceFrame];
    }
    XCTAssertNotNil(s, @"advanceFrame must not crash");
    [s releaseResources];
}

- (void)testStripStateCompletesWhenOffScreen {
    struct MatrixStripParams p = [self makeParamsCopy];
    p.driftSpeed = 5.0f;
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -200.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:10 position:pos params:p];

    BOOL completed = NO;
    for (int i = 0; i < 100 && !completed; i++) {
        [s advanceFrame];
        completed = s.isComplete;
    }
    XCTAssertTrue(completed, @"Fast-moving strip must complete");
    [s releaseResources];
}

- (void)testStripCompletesRegardlessOfCursorSwitchTiming {
    // Regression: when the cursor lifecycle exhausted before the
    // strip drifted past minDepth, advanceFrame bailed out early and the
    // strip froze mid-scene — isComplete could never fire. Which seeds hit
    // that path depends on the RNG (cursor draw→erase switch timing), so
    // sweep several seeds; every one must complete.
    struct MatrixStripParams p = [self makeParamsCopy];
    p.driftSpeed = 5.0f;
    for (int seed = 0; seed < 20; seed++) {
        srandom(seed);
        MetalVert pos = MetalVertMake(0.0f, 100.0f, -200.0f);
        MetalStripState *s = [[MetalStripState alloc] initWithCells:10 position:pos params:p];

        BOOL completed = NO;
        for (int i = 0; i < 100 && !completed; i++) {
            [s advanceFrame];
            completed = s.isComplete;
        }
        XCTAssertTrue(completed, @"Strip must complete for every cursor timing (seed %d)", seed);
        [s releaseResources];
    }
}

- (void)testStripStateNoOobReadAtBoundary {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);

    for (int cells = 1; cells <= 20; cells++) {
        MetalStripState *s = [[MetalStripState alloc] initWithCells:cells position:pos params:p];
        for (int i = 0; i < 50; i++) {
            [s advanceFrame];
        }
        [s releaseResources];
    }

    XCTAssertTrue(YES, @"No OOB reads at boundary cells");
}

- (void)testStripStateCellAging {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -80.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    for (int i = 0; i < 30; i++) {
        [s advanceFrame];
    }

    for (int i = 0; i < s.stripSize; i++) {
        XCTAssertTrue(s.cellState[i] >= 0 && s.cellState[i] <= p.maxCellLife,
                      @"Cell state %d must be in [0, maxCellLife]", i);
    }

    [s releaseResources];
}

- (void)testStripStateCellLifePropagation {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -80.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    [s setCellState:0 toValue:5];
    [s setCellState:1 toValue:10];
    [s advanceFrame];
    XCTAssertTrue(s.cellState[0] >= 0, @"Cell state must be non-negative");
    [s releaseResources];
}

#pragma mark - Regression: releaseResources idempotence (double-free)

// Regression tests (fixed 2026-12-05). releaseResources used
// to free _privateCellState/_privateCellContents without NULLing them, and
// dealloc called releaseResources again -> double-free -> heap corruption
// (observed as a hang). None of these tests may crash or hang; if the
// double-free is reintroduced they will fail or take the runner down.

- (void)testReleaseResourcesNullsCellPointers {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:10 position:pos params:p];

    XCTAssertNotNil(s.cellState, @"cellState must be allocated after init");
    XCTAssertNotNil(s.cellContents, @"cellContents must be allocated after init");

    [s releaseResources];

    XCTAssertNil(s.cellState, @"cellState must be NULL after releaseResources");
    XCTAssertNil(s.cellContents, @"cellContents must be NULL after releaseResources");
}

- (void)testReleaseResourcesIsIdempotent {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:10 position:pos params:p];

    [s releaseResources];
    [s releaseResources]; // must be a no-op, not a double-free
    [s releaseResources];

    XCTAssertNil(s.cellState, @"cellState must stay NULL across repeated releases");
    XCTAssertNil(s.cellContents, @"cellContents must stay NULL across repeated releases");
}

- (void)testReleaseResourcesThenDeallocNoDoubleFree {
    struct MatrixStripParams p = [self makeParamsCopy];
    // The exact pattern that corrupted the heap pre-fix: explicit
    // releaseResources, then ARC deallocates the object -> dealloc calls
    // releaseResources a second time.
    for (int i = 0; i < 20; i++) {
        @autoreleasepool {
            MetalStripState *s = [[MetalStripState alloc]
                initWithCells:8
                     position:MetalVertMake(0.0f, 100.0f, -100.0f)
                       params:p];
            [s advanceFrame];
            [s releaseResources];
        } // dealloc -> releaseResources again; must be safe
    }
    XCTAssertTrue(YES, @"20 release+dealloc cycles must not double-free");
}

- (void)testCellAccessorsExposeAllocatedArrays {
    // Regression: the cellState/cellContents properties must
    // return the real backing arrays, not auto-synthesized NULL ivars.
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -80.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:6 position:pos params:p];

    XCTAssertNotNil(s.cellState, @"cellState getter must expose the allocated array");
    XCTAssertNotNil(s.cellContents, @"cellContents getter must expose the allocated array");
    XCTAssertNotEqual((uintptr_t)s.cellState, (uintptr_t)s.cellContents,
                      @"cellState and cellContents must be distinct allocations");

    [s setCellState:2 toValue:7];
    XCTAssertEqual(s.cellState[2], 7, @"writes via setCellState must be visible through the getter");

    [s releaseResources];
}

#pragma mark - Fidelity: color cycling, glow, cursor life-state, strip/model equivalence

// MetalStripState is the reference model for MatrixStrip's
// per-frame computation.  computeColorVertices uses NO RNG, so given identical
// cellState/startColor/cursorPos/cursorDrawing the output is exact — these
// tests pin absolute goldens (catching drift in the mirror) and compare
// against the real MatrixStrip (catching divergence between the two).

- (void)testComputeColorVerticesCyclingGoldens {
    // Per-cell color cycling WITHOUT glow (erase mode): g starts at
    // startColor (0.2) and steps by colorCycleSpeed (0.05) per cell; empty
    // cells (state 0) get green 0 and alpha 0; the whitening rule (rb = g -
    // 0.6 above 0.7) never triggers at these values.  Mirrors the goldens
    // MatrixStripTests pins (testComputeColorVerticesNoOobRead).
    srandom(42);
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 50.0f, -50.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];
    const int states[5] = {5, 0, 5, 5, 0};
    for (int i = 0; i < 5; i++) {
        [s setCellState:i toValue:states[i]];
    }
    s.cursorDrawing = NO; // erase mode: maxi = stripSize, no glow pass
    [s computeColorVertices];

    const float expectedGreen[5] = {0.2f, 0.0f, 0.3f, 0.35f, 0.0f};
    const float expectedAlpha[5] = {1.0f, 0.0f, 1.0f, 1.0f, 0.0f};
    const float *ca = s.colorArray;
    XCTAssertNotNil(ca, @"colorArray must be allocated");
    for (int i = 0; i < 5; i++) {
        for (int c = 0; c < 4; c++) {
            XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 0], 0.0f, 1e-6, @"cell %d corner %d R", i, c);
            XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 1], expectedGreen[i], 1e-6, @"cell %d corner %d G", i, c);
            XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 2], 0.0f, 1e-6, @"cell %d corner %d B", i, c);
            XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 3], expectedAlpha[i], 1e-6, @"cell %d corner %d A", i, c);
        }
    }
    [s releaseResources];
}

- (void)testComputeColorVerticesStartColorFall {
    // startColor falls by colorFallSpeed (0.02) per call and wraps to 1.0
    // below 0.2 — the "colors appear to fall" cycle (MatrixStrip.m
    // computeColorVertices).
    // Call 1: 0.2 -> 0.18 -> wraps to 1.0.  Call 2: 1.0 -> 0.98 (no wrap).
    srandom(42);
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 50.0f, -50.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:3 position:pos params:p];

    [s computeColorVertices];
    XCTAssertEqualWithAccuracy(s.startColor, 1.0f, 1e-6,
                               @"startColor must wrap 0.18 -> 1.0 on the first call");
    [s computeColorVertices];
    XCTAssertEqualWithAccuracy(s.startColor, 0.98f, 1e-6,
                               @"startColor must fall to 0.98 on the second call");
    [s releaseResources];
}

- (void)testRandomizeCursorStateProducesValidStates {
    // The cursor life-state machine (mirror of MatrixStrip.m
    // randomizeCursorState:).
    // Probabilistic, so pin the deterministic outcome SETS instead of exact
    // values (with maxCellLife=120, live+static+empty = 30+30+10 = 70):
    //   from 0  (was empty):  live (0..119) or static (1)   -> [0, 119]
    //   from 1  (was static): live (0..119) or empty (0)    -> [0, 119]
    //   from >1 (was live):   static (1) or empty (0)       -> {0, 1}
    //   from -1 (initial):    empty (0) / static (1) / live -> [0, 119]
    struct MatrixStripParams p = [self makeParamsCopy];
    const int seeds[4] = {42, 0, 7, 12345};
    for (int si = 0; si < 4; si++) {
        srandom(seeds[si]);
        MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
        MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

        [s randomizeCursorState:0];
        XCTAssertTrue(s.cursorState >= 0 && s.cursorState < 120,
                      @"from-empty state must be in [0, 119] (got %d, seed %d)", s.cursorState, seeds[si]);
        [s randomizeCursorState:1];
        XCTAssertTrue(s.cursorState >= 0 && s.cursorState < 120,
                      @"from-static state must be in [0, 119] (got %d, seed %d)", s.cursorState, seeds[si]);
        [s randomizeCursorState:15];
        XCTAssertTrue(s.cursorState == 0 || s.cursorState == 1,
                      @"from-live state must be static(1) or empty(0) (got %d, seed %d)", s.cursorState, seeds[si]);
        [s randomizeCursorState:-1];
        XCTAssertTrue(s.cursorState >= 0 && s.cursorState < 120,
                      @"initial state must be in [0, 119] (got %d, seed %d)", s.cursorState, seeds[si]);
        [s releaseResources];
    }

    // Strip-side spot check: same state machine, same outcome sets.
    srandom(42);
    MatrixStrip *gs = [[MatrixStrip alloc] initWithCells:5 x:0.0f y:100.0f z:-100.0f params:p];
    XCTAssertNotNil(gs, @"MatrixStrip must be created");
    [gs randomizeCursorState:15];
    int glState = gs.testCursorState;
    XCTAssertTrue(glState == 0 || glState == 1,
                  @"MatrixStrip from-live state must be static(1) or empty(0) (got %d)", glState);
    [gs randomizeCursorState:-1];
    XCTAssertTrue(gs.testCursorState >= 0 && gs.testCursorState < 120,
                  @"MatrixStrip initial state must be in [0, 119] (got %d)", gs.testCursorState);
}

- (void)testAdvanceFrameStoresCursorLifeState {
    // When the cursor paints a cell it stores its LIFE STATE (cursorState)
    // into cellState and its glyph into cellContents — mirrors MatrixStrip's
    // animateSelfIsComplete (the life state, not the glyph, is what ages).
    // Paint timing mirrors MatrixStrip: cursorOffset starts at 1.0
    // and cursorSpeed is 0.5, so the paint lands on the 3rd frame
    // (1.0 -> 0.5 -> 0.0, none < 0; then -0.5 < 0 paints).  Aging fires on
    // the 4th call (framecounter++ == 3), so assert right after frame 3.
    srandom(42);
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -150.0f); // far: no near-front zap
    MetalStripState *s = [[MetalStripState alloc] initWithCells:8 position:pos params:p];

    s.cursorState = 7; // deliberately distinct from the glyph below
    s.cursorGlyph = 3;
    s.cursorDrawing = YES;

    [s advanceFrame];
    [s advanceFrame];
    XCTAssertEqual(s.cellState[1], 0, @"no paint before the cursor reaches the cell bottom");
    [s advanceFrame];

    XCTAssertEqual(s.cellState[1], 7, @"painted cell must carry the cursor LIFE STATE (7), not the glyph");
    XCTAssertEqual(s.cellContents[1], 3, @"painted cell must carry the cursor glyph (3)");
    XCTAssertEqual(s.cursorPos, 2, @"cursor must advance past the painted cell");
    [s releaseResources];
}

- (void)testAdvanceFrameReRollsCursorGlyphOnAging {
    // the aging cycle re-rolls the cursor glyph
    // (MatrixStrip.m animateSelfIsComplete) — without it the reference
    // cursor always paints the same glyph.  Aging fires on the 4th
    // advanceFrame (framecounter++ == 3).
    // The roll is 1 + safeRandom(numGlyphs - 1) -> [1, 63] while drawing.
    // Sweep seeds: each must stay in range, and at least one must differ from
    // the pre-aging value (a fixed glyph would mean the re-roll is missing).
    struct MatrixStripParams p = [self makeParamsCopy];
    BOOL sawDifferent = NO;
    for (int seed = 0; seed < 8; seed++) {
        srandom(seed);
        MetalVert pos = MetalVertMake(0.0f, 100.0f, -150.0f); // far: no zap
        MetalStripState *s = [[MetalStripState alloc] initWithCells:8 position:pos params:p];
        s.cursorGlyph = 3;
        s.cursorDrawing = YES;

        for (int f = 0; f < 4; f++) {
            [s advanceFrame]; // aging fires on the 4th call
        }

        XCTAssertTrue(s.cursorGlyph >= 1 && s.cursorGlyph <= 63,
                      @"re-rolled glyph must be in [1, 63] (got %d, seed %d)", s.cursorGlyph, seed);
        if (s.cursorGlyph != 3) {
            sawDifferent = YES;
        }
        [s releaseResources];
    }
    XCTAssertTrue(sawDifferent, @"the aging re-roll must change the glyph for at least one seed");
}

- (void)testBridgeColorVerticesMatchMatrixStrip {
    // the strip/model equivalence anchor.  Inject identical
    // deterministic state into MatrixStrip (via +Tests) and MetalStripState,
    // run computeColorVertices on both, and compare the full colorArray.
    // Scenario mirrors MatrixStripTests' testComputeColorVerticesNoOobRead
    // phase 1: 8 cells, all alive
    // (state 5), cursor drawing at cell 7.  The first loop colors cells 0..6
    // (g = 0.2..0.5); the glow loop rewrites them 0.5..0.8 with whitening
    // above 0.7 (cell 6: 0.8 -> rb 0.2; cell 5: 0.75 -> rb 0.15; cell 4:
    // 0.7 is NOT > 0.7 -> rb 0).  Cell 7 (the cursor position) is untouched
    // by computeColorVertices in BOTH paths — the cursor quad is drawn
    // separately at draw time (computeCursor / the trail block) — so it is
    // zeroed on both sides and still compared.
    srandom(42);
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 50.0f, -50.0f);

    MetalStripState *ms = [[MetalStripState alloc] initWithCells:8 position:pos params:p];
    XCTAssertNotNil(ms, @"Metal strip state must be created");
    for (int i = 0; i < 8; i++) {
        [ms setCellState:i toValue:5];
    }
    ms.cursorPos = 7;
    XCTAssertTrue(ms.cursorDrawing, @"Metal cursor must start in draw mode");
    XCTAssertEqualWithAccuracy(ms.startColor, 0.2f, 1e-6, @"Metal startColor must start at 0.2");
    [ms computeColorVertices];

    MatrixStrip *gs = [[MatrixStrip alloc] initWithCells:8 x:0.0f y:50.0f z:-50.0f params:p];
    XCTAssertNotNil(gs, @"MatrixStrip must be created");
    int *gcs = gs.testCellState;
    XCTAssertNotNil(gcs, @"MatrixStrip cellState must be allocated");
    for (int i = 0; i < 8; i++) {
        gcs[i] = 5;
    }
    [gs setTestCursorPos:7];
    XCTAssertTrue(gs.testCursorDrawing, @"MatrixStrip cursor must start in draw mode");
    XCTAssertEqualWithAccuracy(gs.testStartColor, 0.2f, 1e-6, @"MatrixStrip startColor must start at 0.2");
    [gs computeColorVertices];

    // Absolute goldens — the same values MatrixStripTests pins; if the
    // mirror drifts, this fails first.
    const float expectedGreen[8] = {0.5f, 0.55f, 0.6f, 0.65f, 0.7f, 0.75f, 0.8f, 0.0f};
    const float expectedRB[8]    = {0.0f, 0.0f,   0.0f, 0.0f,   0.0f,  0.15f, 0.2f,  0.0f};
    const float expectedAlpha[8] = {1.0f, 1.0f, 1.0f, 1.0f,   1.0f,  1.0f,  1.0f,  0.0f};
    const float *mca = ms.colorArray;
    XCTAssertNotNil(mca, @"Metal colorArray must be allocated");
    for (int i = 0; i < 8; i++) {
        for (int c = 0; c < 4; c++) {
            XCTAssertEqualWithAccuracy(mca[16*i + 4*c + 0], expectedRB[i], 1e-6, @"Metal cell %d corner %d R", i, c);
            XCTAssertEqualWithAccuracy(mca[16*i + 4*c + 1], expectedGreen[i], 1e-6, @"Metal cell %d corner %d G", i, c);
            XCTAssertEqualWithAccuracy(mca[16*i + 4*c + 2], expectedRB[i], 1e-6, @"Metal cell %d corner %d B", i, c);
            XCTAssertEqualWithAccuracy(mca[16*i + 4*c + 3], expectedAlpha[i], 1e-6, @"Metal cell %d corner %d A", i, c);
        }
    }
    XCTAssertEqualWithAccuracy(ms.startColor, 1.0f, 1e-6,
                               @"Metal startColor must wrap 0.18 -> 1.0");

    // The comparison itself: MatrixStrip and the model's colorArrays must
    // agree cell for cell, float for float.
    const float *gca = gs.testColorArray;
    XCTAssertNotNil(gca, @"MatrixStrip colorArray must be allocated");
    for (int i = 0; i < 8; i++) {
        for (int f = 0; f < 16; f++) {
            XCTAssertEqualWithAccuracy(gca[16*i + f], mca[16*i + f], 1e-6,
                                       @"strip/model mismatch at cell %d float %d (strip %f, model %f)",
                                       i, f, gca[16*i + f], mca[16*i + f]);
        }
    }
    XCTAssertEqualWithAccuracy(gs.testStartColor, 1.0f, 1e-6,
                               @"MatrixStrip startColor must wrap 0.18 -> 1.0");

    [ms releaseResources];
}

- (void)testBridgeQuadGeometryAndTexCoordsMatchMatrixStrip {
    // collectQuadsFromStrip duplicates MatrixStrip's vertex
    // and texture-coordinate formulas inline; this test pins the duplicate
    // against the original.  Both sides get the SAME position, cellSize and
    // per-cell glyphs — unique (1..8) so quads are matched by glyphIndex and
    // the MetalRenderState z-sort order cannot matter.  Vertex layout is
    // BL, BR, TR, TL in both.  At y=50, z=-50 no cell is within the
    // visible band, so firstVisibleCell is -1 and the superset range emits
    // quads for all 8 cells (the documented superset behavior).
    srandom(42);
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 50.0f, -50.0f);

    MetalStripState *ms = [[MetalStripState alloc] initWithCells:8 position:pos params:p];
    XCTAssertNotNil(ms, @"Metal strip state must be created");
    for (int i = 0; i < 8; i++) {
        [ms setCellContents:i toValue:i + 1];
    }
    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[ms]];
    XCTAssertEqual(rs.quadCount, (NSUInteger)8, @"All 8 cells must produce quads (superset visible range)");

    MatrixStrip *gs = [[MatrixStrip alloc] initWithCells:8 x:0.0f y:50.0f z:-50.0f params:p];
    XCTAssertNotNil(gs, @"MatrixStrip must be created");
    int *gcc = gs.testCellContents;
    XCTAssertNotNil(gcc, @"MatrixStrip cellContents must be allocated");
    for (int i = 0; i < 8; i++) {
        gcc[i] = i + 1;
        [gs computeTextureVertices:i];
    }
    const float *gqa = gs.testQuadArray;
    const float *gta = gs.testTextureArray;
    XCTAssertNotNil(gqa, @"GL quadArray must be allocated");
    XCTAssertNotNil(gta, @"GL textureArray must be allocated");

    for (int i = 0; i < 8; i++) {
        MetalQuad *q = nil;
        for (NSUInteger k = 0; k < rs.quadCount; k++) {
            if (rs.quads[k].glyphIndex == i + 1) {
                q = rs.quads[k];
                break;
            }
        }
        XCTAssertNotNil(q, @"A quad with glyphIndex %d must exist", i + 1);
        if (!q) {
            continue;
        }
        for (int v = 0; v < 4; v++) {
            MetalVert mv = [q vertex:v];
            XCTAssertEqualWithAccuracy(mv.x, gqa[12*i + 3*v + 0], 1e-6, @"cell %d vert %d x", i, v);
            XCTAssertEqualWithAccuracy(mv.y, gqa[12*i + 3*v + 1], 1e-6, @"cell %d vert %d y", i, v);
            XCTAssertEqualWithAccuracy(mv.z, gqa[12*i + 3*v + 2], 1e-6, @"cell %d vert %d z", i, v);
        }
        const float *mtc = [q texCoords];
        XCTAssertNotNil(mtc, @"quad texCoords must exist");
        for (int f = 0; f < 8; f++) {
            XCTAssertEqualWithAccuracy(mtc[f], gta[8*i + f], 1e-6, @"cell %d texcoord %d", i, f);
        }
    }
    [ms releaseResources];
}

#pragma mark - MetalQuad

- (void)testQuadCreation {
    MetalVert verts[4] = {
        MetalVertMake(0, 0, -50),
        MetalVertMake(2, 0, -50),
        MetalVertMake(2, 2, -50),
        MetalVertMake(0, 2, -50)
    };
    float colors[16] = {0};
    for (int c = 0; c < 4; c++) {
        colors[c * 4 + 1] = 1.0f;
        colors[c * 4 + 3] = 1.0f;
    }
    // The canonical glyph texel edge (GLYPH_TEX_SIZE) — same value
    // collectQuadsFromStrip emits.
    float texCoords[8] = {0, 0, GLYPH_TEX_SIZE, 0, GLYPH_TEX_SIZE, GLYPH_TEX_SIZE, 0, GLYPH_TEX_SIZE};

    MetalQuad *q = [[MetalQuad alloc] initWithVertices:verts colors:colors
                                                  texCoords:texCoords glyphIndex:1];

    XCTAssertNotNil(q, @"Quad must be created");
    MetalVert v0 = [q vertex:0];
    XCTAssertEqual(v0.x, 0.0f, @"Quad vertex x must match");
    XCTAssertEqual(v0.y, 0.0f, @"Quad vertex y must match");

    id copy = [q copy];
    XCTAssertNotNil(copy, @"Quad copy must succeed");
}

- (void)testQuadZSorting {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos1 = MetalVertMake(0.0f, 100.0f, -200.0f);
    MetalVert pos2 = MetalVertMake(0.0f, 100.0f, -50.0f);

    MetalStripState *s1 = [[MetalStripState alloc] initWithCells:2 position:pos1 params:p];
    MetalStripState *s2 = [[MetalStripState alloc] initWithCells:2 position:pos2 params:p];

    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[s1, s2]];

    // 2 cells per strip → 2 quads per strip → 4 total. (The original
    // expectation of 8 was never valid arithmetic for 2-cell strips.)
    XCTAssertEqual(rs.quadCount, (NSUInteger)4, @"Must have 4 quads (2 per strip)");

    MetalQuad *first = rs.quads[0];
    MetalQuad *last = rs.quads[rs.quadCount - 1];
    XCTAssertTrue([first vertex:0].z <= [last vertex:0].z,
                  @"Quads must be sorted back-to-front");

    [s1 releaseResources];
    [s2 releaseResources];
}

#pragma mark - MetalRenderState

- (void)testRenderStateEmptyStrips {
    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[]];
    XCTAssertEqual(rs.quadCount, (NSUInteger)0, @"Empty strips must produce no quads");
}

- (void)testQuadCountReflectsCollectedQuads {
    // Regression: quadCount was declared but never assigned,
    // so the auto-synthesized ivar was always 0. It must mirror quads.count.
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[s]];

    XCTAssertGreaterThan(rs.quadCount, (NSUInteger)0, @"Non-empty strip must produce quads");
    XCTAssertEqual(rs.quadCount, rs.quads.count, @"quadCount must equal quads.count");

    [s releaseResources];
}

- (void)testRenderStateSingleStrip {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[s]];
    XCTAssertGreaterThan(rs.quadCount, (NSUInteger)0, @"Single strip must produce quads");

    [s releaseResources];
}

- (void)testRenderStateEquivalence {
    struct MatrixStripParams p = [self makeParamsCopy];
    MetalVert pos = MetalVertMake(0.0f, 100.0f, -100.0f);
    MetalStripState *s1 = [[MetalStripState alloc] initWithCells:5 position:pos params:p];
    MetalStripState *s2 = [[MetalStripState alloc] initWithCells:5 position:pos params:p];

    MetalRenderState *rs1 = [[MetalRenderState alloc] initWithStrips:@[s1]];
    MetalRenderState *rs2 = [[MetalRenderState alloc] initWithStrips:@[s2]];

    XCTAssertTrue([rs1 isEqualToRenderState:rs2],
                  @"Identical strips must produce equivalent render states");

    MetalVert pos2 = MetalVertMake(50.0f, 100.0f, -100.0f);
    MetalStripState *s3 = [[MetalStripState alloc] initWithCells:5 position:pos2 params:p];
    MetalRenderState *rs3 = [[MetalRenderState alloc] initWithStrips:@[s3]];
    XCTAssertFalse([rs1 isEqualToRenderState:rs3],
                   @"Different positions must produce different render states");

    [s1 releaseResources];
    [s2 releaseResources];
    [s3 releaseResources];
}

- (void)testRenderStateMultipleStripsSorted {
    // This test was previously vacuous — `foundNearBeforeFar` was never
    // assigned and the loop body was all comments, so the final assertion
    // could not fail.  Implemented for real: quads are sorted by vertex z
    // ascending (back-to-front), so every far-strip quad (z=-200) must
    // precede every near-strip quad (z=-50).
    struct MatrixStripParams p = [self makeParamsCopy];

    MetalStripState *sFar = [[MetalStripState alloc] initWithCells:5
                                                           position:
                                                           MetalVertMake(0.0f, 100.0f, -200.0f)
                                                             params:p];
    MetalStripState *sNear = [[MetalStripState alloc] initWithCells:5
                                                            position:
                                                            MetalVertMake(0.0f, 100.0f, -50.0f)
                                                              params:p];
    XCTAssertNotNil(sFar, @"far strip must be created");
    XCTAssertNotNil(sNear, @"near strip must be created");

    MetalRenderState *rs = [[MetalRenderState alloc] initWithStrips:@[sFar, sNear]];

    // All 5 cells of each strip are within the visible range at these
    // depths -> 5 quads per strip, 10 total.
    XCTAssertEqual(rs.quadCount, (NSUInteger)10, @"Two 5-cell strips must produce 10 quads");

    NSInteger lastFar = -1, firstNear = -1;
    NSUInteger farCount = 0, nearCount = 0;
    for (NSUInteger i = 0; i < rs.quadCount; i++) {
        float z = [rs.quads[i] vertex:0].z;
        if (z <= -150.0f) {
            lastFar = (NSInteger)i;
            farCount++;
        } else if (z >= -70.0f) {
            if (firstNear < 0) firstNear = (NSInteger)i;
            nearCount++;
        } else {
            XCTFail(@"Quad %lu has z=%f — belongs to neither strip", (unsigned long)i, z);
        }
    }
    XCTAssertEqual(farCount, (NSUInteger)5, @"Far strip must contribute 5 quads");
    XCTAssertEqual(nearCount, (NSUInteger)5, @"Near strip must contribute 5 quads");
    XCTAssertTrue(firstNear >= 0 && lastFar >= 0 && lastFar < firstNear,
                  @"All far quads (z=-200, last at %ld) must precede all near quads (z=-50, first at %ld)",
                  (long)lastFar, (long)firstNear);

    [sFar releaseResources];
    [sNear releaseResources];
}

#pragma mark - MetalTextureData

- (void)testTextureLoadNonexistent {
    MetalTextureData *tex = [[MetalTextureData alloc] initWithPNG:@"/nonexistent/file.png"];
    XCTAssertNotNil(tex, @"Nonexistent file must not crash");
    XCTAssertFalse([tex loadFromFile:@"/nonexistent/file.png"], @"loadFromFile must return NO");
}

- (void)testTextureLoadValidPNG {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"Glyphs" ofType:@"png"];
    if (path) {
        MetalTextureData *tex = [[MetalTextureData alloc] initWithPNG:path];
        XCTAssertNotNil(tex, @"Valid PNG must load successfully");
        XCTAssertEqual(tex.width, (NSInteger)256, @"Texture width must be 256");
        XCTAssertEqual(tex.height, (NSInteger)256, @"Texture height must be 256");
        XCTAssertGreaterThan(tex.bitmapData.length, 0, @"Bitmap data must not be empty");
    } else {
        // A silent NSLog skip let this test pass without testing
        // anything; make the skip a loud failure.
        XCTFail(@"Glyphs.png not found in bundle; texture load test cannot run");
    }
}

- (void)testTextureDataEquivalence {
    MetalTextureData *t1 = [[MetalTextureData alloc] initWithPNG:@"/nonexistent/file.png"];
    MetalTextureData *t2 = [[MetalTextureData alloc] initWithPNG:@"/nonexistent/file.png"];
    XCTAssertTrue([t1 isEqualToTextureData:t2],
                  @"Both nil textures must be equal");
}

@end
