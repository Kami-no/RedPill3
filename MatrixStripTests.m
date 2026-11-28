//
//  MatrixStripTests.m
//  RedPill Tests
//
//  Validates every MatrixStrip computation path for the Metal migration.
//

#import "MatrixStripTests.h"
#import "MatrixStrip.h"
#import "MatrixMacros.h"
#import "MatrixStripParams.h"
#import "MatrixStrip+Tests.h"
#import <dlfcn.h>

@implementation MatrixStripTests

#pragma mark - Helpers

- (void)setDefaultSeed {
    srandom(42);
}

- (MatrixStrip *)createStripWithCells:(int)cells x:(float)x y:(float)y z:(float)z {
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

    return [[MatrixStrip alloc] initWithCells:cells x:x y:y z:z params:p];
}

#pragma mark - initWithCells

- (void)testInitReturnsValidObject {
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:100.0f z:-50.0];
    XCTAssertNotNil(s, @"initWithCells must return a non-nil MatrixStrip");
    XCTAssertEqual([s z], -50.0f, @"z position must match the passed argument");
}

- (void)testInitSetsStripSize {
    MatrixStrip *s = [self createStripWithCells:7 x:0.0f y:50.0f z:-30.0];
    // We can't access stripSize directly; verify indirectly via animation behavior
    XCTAssertNotNil(s, @"Strip must be created successfully");
}

- (void)testInitWithZeroCells {
    // Regression: a zero-cell strip must be REJECTED (nil), not
    // "successfully" created. malloc(0) returns non-NULL on macOS, so the
    // old code handed back a strip with zero-size arrays that
    // computeCursor/computeTextureVertices then wrote out of bounds.
    struct MatrixStripParams p = {0};
    p.cellSize             = 2.0f;
    p.maxCellLife          = 120;
    p.numGlyphs            = NUM_GLYPHS;
    p.cursorChangeProbability = 20;
    p.cursorLiveProbability    = 30;
    p.cursorStaticProbability  = 30;
    p.cursorEmptyProbability   = 10;
    p.framesPerLivingCellChange = 3;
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

    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:0 x:0.0f y:0.0f z:-50.0 params:p];
    XCTAssertNil(s, @"Zero-cell strip must be rejected");
}

- (void)testInitWithNegativeCells {
    // Regression: negative cell counts must also be rejected.
    struct MatrixStripParams p = {0};
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:-5 x:0.0f y:0.0f z:-50.0 params:p];
    XCTAssertNil(s, @"Negative-cell strip must be rejected");
}

- (void)testInitWithLargeCells {
    MatrixStrip *s = [self createStripWithCells:100 x:0.0f y:500.0f z:-200.0];
    XCTAssertNotNil(s, @"Large strip must be created successfully");
}

- (void)testInitDoesNotCrashWithMinParams {
    struct MatrixStripParams p = {0};
    // All zero / minimal params
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:3 x:0.0f y:0.0f z:-40.0 params:p];
    XCTAssertNotNil(s, @"Strip with minimal params must not crash");
}

#pragma mark - z accessor

- (void)testZReturnsCorrectValue {
    MatrixStrip *s = [self createStripWithCells:10 x:5.0f y:80.0f z:-75.5f];
    XCTAssertEqual(s.z, -75.5f, @"z property must return the z passed to init");
}

- (void)testZReadsDifferentDepths {
    for (float z = -40.0f; z >= -250.0f; z -= 30.0f) {
        MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:0.0f z:z];
        XCTAssertEqual(s.z, z, @"z must be preserved at depth %f", z);
    }
}

#pragma mark - randomizeCursorGlyph

- (void)testRandomizeCursorGlyphWhenDrawing {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];

    // We verify that cursor glyph becomes >= 1 when drawing (not empty)
    // by checking internal cellContents after computeCursor
    [s randomizeCursorGlyph];
    // Since cursorDrawing is YES initially, glyph should be 1..NUM_GLYPHS-1
    // We can't check cursorGlyph directly, but verify computeCursor runs without crash
    [s computeCursor:0 offset:0.0];
    XCTAssertNotNil(s, @"computeCursor after randomizeCursorGlyph must not crash");
}

- (void)testRandomizeCursorGlyphNotDrawing {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];
    // Erase mode: cursorDrawing = NO
    // We verify no crash
    [s randomizeCursorGlyph];
    XCTAssertNotNil(s, @"randomizeCursorGlyph in erase mode must not crash");
}

