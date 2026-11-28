//
//  MetalGlyphTextureTests.m
//  RedPill — tests for MetalGlyphTexture
//
//  Readback method: blit RGBA8Unorm -> RGBA8Unorm (pure copy, no format
//  conversion, no tolerance) into a RenderTarget-usage destination, then
//  getBytes.  RGBA8Unorm memory order is [R,G,B,A] (channel order == name;
//  unlike the BGRA8 probe targets in MetalRenderEngineTests, which come
//  back [B,G,R,A]).
//

#import "MetalGlyphTextureTests.h"
#import "MetalGlyphTexture.h"
#import "MatrixTexture.h"

static id<MTLDevice> s_device = nil;
static dispatch_once_t s_deviceOnce;
static id<MTLCommandQueue> s_queue = nil;
static dispatch_once_t s_queueOnce;

// Full path to the atlas (bundle resource path == repo dir for the CLI
// runner — established).
static NSString *glyphFilespec(void)
{
    NSString *res = [[NSBundle bundleForClass:[MetalGlyphTexture class]] resourcePath];
    return [NSString stringWithFormat:@"%@/Glyphs.png", res];
}

@implementation MetalGlyphTextureTests

#pragma mark - Shared device / queue (dispatch_once — fresh instance per test)

+ (id<MTLDevice>)sharedDevice
{
    dispatch_once(&s_deviceOnce, ^{
        // NO asserts inside the once-block: a throwing block would corrupt
        // the once-token (established pattern).  Every consumer asserts
        // non-nil loudly instead.
        s_device = MTLCreateSystemDefaultDevice();
    });
    return s_device;
}

+ (id<MTLCommandQueue>)sharedQueue
{
    dispatch_once(&s_queueOnce, ^{
        s_queue = [[self sharedDevice] newCommandQueue];
    });
    return s_queue;
}

#pragma mark - Helpers

- (MetalGlyphTexture *)loadedGlyphTexture
{
    id<MTLDevice> device = [MetalGlyphTextureTests sharedDevice];
    XCTAssertNotNil(device, @"MTLCreateSystemDefaultDevice returned nil — no GPU");
    MetalGlyphTexture *mt = [[MetalGlyphTexture alloc] initWithDevice:device];
    XCTAssertTrue([mt loadFromFile:@"Glyphs.png"], @"loadFromFile should succeed");
    return mt;
}

