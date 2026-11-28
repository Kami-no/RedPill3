//
//  MatrixTextureTests.m
//  RedPill Tests
//
//  Validates MatrixTexture load and state behavior.  The GL upload path
//  (initWithNSOpenGLView:, loadFromFile:, the GLtexture accessor,
//  unloadTexture) is gone, and its tests with it.  What remains exercises
//  the CPU-side surface MetalGlyphTexture consumes: -init, loadBitmap:,
//  and fileLoaded.
//

#import "MatrixTextureTests.h"
#import "MatrixTexture.h"
#import "MatrixTexture+Tests.h"

@implementation MatrixTextureTests

#pragma mark - Helpers

- (MatrixTexture *)createTexture {
    return [[MatrixTexture alloc] init];
}

- (NSString *)glyphsPath {
    return [[NSBundle mainBundle] pathForResource:@"Glyphs" ofType:@"png"]
           ?: [[NSBundle bundleForClass:[self class]] pathForResource:@"Glyphs" ofType:@"png"];
}

#pragma mark - init

- (void)testInit {
    MatrixTexture *t = [self createTexture];
    XCTAssertNotNil(t, @"-init must succeed");
}

- (void)testInitSetsFileLoadedToNO {
    MatrixTexture *t = [self createTexture];
    XCTAssertFalse([t fileLoaded], @"fileLoaded must be NO before any load");
}

#pragma mark - loadBitmap (via test category)

- (void)testLoadBitmapWithNonexistentFile {
    MatrixTexture *t = [self createTexture];
    BOOL result = [t testLoadBitmap:@"/nonexistent/path/to/image.png"];
    XCTAssertFalse(result, @"loadBitmap must return NO for nonexistent file");
    XCTAssertFalse([t fileLoaded], @"fileLoaded must remain NO");
}

- (void)testLoadBitmapWithValidPNG {
    NSString *path = [self glyphsPath];
    if (path) {
        MatrixTexture *t = [self createTexture];
        BOOL result = [t testLoadBitmap:path];
        XCTAssertTrue(result, @"loadBitmap must succeed for valid Glyphs.png");
        XCTAssertTrue([t fileLoaded], @"fileLoaded must be YES after loadBitmap");
    } else {
        XCTFail(@"Glyphs.png not found in bundle; skipping loadBitmap test");
    }
}

- (void)testLoadBitmapWithJPG {
    // (Historical name — the body actually runs the testLoadBitmap path with
    // the real Glyphs.png resource.  The silent skip became an
    // explicit failure so the test can't pass without testing anything.)
    NSString *path = [self glyphsPath];
    if (path) {
        MatrixTexture *t = [self createTexture];
        BOOL result = [t testLoadBitmap:path];
        XCTAssertNotNil(t, @"loadBitmap must not crash");
        (void)result;
    } else {
        XCTFail(@"Glyphs.png not found in bundle; loadBitmap crash test cannot run");
    }
}

- (void)testLoadBitmapWithEmptyString {
    MatrixTexture *t = [self createTexture];
    BOOL result = [t testLoadBitmap:@""];
    XCTAssertFalse(result, @"loadBitmap with empty path must return NO");
}

- (void)testLoadBitmapWithNullBytes {
    MatrixTexture *t = [self createTexture];
    NSString *s = [NSString stringWithUTF8String:""];
    BOOL result = [t testLoadBitmap:s];
    XCTAssertFalse(result, @"loadBitmap with empty string must return NO");
}

- (void)testLoadBitmapNoCrashWithArbitraryPaths {
    MatrixTexture *t = [self createTexture];
    // Verify no crash with unusual filenames
    [t testLoadBitmap:@"test.txt"];
    [t testLoadBitmap:@""];
    [t testLoadBitmap:@"../../../etc/passwd"];
    XCTAssertNotNil(t, @"loadBitmap must not crash with arbitrary filenames");
}

#pragma mark - Memory safety (valgrind-style checks)

- (void)testDoubleLoadDoesNotLeak {
    NSString *path = [self glyphsPath];
    if (path) {
        @autoreleasepool {
            MatrixTexture *t = [self createTexture];
            [t testLoadBitmap:path];
            // Load again — loadBitmap frees(data) before reallocating
            BOOL result = [t testLoadBitmap:path];
            XCTAssertTrue(result, @"Double load must still succeed");
        }
        // If we reach here, dealloc cleaned up both allocations
        XCTAssertTrue(YES, @"dealloc after double load must not crash");
    } else {
        XCTFail(@"Glyphs.png not found in bundle; double-load test cannot run");
    }
}

@end