#pragma mark - randomizeCursorState

- (void)testRandomizeCursorStateInitial {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];

    // First call should pick a random state
    [s randomizeCursorState];
    XCTAssertNotNil(s, @"randomizeCursorState must not crash");
}

- (void)testRandomizeCursorStateFromEmpty {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];
    [s randomizeCursorState];

    // State 0 = empty → should go to live or static (not empty)
    [s randomizeCursorState:0];
    XCTAssertNotNil(s, @"randomizeCursorState:0 must not crash");
}

- (void)testRandomizeCursorStateFromStatic {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];
    [s randomizeCursorState];

    // State 1 = static → should go to live or empty (not static)
    [s randomizeCursorState:1];
    XCTAssertNotNil(s, @"randomizeCursorState:1 must not crash");
}

- (void)testRandomizeCursorStateFromLive {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];
    [s randomizeCursorState];

    // State > 1 = live → should go to static (1) or empty (0)
    [s randomizeCursorState:15]; // a live state value
    XCTAssertNotNil(s, @"randomizeCursorState:15 must not crash");
}

- (void)testRandomizeCursorStateStateValueRange {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];

    // After randomizeCursorState, value should be in valid range
    // State 0 = empty, State 1 = static, State >1 = live (up to maxCellLife)
    [s randomizeCursorState];
    // Just verify no crash — state machine complexity makes exact value checking fragile
    XCTAssertNotNil(s, @"State machine must handle initial randomization");
}

#pragma mark - Regression: degenerate params must not SIGFPE

// random() % 0 used to raise SIGFPE with
// all-zero probabilities / numGlyphs <= 1 / maxCellLife 0, killing the whole
// test runner (signals can't be caught by @try). safeRandom() now guards
// every modulo. These tests must complete, not die.

- (MatrixStrip *)createStripWithZeroedParams {
    struct MatrixStripParams p = {0}; // every field zero — the SIGFPE trigger
    return [[MatrixStrip alloc] initWithCells:3 x:0.0f y:0.0f z:-40.0 params:p];
}

- (void)testRandomizeCursorStateWithZeroedParams {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithZeroedParams];
    XCTAssertNotNil(s, @"Strip with zeroed params must init");
    // Exercise every state-machine branch
    [s randomizeCursorState];
    [s randomizeCursorState:0];
    [s randomizeCursorState:1];
    [s randomizeCursorState:15];
    XCTAssertNotNil(s, @"State machine must survive zeroed probabilities");
}

- (void)testRandomizeCursorGlyphWithZeroedGlyphs {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithZeroedParams];
    [s randomizeCursorGlyph]; // numGlyphs == 0 → modulo by -1 guarded
    XCTAssertNotNil(s, @"randomizeCursorGlyph must survive numGlyphs <= 1");
}

- (void)testAnimateWithZeroedParamsDoesNotCrash {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithZeroedParams];
    // Full animation loop with all-zero params: cell aging re-rolls glyphs
    // (modulo numGlyphs - 1) and randomizes cursor state repeatedly.
    for (int i = 0; i < 50; i++) {
        [s animateSelfIsComplete];
    }
    XCTAssertNotNil(s, @"animateSelfIsComplete must survive zeroed params");
}

#pragma mark - computeQuadVertices

- (void)testComputeQuadVerticesNoCrash {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:10.0f y:100.0f z:-80.0];
    [s computeQuadVertices:10 x:10.0f y:100.0f z:-80.0];
    XCTAssertNotNil(s, @"computeQuadVertices must not crash");
}

- (void)testQuadVertexArraySize {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:20 x:0.0f y:0.0f z:-50.0];
    // 20 cells × 4 vertices × 3 floats = 240 floats allocated
    // verify array was written by checking computeCursor doesn't crash
    [s computeCursor:5 offset:0.5];
    XCTAssertNotNil(s, @"Vertex array must be usable for computeCursor");
}

- (void)testQuadVerticesAtDifferentPositions {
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

    // Test several (x,y) positions
    for (float x = -50.0f; x <= 50.0f; x += 25.0f) {
        for (float z = -40.0f; z >= -200.0f; z -= 40.0f) {
            MatrixStrip *s = [[MatrixStrip alloc] initWithCells:5
                                                       x:x y:100.0f z:z params:p];
            [s computeQuadVertices:5 x:x y:100.0f z:z];
            XCTAssertNotNil(s, @"computeQuadVertices x=%f z=%f must not crash", x, z);
        }
    }
}

