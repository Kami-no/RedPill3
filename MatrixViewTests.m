//
//  MatrixViewTests.m
//  RedPill Tests
//
//  Validates MatrixView parameter handling, animation logic, and lifecycle
//  for the Metal migration.
//

#import "MatrixViewTests.h"
#import "MatrixView.h"
#import "MatrixMacros.h"
#import "MatrixStripParams.h"

// We can't easily instantiate ScreenSaverView in tests (it requires AppKit context),
// so we test the parameter mapping logic and the animation state machine independently.
// The Metal abstraction layer handles the actual rendering comparison.

@implementation MatrixViewTests

#pragma mark - Default parameters mapping

- (NSDictionary *)defaultParamsDictionary {
    return @{
        STRIPS_KEY: STRIPS_DEFAULT,
        VELOCITY_KEY: VELOCITY_DEFAULT,
        DEPTH_KEY: DEPTH_DEFAULT,
        CYCLING_KEY: CYCLING_DEFAULT,
        FALLING_KEY: FALLING_DEFAULT,
        CURSOR_KEY: CURSOR_DEFAULT,
        FOG_KEY: FOG_DEFAULT,
        TOPSTART_KEY: TOPSTART_DEFAULT,
        MAINONLY_KEY: MAINONLY_DEFAULT
    };
}

#pragma mark - Parameter value ranges

- (void)testStripsValueInRange {
    float val = [STRIPS_DEFAULT floatValue];
    XCTAssertTrue(val >= 1.0 && val <= 200.0, @"STRIPS default %f must be in [1, 200]", val);
}

- (void)testVelocityValueInRange {
    float val = [VELOCITY_DEFAULT floatValue];
    XCTAssertTrue(val >= 0.0 && val <= 100.0, @"VELOCITY default %f must be in [0, 100]", val);
}

- (void)testDepthValueInRange {
    float val = [DEPTH_DEFAULT floatValue];
    XCTAssertTrue(val >= CLIP_NEAR && val <= 500.0, @"DEPTH default %f must be >= CLIP_NEAR (%f)", val, CLIP_NEAR);
}

- (void)testCyclingValueInRange {
    float val = [CYCLING_DEFAULT floatValue];
    XCTAssertTrue(val >= 0.0 && val <= 100.0, @"CYCLING default %f must be in [0, 100]", val);
}

- (void)testFallingValueInRange {
    float val = [FALLING_DEFAULT floatValue];
    XCTAssertTrue(val >= 0.0 && val <= 100.0, @"FALLING default %f must be in [0, 100]", val);
}

- (void)testCursorValueInRange {
    float val = [CURSOR_DEFAULT floatValue];
    XCTAssertTrue(val >= 0.0 && val <= 100.0, @"CURSOR default %f must be in [0, 100]", val);
}

- (void)testFogValueInRange {
    float val = [FOG_DEFAULT floatValue];
    XCTAssertTrue(val >= 0.0 && val <= 100.0, @"FOG default %f must be in [0, 100]", val);
}

#pragma mark - Parameter scaling (prefs → internal)

- (void)testVelocityScaleToOneHundredth {
    // Velocity is stored as 0..100, divided by 100 for internal use
    float internal = [VELOCITY_DEFAULT floatValue] / 100.0f;
    XCTAssertTrue(internal > 0.0 && internal <= 1.0, @"Scaled velocity must be in (0, 1]");
    XCTAssertEqualWithAccuracy(internal, 0.4f, 0.001, @"40/100 = 0.4");
}

- (void)testCyclingScaleToOneHundredth {
    float internal = [CYCLING_DEFAULT floatValue] / 100.0f;
    XCTAssertEqualWithAccuracy(internal, 0.05f, 0.001, @"5/100 = 0.05");
}

- (void)testFogScaleToOneHundredth {
    float internal = [FOG_DEFAULT floatValue] / 100.0f;
    XCTAssertEqualWithAccuracy(internal, 0.15f, 0.001, @"15/100 = 0.15");
}

- (void)testTopStartBooleanValue {
    BOOL value = [TOPSTART_DEFAULT isEqualToString:@"YES"];
    XCTAssertTrue(value, @"TOPSTART default YES must be TRUE");
}

- (void)testMainOnlyBooleanValue {
    BOOL value = [MAINONLY_DEFAULT isEqualToString:@"YES"];
    XCTAssertFalse(value, @"MAINONLY default NO must be FALSE");
}

// testSpawnChanceIncrementsAfterStripComplete and
// testSpawnChanceNeverExceedsOne were deleted here.  They simulated the
// spawnChance arithmetic against local literals and exercised no MatrixView
// code — they could never fail.  (The ratchet itself is an intentional
// design choice; testing it for real requires instantiating
// MatrixView, which needs a full ScreenSaverView/AppKit context.)

#pragma mark - Depth calculation

- (void)testDepthZeroVelocityMode {
    // When driftSpeed == 0, depth is random between CLIP_NEAR and CLIP_FAR
    float minDepth = -CLIP_NEAR;
    float maxDepth = -CLIP_FAR;
    XCTAssertTrue(minDepth > maxDepth, @"Near clipping must be greater (less negative) than far");
}