// Blit the texture into an RGBA8Unorm destination and read it back.
- (NSData *)readbackBytesOfTexture:(id<MTLTexture>)texture
{
    XCTAssertNotNil(texture, @"no texture to read back");
    NSUInteger w = texture.width;
    NSUInteger h = texture.height;
    XCTAssertGreaterThan(w, 0u, @"texture width must be positive");
    XCTAssertGreaterThan(h, 0u, @"texture height must be positive");
    MTLTextureDescriptor *td =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                          width:w
                                                         height:h
                                                      mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget; // blit destination
    id<MTLTexture> dst = [[MetalGlyphTextureTests sharedDevice] newTextureWithDescriptor:td];
    XCTAssertNotNil(dst, @"failed to create readback destination");
    id<MTLCommandBuffer> cb = [[MetalGlyphTextureTests sharedQueue] commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    XCTAssertNotNil(blit, @"failed to create blit encoder");
    [blit copyFromTexture:texture
              sourceSlice:0
              sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(w, h, 1)
                toTexture:dst
         destinationSlice:0
         destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [blit endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    XCTAssertEqual(cb.status, MTLCommandBufferStatusCompleted,
                   @"blit command buffer failed: %@", cb.error);
    XCTAssertNil(cb.error, @"blit command buffer error: %@", cb.error);
    NSMutableData *out = [NSMutableData dataWithLength:w * h * 4];
    [dst getBytes:out.mutableBytes
      bytesPerRow:w * 4
       fromRegion:MTLRegionMake2D(0, 0, w, h)
      mipmapLevel:0];
    return out;
}

#pragma mark - Tests

// 1. Dimensions, format, expanded-buffer size.
- (void)testLoadFromFileDimensionsAndFormat
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    XCTAssertTrue(mt.fileLoaded, @"fileLoaded should be YES after load");
    XCTAssertEqual(mt.width, 256u, @"Glyphs.png is 256 wide");
    XCTAssertEqual(mt.height, 256u, @"Glyphs.png is 256 tall");
    XCTAssertNotNil(mt.texture, @"texture should be non-nil after load");
    XCTAssertEqual(mt.texture.pixelFormat, MTLPixelFormatRGBA8Unorm,
                   @"atlas must upload as RGBA8Unorm");
    XCTAssertEqual(mt.rgbaData.length, 256u * 256u * 4u,
                   @"expanded buffer must be w*h*4 bytes");
}

// 2. fileLoaded flag lifecycle on a fresh instance.
- (void)testFileLoadedFlagLifecycle
{
    id<MTLDevice> device = [MetalGlyphTextureTests sharedDevice];
    XCTAssertNotNil(device, @"MTLCreateSystemDefaultDevice returned nil — no GPU");
    MetalGlyphTexture *mt = [[MetalGlyphTexture alloc] initWithDevice:device];
    XCTAssertFalse(mt.fileLoaded, @"fresh instance must not report fileLoaded");
    XCTAssertNil(mt.texture, @"fresh instance must have no texture");
    XCTAssertEqual(mt.width, 0u, @"fresh instance width must be 0");
    XCTAssertEqual(mt.height, 0u, @"fresh instance height must be 0");
    XCTAssertNil(mt.rgbaData, @"fresh instance must have no expanded data");
    XCTAssertTrue([mt loadFromFile:@"Glyphs.png"], @"loadFromFile should succeed");
    XCTAssertTrue(mt.fileLoaded, @"fileLoaded must flip to YES after load");
}

// 3. Exact byte-compare: GPU readback == CPU-expanded buffer.  The blit is
// a pure copy (RGBA8 -> RGBA8), so any mismatch is a real bug — no
// tolerance.
- (void)testByteCompareReadbackExact
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    NSData *readback = [self readbackBytesOfTexture:mt.texture];
    XCTAssertEqual(readback.length, mt.rgbaData.length,
                   @"readback and expanded buffer must have equal length");
    XCTAssertEqualObjects(readback, mt.rgbaData,
                   @"GPU readback must byte-match the CPU-expanded buffer exactly");
}

// 4. Alpha == source intensity: readback alpha of every texel equals the
// r channel of the independently-decoded source bitmap (a=r expansion).
- (void)testAlphaEqualsSourceIntensity
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    // Independent CPU decode — same files, no shared state with the
    // uploader's internal MatrixTexture.
    MatrixTexture *src = [[MatrixTexture alloc] init];
    XCTAssertTrue([src loadBitmap:glyphFilespec()], @"source bitmap decode should succeed");
    const unsigned char *s = (const unsigned char *)src.data;
    NSUInteger stride = src.rowBytes;
    NSUInteger width = (NSUInteger)src.size.width;
    NSUInteger height = (NSUInteger)src.size.height;
    NSUInteger channels = stride / width; // 3 for a packed 24-bit atlas
    NSData *readback = [self readbackBytesOfTexture:mt.texture];
    const unsigned char *rb = (const unsigned char *)readback.bytes;
    XCTAssertEqual(readback.length, width * height * 4u,
                   @"readback must cover the whole atlas");
    NSUInteger mismatches = 0;
    for (NSUInteger i = 0; i < width * height; i++) {
        // Row-major: pixel i lives at row i/width, column i%width —
        // decompose; never index s[i*stride] (that treats the LINEAR pixel
        // index as a ROW index and reads far past the buffer: bus error).
        if (rb[i * 4 + 3] != s[(i / width) * stride + (i % width) * channels]) {
            mismatches++;
        }
    }
    XCTAssertEqual(mismatches, 0u, @"alpha must equal source r for all texels");
}

// 5. Tight-rows pin: loadBitmap must produce 768-byte rows (24-bit RGB,
// 256 wide) — this pins the stride MetalGlyphTexture's channels=stride/w
// derivation depends on.
- (void)testMatrixTextureRowBytesTightRowsPin
{
    MatrixTexture *mt = [[MatrixTexture alloc] init];
    XCTAssertTrue([mt loadBitmap:glyphFilespec()], @"source bitmap decode should succeed");
    XCTAssertEqual(mt.rowBytes, 768u, @"256-wide 24-bit RGB must decode to 768-byte rows");
    XCTAssertEqualWithAccuracy(mt.size.width, 256.0, 0.0001, @"decoded width must be 256");
    XCTAssertEqualWithAccuracy(mt.size.height, 256.0, 0.0001, @"decoded height must be 256");
}