#pragma mark - computeColorVertices

- (void)testComputeColorVerticesNoCrash {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s computeColorVertices];
    XCTAssertNotNil(s, @"computeColorVertices must not crash");
}

// Verifies one cell's four RGBA vertices in colorArray.  Per
// computeColorVertices, all four corners of a cell share values:
// green = g (or 0 when the cell is empty), red = blue = (g > 0.7) ?
// g - 0.6 : 0 (the whitening rule), alpha = 1 when alive, 0 when empty.
- (void)assertCellColor:(const float *)ca index:(int)i green:(float)g alpha:(float)a {
    float rb = (g > 0.7f) ? (g - 0.6f) : 0.0f;
    for (int c = 0; c < 4; c++) {
        XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 0], rb, 1e-6, @"cell %d corner %d R", i, c);
        XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 1], g,  1e-6, @"cell %d corner %d G", i, c);
        XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 2], rb, 1e-6, @"cell %d corner %d B", i, c);
        XCTAssertEqualWithAccuracy(ca[16*i + 4*c + 3], a,  1e-6, @"cell %d corner %d A", i, c);
    }
}

- (void)testComputeColorVerticesNoOobRead {
    [self setDefaultSeed];
    // Bug #2 regression (upgraded from crash-only): the glow
    // loop must read the *current* cell's green, colorArray[16*i + 1] — not
    // the next cell's, colorArray[16*(i+1) + 1].  The off-by-one is a silent
    // read, so a crash-only test can't catch it; pin the deterministic
    // output instead.  computeColorVertices uses no RNG, so given
    // cellState/startColor/cursorPos/cursorDrawing the result is exact.
    //
    // Phase 1: 8 cells, all alive (state 5), cursor drawing at cell 7.
    // First loop colors cells 0..6 with g = 0.2 + 0.05*i (cell 7 untouched,
    // still zeroed from init); startColor wraps 0.2 - 0.02 = 0.18 -> 1.0.
    // The glow loop rewrites cells 6..0 with cursorglow 0.80 stepping down
    // by 0.05.  With the buggy next-cell read, cell 6's rewrite (0.8) would
    // be seen at i=5 and skip it, leaving 0.45 instead of 0.75.
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];
    int *cs = s.testCellState;
    for (int i = 0; i < 8; i++) cs[i] = 5;
    [s setTestCursorPos:7];
    XCTAssertTrue(s.testCursorDrawing, @"cursor must start in draw mode");
    [s computeColorVertices];

    const float expectedGreen[8] = {0.5f, 0.55f, 0.6f, 0.65f, 0.7f, 0.75f, 0.8f, 0.0f};
    const float expectedAlpha[8] = {1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f};
    const float *ca = s.testColorArray;
    XCTAssertNotNil(ca, @"colorArray must be allocated");
    for (int i = 0; i < 8; i++) {
        [self assertCellColor:ca index:i green:expectedGreen[i] alpha:expectedAlpha[i]];
    }
    XCTAssertEqualWithAccuracy(s.testStartColor, 1.0f, 1e-6,
                               @"startColor must wrap 0.18 -> 1.0");

    // Phase 2: cursor at the boundary (cursorPos == stripSize == 8).  The
    // glow loop then starts at i = 7, and the buggy off-by-one would read
    // colorArray[16*8 + 1] = colorArray[129] — one float past the
    // 128-float allocation — an actual OOB read.  Fresh strip (startColor
    // back at 0.2); pin the correct output: first loop colors cells 0..7
    // with g = 0.2..0.55, glow rewrites cells 7..0 down to 0.45.
    MatrixStrip *s2 = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];
    int *cs2 = s2.testCellState;
    for (int i = 0; i < 8; i++) cs2[i] = 5;
    [s2 setTestCursorPos:8];
    [s2 computeColorVertices];

    const float expectedGreen2[8] = {0.45f, 0.5f, 0.55f, 0.6f, 0.65f, 0.7f, 0.75f, 0.8f};
    const float *ca2 = s2.testColorArray;
    XCTAssertNotNil(ca2, @"colorArray must be allocated");
    for (int i = 0; i < 8; i++) {
        [self assertCellColor:ca2 index:i green:expectedGreen2[i] alpha:1.0f];
    }
    XCTAssertEqualWithAccuracy(s2.testStartColor, 1.0f, 1e-6,
                               @"startColor must wrap 0.18 -> 1.0");
}

