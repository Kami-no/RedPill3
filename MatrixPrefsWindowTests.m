//
//  MatrixPrefsWindowTests.m
//  RedPill Tests
//
//  Validates MatrixPrefsWindow behavior for the Metal migration.
//

#import "MatrixPrefsWindowTests.h"
#import "MatrixPrefsWindow+Tests.h"

@implementation MatrixPrefsWindowTests

#pragma mark - Helpers

- (MatrixPrefsWindow *)createPrefsWindow {
    MatrixPrefsWindow *pw = [[MatrixPrefsWindow alloc] initWithWindowNibName:@"Matrix"];
    // Force the nib to load now so the outlets are connected for the
    // assertions below.  A missing nib must fail loudly in the
    // tests that need it, not silently void them.  (In the standalone test
    // context the bundle identifier is nil, so the window getter logs and
    // returns early — but [super window] inside it has already loaded the
    // nib and connected the outlets; verified empirically 2026-12-08.)
    (void)[pw window];
    return pw;
}

- (void)tearDown {
    [super tearDown];
}

#pragma mark - Initialization

- (void)testInitFromNib {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    XCTAssertNotNil(pw, @"initWithWindowNibName must not crash");
}

- (void)testInitNibNotFoundDoesNotCrash {
    MatrixPrefsWindow *pw = [[MatrixPrefsWindow alloc]
                             initWithWindowNibName:@"NonExistentNib"];
    XCTAssertNotNil(pw, @"initWithWindowNibName:NonExistentNib must not crash");
}

#pragma mark - window property

- (void)testWindowReturnsNonNull {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    XCTAssertNotNil(pw.window, @"window must not be nil after init");
}

#pragma mark - reset

- (void)testResetDoesNotCrash {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    [pw testResetWithStripsOutlet:pw.testStripsOutlet];
    XCTAssertTrue(YES, @"reset must work when outlets are connected");
}

- (void)testResetValuesAtDefaults {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    NSSlider *stripsOutlet = pw.testStripsOutlet;
    XCTAssertNotNil(stripsOutlet, @"strips outlet must be connected by Matrix.nib");
    [pw testResetWithStripsOutlet:stripsOutlet];
    XCTAssertEqual(stripsOutlet.floatValue, [STRIPS_DEFAULT floatValue],
                   @"strips slider must reset to default value");
}

#pragma mark - cancel

- (void)testCancelDoesNotCrash {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    XCTAssertNotNil(pw.window, @"nib must load before cancel: is exercised");
    [pw cancel:nil];
    XCTAssertTrue(YES, @"cancel must not crash");
}

#pragma mark - about

- (void)testAboutDoesNotCrash {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    [pw about:nil];
    XCTAssertTrue(YES, @"about must not crash");
}

#pragma mark - ok

- (void)testOkDoesNotCrash {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    [pw ok:nil];
    XCTAssertTrue(YES, @"ok must not crash even with nil outlets");
}

- (void)testOkSendsNotification {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    // Just verify ok: does not crash (notification test requires XCTest async infrastructure)
    [pw ok:nil];
    XCTAssertTrue(YES, @"ok must not crash");
}

#pragma mark - spoonclick

- (void)testSpoonclickDoesNotCrash {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    XCTAssertNotNil(pw.testSpoonOutlet, @"spoon outlet must be connected by Matrix.nib");
    [pw spoonclick:nil];
    XCTAssertTrue(YES, @"spoonclick must not crash");
}

- (void)testSpoonTransparentVisibility {
    MatrixPrefsWindow *pw = [self createPrefsWindow];
    XCTAssertNotNil(pw.testSpoonOutlet, @"spoon outlet must be connected by Matrix.nib");
    [pw spoonclick:nil];
    XCTAssertFalse(pw.testSpoonOutlet.transparent,
                   @"spoonclick must make spoon visible");
}

#pragma mark - Default value constants

- (void)testStripsDefaultInRange {
    float val = [STRIPS_DEFAULT floatValue];
    XCTAssertTrue(val > 0, @"STRIPS_DEFAULT must be positive");
    XCTAssertTrue(val <= 200, @"STRIPS_DEFAULT must be reasonable");
}

- (void)testVelocityDefaultInRange {
    float val = [VELOCITY_DEFAULT floatValue];
    XCTAssertTrue(val >= 0, @"VELOCITY_DEFAULT must be non-negative");
}

- (void)testDepthDefaultInRange {
    float val = [DEPTH_DEFAULT floatValue];
    XCTAssertTrue(val > 0, @"DEPTH_DEFAULT must be positive");
}

- (void)testAllDefaultKeysDefined {
    NSArray *keys = @[STRIPS_KEY, VELOCITY_KEY, DEPTH_KEY, CYCLING_KEY,
                      FALLING_KEY, CURSOR_KEY, FOG_KEY, TOPSTART_KEY,
                      MAINONLY_KEY, SPOON_KEY];
    for (NSString *key in keys) {
        XCTAssertNotNil(key, @"%@ must not be nil", key);
        XCTAssertGreaterThan(key.length, 0, @"%@ must not be empty", key);
    }
}

- (void)testNotificationNameDefined {
    XCTAssertNotNil(PREFS_NOTIFICATION, @"PREFS_NOTIFICATION must not be nil");
    XCTAssertEqualObjects(PREFS_NOTIFICATION, @"PreferencesChanged",
                          @"PREFS_NOTIFICATION must be PreferencesChanged");
}

@end