// 6. Grayscale atlas pin: every texel must have R == G == B.  Fails loudly
// if Glyphs.png ever changes (the a = r expansion assumes it).
- (void)testGrayscaleAtlasPin
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    NSData *readback = [self readbackBytesOfTexture:mt.texture];
    const unsigned char *rb = (const unsigned char *)readback.bytes;
    NSUInteger bad = 0;
    for (NSUInteger i = 0; i < 256u * 256u; i++) {
        if (rb[i * 4 + 0] != rb[i * 4 + 1] || rb[i * 4 + 1] != rb[i * 4 + 2]) {
            bad++;
        }
    }
    XCTAssertEqual(bad, 0u, @"atlas must be grayscale (R==G==B) for all 65536 texels");
}

// 7. Reload idempotence: a second loadFromFile succeeds, produces byte-
// identical expanded data, and the texture still reads back exact.
- (void)testReloadIdempotent
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    NSData *first = mt.rgbaData;
    XCTAssertNotNil(first, @"first load must produce expanded data");
    XCTAssertTrue([mt loadFromFile:@"Glyphs.png"], @"reload should succeed");
    XCTAssertTrue(mt.fileLoaded, @"fileLoaded must stay YES after reload");
    XCTAssertEqualObjects(mt.rgbaData, first,
                   @"reloaded expanded buffer must be byte-identical");
    NSData *readback = [self readbackBytesOfTexture:mt.texture];
    XCTAssertEqualObjects(readback, mt.rgbaData,
                   @"reloaded texture must still read back byte-exact");
}

// 8. unloadTexture: nils the reference, idempotent, reload works after.
- (void)testUnloadTextureNilReference
{
    MetalGlyphTexture *mt = [self loadedGlyphTexture];
    XCTAssertNotNil(mt.texture, @"texture must exist after load");
    [mt unloadTexture];
    XCTAssertNil(mt.texture, @"unloadTexture must nil the texture reference");
    [mt unloadTexture]; // idempotent — must not crash
    XCTAssertNil(mt.texture, @"second unload must keep texture nil");
    XCTAssertTrue(mt.fileLoaded, @"unloadTexture must keep the CPU-side flags");
    XCTAssertTrue([mt loadFromFile:@"Glyphs.png"], @"reload after unload should succeed");
    XCTAssertNotNil(mt.texture, @"texture must exist after reload");
}

// 9. Failure paths: nonexistent file fails silently (MatrixTexture mirror);
// existing non-image file fails via loadBitmap's LogError.
- (void)testMissingAndNonImageFilesFail
{
    id<MTLDevice> device = [MetalGlyphTextureTests sharedDevice];
    XCTAssertNotNil(device, @"MTLCreateSystemDefaultDevice returned nil — no GPU");
    MetalGlyphTexture *mt = [[MetalGlyphTexture alloc] initWithDevice:device];
    XCTAssertFalse([mt loadFromFile:@"NoSuchGlyphFile.png"],
                   @"nonexistent file must fail");
    XCTAssertFalse(mt.fileLoaded, @"failed load must not set fileLoaded");
    XCTAssertNil(mt.texture, @"failed load must not create a texture");
    XCTAssertFalse([mt loadFromFile:@"GLUtils.m"],
                   @"non-image file must fail (loadBitmap rejects it)");
    XCTAssertFalse(mt.fileLoaded, @"failed load must not set fileLoaded");
    XCTAssertNil(mt.texture, @"failed load must not create a texture");
}

// 10. Nil device: init still returns an instance, loadFromFile fails loudly
// (LogError) with NO, no crash.
- (void)testNilDeviceDoesNotCrash
{
    MetalGlyphTexture *mt = [[MetalGlyphTexture alloc] initWithDevice:nil];
    XCTAssertNotNil(mt, @"initWithDevice:nil must still return an instance");
    XCTAssertFalse([mt loadFromFile:@"Glyphs.png"],
                   @"load without a device must fail");
    XCTAssertNil(mt.texture, @"no device means no texture");
    XCTAssertFalse(mt.fileLoaded, @"failed load must not set fileLoaded");
}

@end