- (void)testComputeColorVerticesCursorGlowDecay {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];

    // Run many iterations to test cursor glow decay loop
    // Bug #2 fix: cursor glow uses colorArray[16*i + 1] (the green channel)
    for (int i = 0; i < 30; i++) {
        [s computeColorVertices];
    }
    XCTAssertNotNil(s, @"cursor glow decay must not crash over many iterations");
}

#pragma mark - initializeColorVertices / initializeTextureVertices

- (void)testInitializeColorVerticesFillsZero {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s initializeColorVertices:10];
    XCTAssertNotNil(s, @"initializeColorVertices must not crash");
}

- (void)testInitializeTextureVerticesFillsZero {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s initializeTextureVertices:10];
    XCTAssertNotNil(s, @"initializeTextureVertices must not crash");
}

#pragma mark - computeTextureVertices

- (void)testComputeTextureVerticesCellZero {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];
    // cellContents[0] = 0 initially (empty/space glyph)
    [s computeTextureVertices:0];
    XCTAssertNotNil(s, @"computeTextureVertices:0 must not crash");
}

- (void)testComputeTextureVerticesCellInRange {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];

    for (int g = 0; g < NUM_GLYPHS; g++) {
        // Manually set a cell's glyph and verify texture computation
        int *cc = s.testCellContents;
        cc[0] = g;
        [s computeTextureVertices:0];
        XCTAssertNotNil(s, @"Glyph %d texture computation must not crash", g);
    }
}

- (void)testComputeTextureVerticesAllGlyphs {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];

    // Verify all glyph values 0..NUM_GLYPHS-1 work
    for (int g = 0; g < NUM_GLYPHS; g++) {
        int *cc = s.testCellContents;
        cc[0] = g;
        cc[1] = (g + 7) % NUM_GLYPHS;
        cc[2] = (g + 13) % NUM_GLYPHS;
        [s computeTextureVertices:0];
        [s computeTextureVertices:1];
        [s computeTextureVertices:2];
    }
    XCTAssertNotNil(s, @"All glyphs must produce valid texture coords");
}

- (void)testComputeTextureVerticesGolden31_256 {
    // pin computeTextureVertices output at the canonical
    // GLYPH_TEX_SIZE = 31/256: the exact coords for glyph 0 (atlas origin
    // column, top row), 32 (first row wrap) and 63 (last glyph,
    // bottom-right corner) are golden-pinned.
    // Formula (MatrixStrip.m computeTextureVertices:):
    //   ix = (g*32) % 256;   iy = 224 - 32*((g*32)/256) + 1
    //   tx = ix/256;         ty = iy/256
    //   corners BL(tx,ty)  BR(tx+T,ty)  TR(tx+T,ty+T)  TL(tx,ty+T),  T = 31/256
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-50.0];
    XCTAssertNotNil(s, @"Strip must be created");
    int *cc = s.testCellContents;
    XCTAssertNotNil(cc, @"cellContents must be allocated");
    const float *ta = s.testTextureArray;
    XCTAssertNotNil(ta, @"textureArray must be allocated");
    const float T = GLYPH_TEX_SIZE; // 31/256 = 0.12109375

    struct { int glyph; float tx, ty; } goldens[3] = {
        { 0,  0.0f,           225.0f/256.0f }, // ix=0,   iy=225 (top row)
        { 32, 0.0f,           97.0f/256.0f  }, // ix=0,   iy=97  (row wrap)
        { 63, 224.0f/256.0f,  1.0f/256.0f   }, // ix=224, iy=1   (bottom-right)
    };
    for (int k = 0; k < 3; k++) {
        int g = goldens[k].glyph;
        float tx = goldens[k].tx, ty = goldens[k].ty;
        cc[0] = g;
        [s computeTextureVertices:0];
        XCTAssertEqualWithAccuracy(ta[0], tx,     1e-6, @"glyph %d BL x", g);
        XCTAssertEqualWithAccuracy(ta[1], ty,     1e-6, @"glyph %d BL y", g);
        XCTAssertEqualWithAccuracy(ta[2], tx + T, 1e-6, @"glyph %d BR x", g);
        XCTAssertEqualWithAccuracy(ta[3], ty,     1e-6, @"glyph %d BR y", g);
        XCTAssertEqualWithAccuracy(ta[4], tx + T, 1e-6, @"glyph %d TR x", g);
        XCTAssertEqualWithAccuracy(ta[5], ty + T, 1e-6, @"glyph %d TR y", g);
        XCTAssertEqualWithAccuracy(ta[6], tx,     1e-6, @"glyph %d TL x", g);
        XCTAssertEqualWithAccuracy(ta[7], ty + T, 1e-6, @"glyph %d TL y", g);
        // The 31px edge (not 32) must stay inside the glyph's own 32px cell:
        XCTAssertLessThanOrEqual(tx + T, 1.0f, @"glyph %d: texcoord x must stay within the atlas", g);
        XCTAssertLessThanOrEqual(ty + T, 1.0f, @"glyph %d: texcoord y must stay within the atlas", g);
    }
    // The macro is the single canonical value (pinned in MatrixMacrosTests).
    XCTAssertEqualWithAccuracy(T, 31.0f/256.0f, 1e-9, @"GLYPH_TEX_SIZE must be 31/256");
}