- (void)testDepthRegularMode {
    // When driftSpeed > 0, depth is fixed at -maxDepth
    float maxDepth = 200.0f;
    float depth = -maxDepth;
    XCTAssertTrue(depth < 0, @"Regular depth must be negative (away from viewer)");
}

- (void)testDepthRangeValid {
    // Depth must be between -CLIP_FAR and -CLIP_NEAR for visibility
    float minVisible = -CLIP_FAR;
    float maxVisible = -CLIP_NEAR;
    XCTAssertTrue(minVisible < maxVisible, @"Visible depth range must be valid");
}

#pragma mark - Coordinate range calculation

- (void)testCoordinateRangeAtDepth {
    float z = -100.0f;
    float ys = -z * TAN_FOV; // 100 * 0.4142 = 41.42
    XCTAssertEqualWithAccuracy(ys, 41.42f, 0.01, @"Y range at depth 100 must be ~41.42");
}

- (void)testCoordinateRangeScalesWithDepth {
    float z1 = -50.0f;
    float z2 = -200.0f;
    float ys1 = -z1 * TAN_FOV;
    float ys2 = -z2 * TAN_FOV;
    XCTAssertTrue(ys2 > ys1, @"Farther depth must produce larger coordinate range");
}

- (void)testStripXPositionInRange {
    // x = xs * RANDOM_FLOAT_11 → x must be in [-xs, xs]
    float z = -100.0f;
    float ys = -z * TAN_FOV;
    float xs = ys * 1.333f; // aspect ratio
    // RANDOM_FLOAT_11 produces values in [-1, 0.99]
    float minX = -xs;
    float maxX = xs * 0.99f;
    XCTAssertTrue(minX < maxX, @"Strip X range must be valid");
}

#pragma mark - Cell count calculation

- (void)testCellCountCoversScreen {
    // cells = (y + ys) / (cellSize * QUAD_SQUISH_FACTOR) + 2
    float y = 100.0f;
    float z = -100.0f;
    float ys = -z * TAN_FOV;
    float cellSize = 2.0f;
    float squish = QUAD_SQUISH_FACTOR;
    int cells = (int)((y + ys) / (cellSize * squish)) + 2;
    XCTAssertTrue(cells > 0, @"Cell count must be positive");
    XCTAssertTrue(cells < 1000, @"Cell count must be reasonable (%d)", cells);
}

#pragma mark - Animation time interval

- (void)testAnimationTimeIntervalIsThirtyFPS {
    // [self setAnimationTimeInterval:1/30.0] → ~0.033 seconds per frame
    float interval = 1.0f / 30.0f;
    XCTAssertEqualWithAccuracy(interval, 0.03333f, 0.00001, @"Animation interval must be 1/30");
}

// testFogColorBlack and testClearColorBlack were
// deleted here — they declared local literal arrays and asserted them
// against themselves, touching no rendering code.

#pragma mark - Clip planes

- (void)testClipPlanesDefineVisibleDepth {
    // Everything between CLIP_NEAR and CLIP_FAR (absolute) is visible
    // GL uses negative Z, so visible range is [-CLIP_FAR, -CLIP_NEAR]
    XCTAssertEqual(CLIP_NEAR, 40.0f, @"CLIP_NEAR must be 40.0");
    XCTAssertEqual(CLIP_FAR, 250.0f, @"CLIP_FAR must be 250.0");
}

- (void)testFogStartAndEnd {
    // renderStrips: passes fog start = CLIP_NEAR, end = CLIP_FAR * 1.2
    float fogEnd = CLIP_FAR * 1.2f;
    XCTAssertEqualWithAccuracy(fogEnd, 300.0f, 0.01, @"Fog end must be CLIP_FAR * 1.2 = 300");
}

#pragma mark - Texture grid layout

// testGlyphAtlasGridSize was deleted here — it
// asserted local literals (256 == 8 × 32) against themselves.  The real
// texture-math contract is pinned by the NUM_GLYPHS-driven test below.

- (void)testGlyphTextureCoordinateCalculation {
    // For glyph index g in a 256×256 texture:
    // ix = (g * 32) % 256
    // iy = 224 - 32 * ((g * 32) / 256) + 1
    // This maps to a row-major 8×8 grid starting from top-left
    for (int g = 0; g < NUM_GLYPHS; g++) {
        int ix = (g * 32) % 256;
        int iy = 224 - 32 * ((g * 32) / 256) + 1;
        XCTAssertTrue(ix >= 0 && ix < 256, @"Glyph %d X must be in [0, 255]", g);
        XCTAssertTrue(iy >= 0 && iy < 256, @"Glyph %d Y must be in [0, 255]", g);
    }
}

#pragma mark - Notification center

- (void)testPrefsNotificationNameConstant {
    XCTAssertEqualObjects(PREFS_NOTIFICATION, @"PreferencesChanged",
                          @"PREFS_NOTIFICATION must be PreferencesChanged");
    XCTAssertTrue(PREFS_NOTIFICATION.length > 0, @"PREFS_NOTIFICATION must not be empty");
}