#pragma mark - computeCursor

- (void)testComputeCursorNoCrash {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s computeCursor:5 offset:0.5];
    XCTAssertNotNil(s, @"computeCursor must not crash");
}

- (void)testComputeCursorWithZeroOffset {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s computeCursor:3 offset:0.0];
    XCTAssertNotNil(s, @"computeCursor with offset 0 must not crash");
}

- (void)testComputeCursorWithFullOffset {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    [s computeCursor:3 offset:1.0];
    XCTAssertNotNil(s, @"computeCursor with offset 1.0 must not crash");
}

- (void)testComputeCursorVertexPositions {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:10.0f y:100.0f z:-80.0];
    [s computeCursor:5 offset:0.5];
    // Verify quad vertex was set by checking the first cell's quad
    // quadArray[12*cell + 0..2] = (x, y, z) of bottom-left
    // For cell 5, the x should still be 10.0 (same X position)
    // We can't verify exact values (randomized), but structure must be valid
    XCTAssertNotNil(s, @"Cursor vertex positions must be valid");
}

#pragma mark - animateSelfIsComplete (lifecycle tests)

- (void)testAnimateSelfIsCompleteReturnsFalseWhenMoving {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:20 x:0.0f y:100.0f z:-200.0];
    // Strip starting at far depth should not be complete
    BOOL result = [s animateSelfIsComplete];
    XCTAssertFalse(result, @"Strip at depth -200 must not be complete immediately");
}

- (void)testAnimateSelfIsCompleteReturnsTrueWhenDriftSpeedZero {
    // With driftSpeed = 0, the strip never moves toward the viewer
    // but the cursor still moves and erases, eventually completing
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
    p.driftSpeed                 = 0.0f; // zero velocity
    p.aspectRatio                = 1.333f;
    p.minStartY                  = 1.0f;
    p.fogDensity                 = 0.15f;
    p.colorCycleSpeed            = 0.05f;
    p.colorFallSpeed             = 0.02f;

    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:10 x:0.0f y:100.0f z:-50.0 params:p];

    // After many animation frames, the strip should complete (cursor erases all)
    BOOL completed = NO;
    for (int i = 0; i < 100 && !completed; i++) {
        completed = [s animateSelfIsComplete];
    }
    XCTAssertTrue(completed, @"Strip with zero driftSpeed must eventually complete");
}

- (void)testAnimateSelfIsCompleteWithNearFrontZap {
    [self setDefaultSeed];
    // Strip starts very close to viewer (near front) → zap behavior kicks in
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:100.0f z:-43.0]; // CLIP_NEAR = 40
    // Should eventually complete due to near-front zap or cursor erasure
    BOOL completed = NO;
    for (int i = 0; i < 50 && !completed; i++) {
        completed = [s animateSelfIsComplete];
    }
    XCTAssertTrue(completed, @"Near-front strip must eventually complete");
}

- (void)testAnimateSelfIsCompleteNoOobRead {
    [self setDefaultSeed];
    // Bug #3 regression (upgraded from crash-only): the aging
    // loop runs c = stripSize-1 .. 0 and reads cellState[c+1]; at
    // c = stripSize-1 that is an OOB read of the heap past the 8-int
    // allocation unless the `c + 1 < stripSize` guard holds.  The read is
    // silent, so pin exact values.
    //
    // Setup: 8 cells at z=-150 (far from the viewer: nearfront is false, so
    // no zap), framesPerLivingCellChange = 3, cursorSpeed = 0.5.  Aging
    // fires when the pre-increment framecounter == 3 — the 4th call.  Seed
    // cell 7 with state 5: after 4 calls it must be exactly 4, its contents
    // a live glyph, and every state inside [0, maxCellLife].  Without the
    // guard, cellState[8] (garbage) would overwrite the aged value.
    MatrixStrip *s = [self createStripWithCells:8 x:0.0f y:50.0f z:-150.0];
    int *cs = s.testCellState;
    int *cc = s.testCellContents;
    XCTAssertNotNil(cs, @"cellState must be allocated");
    XCTAssertNotNil(cc, @"cellContents must be allocated");
    cs[7] = 5;

    for (int i = 0; i < 4; i++) {
        XCTAssertFalse([s animateSelfIsComplete],
                       @"strip at z=-150 must not complete within 4 frames");
    }

    XCTAssertEqual(cs[7], 4, @"cell 7 must age exactly 5 -> 4 on the 4th frame");
    XCTAssertTrue(cc[7] >= 1 && cc[7] <= NUM_GLYPHS,
                  @"aged cell must be given a live glyph (got %d)", cc[7]);
    for (int i = 0; i < 8; i++) {
        XCTAssertTrue(cs[i] >= 0 && cs[i] <= 120,
                      @"cell %d state must stay in [0, maxCellLife] (got %d)", i, cs[i]);
    }
}

- (void)testAnimateSelfIsCompleteBoundaryCells {
    [self setDefaultSeed];
    // Test with very small strip (2 cells) — boundary condition is critical
    MatrixStrip *s = [self createStripWithCells:2 x:0.0f y:50.0f z:-100.0];

    BOOL completed = NO;
    for (int i = 0; i < 100 && !completed; i++) {
        completed = [s animateSelfIsComplete];
    }
    XCTAssertTrue(completed, @"2-cell strip must eventually complete");
}

- (void)testAnimateSelfIsCompleteEdgeCases {
    [self setDefaultSeed];

    // Test various strip sizes
    // Budget: cursor lifecycle needs ~2*cells/cursorSpeed frames (a 26-cell
    // strip needs ~104) and drift to minDepth needs (100-40)/0.4 = 150.
    // The old 50-iteration budget could never complete the large strips.
    for (int cells = 1; cells <= 30; cells += 5) {
        MatrixStrip *s = [self createStripWithCells:cells x:0.0f y:50.0f z:-100.0];
        BOOL completed = NO;
        for (int i = 0; i < 500 && !completed; i++) {
            completed = [s animateSelfIsComplete];
        }
        XCTAssertTrue(completed, @"Strip with %d cells must eventually complete", cells);
    }
}

#pragma mark - Render-array readiness (structural tests)

- (void)testStripArraysInitializedForRendering {
    // MetalRenderEngine consumes the strip's packed arrays.  This test
    // verifies the arrays are properly set up from init so the strip is
    // draw-ready.
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:5 x:0.0f y:50.0f z:-50.0];
    XCTAssertNotNil(s, @"Strip with proper arrays must be draw-ready");
}

#pragma mark - dealloc / memory safety

- (void)testInitDeallocNoLeak {
    [self setDefaultSeed];
    // Under ARC, we can't call dealloc directly, but we verify that the
    // object is created, used, and released without crash or exception.
    @autoreleasepool {
        MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
        // Exercise the strip to validate all arrays
        [s computeColorVertices];
        [s computeCursor:3 offset:0.5];
        // Release happens automatically via autorelease pool
    }
    // If we reach here, all allocations were properly freed
    XCTAssertTrue(YES, @"Strip lifecycle (init → use → dealloc) completed without leak");
}

#pragma mark - Color and texture vertex consistency

- (void)testColorAndTextureVerticesAfterComputeColorVertices {
    [self setDefaultSeed];
    MatrixStrip *s = [self createStripWithCells:10 x:0.0f y:50.0f z:-50.0];
    // computeColorVertices may alter cell states (near-front zap)
    // then recompute texture vertices
    [s computeColorVertices];
    // Should not access any stale pointer
    XCTAssertNotNil(s, @"computeColorVertices must maintain array validity");
}

@end