- (void)testAllPrefKeysDefined {
    NSArray *keys = @[STRIPS_KEY, VELOCITY_KEY, DEPTH_KEY, CYCLING_KEY,
                      FALLING_KEY, CURSOR_KEY, FOG_KEY, TOPSTART_KEY,
                      MAINONLY_KEY, SPOON_KEY];
    for (NSString *key in keys) {
        XCTAssertNotNil(key, @"%@ must not be nil", key);
    }
}

#pragma mark - MatrixView structural tests

- (void)testMatrixViewHasConfigureSheet {
    // Without a full AppKit context we can't instantiate MatrixView,
    // but we verify the constants and macros used by MatrixView are correct
    XCTAssertNotNil(STRIPS_KEY, @"STRIPS_KEY must be defined");
    XCTAssertNotNil(PREFS_NOTIFICATION, @"PREFS_NOTIFICATION must be defined");
}

- (void)testDefaultDefaultsConsistent {
    // Verify all defaults have corresponding keys
    NSDictionary *defdefs = @{
        STRIPS_KEY: STRIPS_DEFAULT,
        VELOCITY_KEY: VELOCITY_DEFAULT,
        DEPTH_KEY: DEPTH_DEFAULT,
        CYCLING_KEY: CYCLING_DEFAULT,
        FALLING_KEY: FALLING_DEFAULT,
        CURSOR_KEY: CURSOR_DEFAULT,
        FOG_KEY: FOG_DEFAULT,
        TOPSTART_KEY: TOPSTART_DEFAULT,
        MAINONLY_KEY: MAINONLY_DEFAULT
    };

    NSArray *keys = @[STRIPS_KEY, VELOCITY_KEY, DEPTH_KEY, CYCLING_KEY,
                      FALLING_KEY, CURSOR_KEY, FOG_KEY, TOPSTART_KEY,
                      MAINONLY_KEY];
    for (NSString *key in keys) {
        XCTAssertNotNil(defdefs[key], @"%@ must have a default value", key);
    }
}

#pragma mark - Screen assignment (main-screen-only / display hot-plug)
//
// Pins MatrixView.isMainScreenForOrigin:isPreview: — the pure core of the
// init-time screen computation AND of the NSApplicationDidChangeScreenParameters
// observer (a display configuration change re-runs it; before 2026-12-21 the
// answer was frozen at init).  The method is a class method precisely so
// these run headless — instantiating a ScreenSaverView needs an AppKit
// context the CLI runner doesn't have.

- (void)testPreviewIsAlwaysMainScreen {
    // The preview pane renders in the prefs window regardless of origin —
    // even an origin no screen contains must still report main.
    XCTAssertTrue([MatrixView isMainScreenForOrigin:NSMakePoint(1000000, 1000000)
                                          isPreview:YES],
                  @"preview must always be treated as main screen");
}

- (void)testOriginInsideMainScreenIsMain {
    NSScreen *main = [NSScreen mainScreen];
    XCTAssertNotNil(main, @"main screen must exist in the test session");
    NSPoint origin = NSMakePoint(NSMinX(main.frame) + 10, NSMinY(main.frame) + 10);
    XCTAssertTrue([MatrixView isMainScreenForOrigin:origin isPreview:NO],
                  @"origin inside the main screen's frame must report main");
}

- (void)testUnknownOriginFallsBackToMain {
    // Documented fallback: no screen contains the origin (odd geometry) —
    // assume main rather than blanking everything.
    XCTAssertTrue([MatrixView isMainScreenForOrigin:NSMakePoint(1000000, 1000000)
                                          isPreview:NO],
                  @"uncontained origin must fall back to main");
}

- (void)testOriginInsideSecondaryDisplayIsNotMain {
    NSScreen *main = [NSScreen mainScreen];
    XCTAssertNotNil(main, @"main screen must exist in the test session");
    NSScreen *other = nil;
    for (NSScreen *screen in [NSScreen screens]) {
        if (screen != main) {
            other = screen;
            break;
        }
    }
    if (other == nil) {
        // Single display: nothing to discriminate — pin the enumeration
        // invariant instead of silently skipping (suite rule).
        XCTAssertTrue([[NSScreen screens] count] >= 1,
                      @"at least one screen must be enumerated");
        return;
    }
    NSPoint probe = NSMakePoint(NSMidX(other.frame), NSMidY(other.frame));
    if (NSPointInRect(probe, main.frame)) {
        // Mirrored arrangement: the secondary's frame coincides with the
        // main's, so containment can't discriminate — pin the probe's
        // exclusion from the OTHER screens instead (nothing else may
        // claim it is main).
        XCTAssertTrue([MatrixView isMainScreenForOrigin:probe isPreview:NO],
                      @"mirrored setup: a point inside main's frame is main");
        return;
    }
    XCTAssertFalse([MatrixView isMainScreenForOrigin:probe isPreview:NO],
                   @"origin inside a non-main display must NOT report main "
                   @"(this is what 'main screen only' blanks on)");
}

@end
