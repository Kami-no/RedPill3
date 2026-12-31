//
//  MetalRenderEngineTests.m
//  RedPill — tests for MetalRenderEngine
//
//  The runner (main.m) creates a fresh instance per test, so the engine
//  (device + library + PSO) is cached in a dispatch_once static.  No
//  silent skips: a missing Metal device must fail loudly (suite invariant).
//

#import "MetalRenderEngineTests.h"
#import "MetalRenderEngine.h"
#import "MatrixStrip+Tests.h"
#import "MatrixMacros.h"
#import <GLKit/GLKMath.h>
#import <Metal/Metal.h>

#pragma mark - Shared engine / queue (dispatch_once — fresh instance per test)

static MetalRenderEngine *s_engine = nil;
static dispatch_once_t s_engineOnce;
static id<MTLCommandQueue> s_queue = nil;
static dispatch_once_t s_queueOnce;

@implementation MetalRenderEngineTests

+ (MetalRenderEngine *) sharedEngine {
    dispatch_once(&s_engineOnce, ^{
        s_engine = [[MetalRenderEngine alloc] init];
        // NOTE: no assert inside the block — a throwing block would leave
        // the once-token inconsistent.  Every test asserts non-nil loudly.
    });
    return s_engine;
}

+ (id<MTLCommandQueue>) sharedQueue {
    dispatch_once(&s_queueOnce, ^{
        s_queue = [[MetalRenderEngineTests sharedEngine].device newCommandQueue];
    });
    return s_queue;
}

#pragma mark - Probe helpers

// Row of intensities -> 1-pixel-tall RGBA8Unorm texture, texel (I,I,I,I) —
// the glyph atlas convention (GL_INTENSITY-from-RGB samples as intensity in
// all four channels; MatrixTexture.m loadFromFile).
- (id<MTLTexture>) intensityTexture:(const unsigned char *)intensities count:(int)count {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine.device, @"engine device");
    NSMutableData *row = [NSMutableData dataWithLength:(NSUInteger)count * 4];
    unsigned char *b = (unsigned char *)row.mutableBytes;
    for (int i = 0; i < count; i++) {
        b[4*i + 0] = intensities[i];
        b[4*i + 1] = intensities[i];
        b[4*i + 2] = intensities[i];
        b[4*i + 3] = intensities[i];
    }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                  width:(NSUInteger)count
                                                                                 height:1
                                                                             mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> t = [engine.device newTextureWithDescriptor:td];
    XCTAssertNotNil(t, @"probe texture must be created");
    [t replaceRegion:MTLRegionMake2D(0, 0, count, 1)
        mipmapLevel:0
          withBytes:row.bytes
        bytesPerRow:(NSUInteger)count * 4];
    return t;
}

// Identity MVP (probes use NDC-space geometry directly; w=1).
static const float kIdentityMVP[16] = {
    1, 0, 0, 0,
    0, 1, 0, 0,
    0, 0, 1, 0,
    0, 0, 0, 1,
};

// Render strips offscreen into a 64x64 BGRA8 target (matches the PSO's
// color format — a BGRA8 PSO cannot target RGBA8), clear (0,0,0,0) like
// glClearColor(0,0,0,0), and return the pixel bytes top-to-bottom.
// getBytes memory order for BGRA8Unorm is [B,G,R,A]; texture row 0 = top =
// NDC y=+1, so row = (1-(ndcY+1)/2)*height.
- (NSData *) renderProbeStrips:(NSArray <MatrixStrip *> *)strips
                       texture:(id<MTLTexture>)tex
                           mvp:(const float *)mvp
                      fogStart:(float)fogStart
                        fogEnd:(float)fogEnd
                    fogEnabled:(BOOL)fogEnabled
               fogDistanceMode:(int)fogDistanceMode {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"MetalRenderEngine must exist (no Metal device? — loud, no silent skips)");
    XCTAssertNotNil(engine.device, @"engine device");
    XCTAssertNotNil(engine.pipelineState, @"engine pipeline state");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:64
                                                                                 height:64
                                                                             mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [engine.device newTextureWithDescriptor:td];
    XCTAssertNotNil(target, @"probe render target must be created");
    engine.glyphTexture = tex;
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = target;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [[MetalRenderEngineTests sharedQueue] commandBuffer];
    XCTAssertNotNil(cb, @"command buffer");
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    XCTAssertNotNil(enc, @"render command encoder");
    [engine encodeStrips:strips commandEncoder:enc mvp64:mvp
                fogStart:fogStart fogEnd:fogEnd fogEnabled:fogEnabled
         fogDistanceMode:fogDistanceMode];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    NSMutableData *data = [NSMutableData dataWithLength:64 * 64 * 4];
    [target getBytes:data.mutableBytes
          bytesPerRow:64 * 4
           fromRegion:MTLRegionMake2D(0, 0, 64, 64)
          mipmapLevel:0];
    return data;
}

// Fetch one pixel: BGRA8Unorm memory order [B,G,R,A].
static void probePixel(NSData *data, int col, int row,
                       int *B, int *G, int *R, int *A) {
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    const unsigned char *p = bytes + ((NSUInteger)row * 64 + (NSUInteger)col) * 4;
    *B = p[0];
    *G = p[1];
    *R = p[2];
    *A = p[3];
}

// Deterministic probe params: cellSize and cursorSpeed set explicitly (the
// trail jitter is 0.75*cursorSpeed*cellSize); the rest benign.
static struct MatrixStripParams probeParams(float cellSize, float cursorSpeed) {
    struct MatrixStripParams p;
    memset(&p, 0, sizeof(p));
    p.cellSize = cellSize;
    p.cursorSpeed = cursorSpeed;
    p.numGlyphs = 64;
    p.maxCellLife = 5;
    p.cursorLiveProbability = 1;
    p.cursorStaticProbability = 1;
    p.cursorEmptyProbability = 1;
    p.framesPerLivingCellChange = 10;
    p.maxDepth = 250;
    p.minDepth = 40;
    p.maxStrips = 10;
    p.spawnChance = 0.1;
    p.driftSpeed = 1.0;
    p.aspectRatio = 1.0;
    p.minStartY = 0.0;
    p.fogDensity = 0.1;
    p.colorCycleSpeed = 0.05;
    p.colorFallSpeed = 0.02;
    return p;
}

// A strip whose init-time computeQuadVertices leaves first=0 /
// lastVisible=cells for ANY z (init z=-100: minY=-41.42 is below every
// cell bottom, so the lastVisibleCell==-1 fallback never triggers and no
// cell is above maxY).  The quad geometry is then overwritten by hand with
// NDC-space quads; the visible range stays 0..cells.  Erase mode by
// default: one main draw, no trails.
- (MatrixStrip *) probeStripWithCells:(int)cells params:(struct MatrixStripParams)p {
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:cells x:0.0f y:0.0f z:-100.0f params:p];
    XCTAssertNotNil(s, @"probe strip must be created");
    [s setTestCursorDrawing:NO];
    return s;
}

// Write one NDC quad into cell c.  Vertex order matches computeQuadVertices:
// BL, BR, TR, TL.  color: 4 floats; texCoords: 8 floats (u,v per corner).
static void writeProbeQuad(MatrixStrip *s, int c,
                           float x0, float y0, float x1, float y1, float z,
                           const float *color, const float *texCoords) {
    float *qa = s.testQuadArray;
    float *ca = s.testColorArray;
    float *ta = s.testTextureArray;
    XCTAssertNotNil(qa, @"quadArray");
    XCTAssertNotNil(ca, @"colorArray");
    XCTAssertNotNil(ta, @"textureArray");
    float xs[4] = { x0, x1, x1, x0 };
    float ys[4] = { y0, y0, y1, y1 };
    for (int k = 0; k < 4; k++) {
        int v = 4*c + k;
        qa[3*v + 0] = xs[k];
        qa[3*v + 1] = ys[k];
        qa[3*v + 2] = z;
        for (int m = 0; m < 4; m++) { ca[4*v + m] = color[m]; }
        for (int m = 0; m < 2; m++) { ta[2*v + m] = texCoords[2*k + m]; }
    }
}

#pragma mark - Factory

- (void) testDeviceLibraryAndPipeline {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    // Loud asserts — a missing GPU must never silently skip (suite
    // invariant; GLUtilsTests.m context pattern).
    XCTAssertNotNil(engine, @"MetalRenderEngine init failed — no Metal device, library or pipeline");
    XCTAssertNotNil(engine.device, @"MTLCreateSystemDefaultDevice returned nil");
    XCTAssertNotNil(engine.library, @"no Metal library (default.metallib absent AND MatrixMetalShaders.metal not compilable)");
    XCTAssertNotNil(engine.pipelineState, @"pipeline state creation failed");
    // The engine and the shader are coupled by function names — pin both.
    XCTAssertNotNil([engine.library newFunctionWithName:@"matrix_vertex"],
                    @"shader must export matrix_vertex (engine couples by name)");
    XCTAssertNotNil([engine.library newFunctionWithName:@"matrix_fragment"],
                    @"shader must export matrix_fragment (engine couples by name)");
}

#pragma mark - Buffer packing (CPU-side, test seam)

- (void) testPackStripArraysPositions {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // 3 cells at (2, 10, -50), cellSize 1: computeQuadVertices laid out
    // cell i as BL(2, 10-1.02i) BR(3, 10-1.02i) TR(3, 11-1.02i) TL(2, 11-1.02i).
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:3 x:2.0f y:10.0f z:-50.0f
                                                 params:probeParams(1.0f, 1.0f)];
    XCTAssertNotNil(s, @"strip");
    NSUInteger vertexCount = 0;
    float positions[3 * 4 * 4];
    float colors[3 * 4 * 4];
    float texcoords[3 * 4 * 2];
    uint32_t indices[3 * 6];
    [engine packStripArrays:s positions:positions colors:colors texcoords:texcoords
                   indices:indices vertexCount:&vertexCount];
    XCTAssertEqual(vertexCount, 12u, @"3 cells -> 12 vertices");
    // w=1 CPU-expanded on EVERY vertex; xyz verbatim from quadArray.
    for (int v = 0; v < 12; v++) {
        XCTAssertEqualWithAccuracy(positions[4*v + 3], 1.0f, 1e-9, @"vertex %d w must be 1", v);
    }
    XCTAssertEqualWithAccuracy(positions[0], 2.0f, 1e-6, @"v0 x");
    XCTAssertEqualWithAccuracy(positions[1], 10.0f, 1e-6, @"v0 y (cell 0 BL)");
    XCTAssertEqualWithAccuracy(positions[2], -50.0f, 1e-6, @"v0 z");
    XCTAssertEqualWithAccuracy(positions[4], 3.0f, 1e-6, @"v1 x (BR)");
    XCTAssertEqualWithAccuracy(positions[5], 10.0f, 1e-6, @"v1 y");
    XCTAssertEqualWithAccuracy(positions[8], 3.0f, 1e-6, @"v2 x (TR)");
    XCTAssertEqualWithAccuracy(positions[9], 11.0f, 1e-6, @"v2 y (by+size)");
    XCTAssertEqualWithAccuracy(positions[12], 2.0f, 1e-6, @"v3 x (TL)");
    XCTAssertEqualWithAccuracy(positions[13], 11.0f, 1e-6, @"v3 y (TL = by+size)");
    // Cell 1 BL (vertex 4): y = 10 - QUAD_SQUISH_FACTOR*cellSize = 8.98.
    // (1e-4: the source computes by in double then stores float; a
    // copy/transpose bug would be off by ~1.0, not ~1e-7.)
    XCTAssertEqualWithAccuracy(positions[16], 2.0f, 1e-6, @"v4 x");
    XCTAssertEqualWithAccuracy(positions[17], 8.98f, 1e-4, @"v4 y (cell spacing)");
    XCTAssertEqualWithAccuracy(positions[19], 1.0f, 1e-9, @"v4 w");
}

- (void) testPackStripArraysColorsTexcoordsIndices {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    MatrixStrip *s = [self probeStripWithCells:3 params:probeParams(1.0f, 1.0f)];
    // Deterministic pattern into the strip's own arrays; pack must copy
    // colors/texcoords VERBATIM (no reorder, no transform).
    float *ca = s.testColorArray;
    float *ta = s.testTextureArray;
    for (int v = 0; v < 12; v++) {
        for (int m = 0; m < 4; m++) { ca[4*v + m] = 0.25f*(v + 1) + 0.01f*m; }
        for (int m = 0; m < 2; m++) { ta[2*v + m] = 0.125f*(v + 1) + 0.03f*m; }
    }
    NSUInteger vertexCount = 0;
    float positions[3 * 4 * 4];
    float colors[3 * 4 * 4];
    float texcoords[3 * 4 * 2];
    uint32_t indices[3 * 6];
    memset(indices, 0xFF, sizeof(indices));
    [engine packStripArrays:s positions:positions colors:colors texcoords:texcoords
                   indices:indices vertexCount:&vertexCount];
    XCTAssertEqual(vertexCount, 12u, @"vertex count");
    for (int v = 0; v < 12; v++) {
        for (int m = 0; m < 4; m++) {
            XCTAssertEqualWithAccuracy(colors[4*v + m], ca[4*v + m], 1e-9,
                                       @"color verbatim v%d c%d", v, m);
        }
        for (int m = 0; m < 2; m++) {
            XCTAssertEqualWithAccuracy(texcoords[2*v + m], ta[2*v + m], 1e-9,
                                       @"texcoord verbatim v%d c%d", v, m);
        }
    }
    // GL_QUADS -> triangle list: per quad (BL,BR,TR) + (BL,TR,TL).
    uint32_t expected[18] = {
        0, 1, 2, 0, 2, 3,
        4, 5, 6, 4, 6, 7,
        8, 9, 10, 8, 10, 11,
    };
    for (int i = 0; i < 18; i++) {
        XCTAssertEqual(indices[i], expected[i], @"index %d (quad->triangle expansion)", i);
    }
}

#pragma mark - Draw plan (CPU mirror of MatrixStrip's draw logic)

- (void) testDrawPlanGoldenFreshStrip {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Scenario G: 20 cells at (0, 40, -100), cellSize=1, cursorSpeed=1.
    // computeQuadVertices: maxY = 41.42, by_0 = 40 < maxY -> first=0; no
    // cell bottom+size < minY=-41.42 -> lastVisible = cells = 20 (fallback).
    // Fresh strip: cursorPos=1, cursorDrawing=YES -> lastcell=1, count=8.
    struct MatrixStripParams p = probeParams(1.0f, 1.0f);
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:20 x:0.0f y:40.0f z:-100.0f params:p];
    XCTAssertNotNil(s, @"strip");
    XCTAssertEqual([s firstVisibleCell], 0, @"first visible cell");
    XCTAssertEqual([s lastVisibleCell], 20, @"last visible cell (fallback = cells)");
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 4u, @"main draw + 3 trails");
    MetalDrawCall *main = plan[0];
    XCTAssertEqual(main.startVertex, 0u, @"main starts at firstVisibleCell*4");
    XCTAssertEqual(main.vertexCount, 8u, @"main count = (1+1-0)*4");
    XCTAssertFalse(main.usesTrailColor, @"main draw uses the color array");
    XCTAssertEqualWithAccuracy(main.trailYOffset, 0.0f, 1e-9, @"main draw has no Y offset");
    // Trails: jitter = 0.75*cursorSpeed*cellSize = 0.75 (the strip's OWN
    // tweaked params); CUMULATIVE glTranslatef -> +1j/+2j/+3j (NOT i*j).
    float j = 0.75f;
    for (int i = 0; i < 3; i++) {
        MetalDrawCall *t = plan[1 + i];
        XCTAssertEqual(t.startVertex, 4u, @"trail %d starts at 4*cursorPos(1)", i);
        XCTAssertEqual(t.vertexCount, 4u, @"trail %d count", i);
        XCTAssertTrue(t.usesTrailColor, @"trail %d overrides color (color array disabled)", i);
        XCTAssertEqualWithAccuracy(t.trailYOffset, (i + 1) * j, 1e-6,
                                   @"trail %d cumulative offset +%dj", i, i + 1);
        float tenths = 0.1f * i;
        const float *tc = t.trailColor;
        XCTAssertEqualWithAccuracy(tc[0], 1.0f - tenths, 1e-6, @"trail %d r", i);
        XCTAssertEqualWithAccuracy(tc[1], 1.0f - tenths, 1e-6, @"trail %d g", i);
        XCTAssertEqualWithAccuracy(tc[2], 1.0f - tenths, 1e-6, @"trail %d b", i);
        XCTAssertEqualWithAccuracy(tc[3], 0.5f - tenths, 1e-6, @"trail %d a", i);
    }
}

- (void) testDrawPlanSkipAboveScreen {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Scenario X: whole strip above the visible top (y=100, maxY=41.42) ->
    // firstVisibleCell stays -1 -> empty plan, trails skipped too.
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:10 x:0.0f y:100.0f z:-100.0f
                                                 params:probeParams(1.0f, 1.0f)];
    XCTAssertNotNil(s, @"strip");
    XCTAssertEqual([s firstVisibleCell], -1, @"no cell visible -> first stays -1");
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 0u, @"no draws, no trails");
}

- (void) testDrawPlanSkipCountZero {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // count==0 path: y=43, z=-100 (maxY=41.42): by_0=43 and by_1=41.98 are
    // BOTH above the top -> first=2; by_2=40.96 < maxY.  No cell is below
    // the bottom -> lastVisible falls back to cells=10.  Fresh cursor
    // (cursorPos=1, drawing) -> lastcell=1 -> count=(1+1-2)*4 = 0 -> skip,
    // and the trail block is skipped as well (GL returns before it).
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:10 x:0.0f y:43.0f z:-100.0f
                                                 params:probeParams(1.0f, 1.0f)];
    XCTAssertNotNil(s, @"strip");
    XCTAssertEqual([s firstVisibleCell], 2, @"cells 0-1 above the visible top");
    XCTAssertEqual([s lastVisibleCell], 10, @"no cell below the bottom -> fallback");
    XCTAssertEqual([s cursorPos], 1, @"fresh cursor");
    XCTAssertTrue([s cursorDrawing], @"fresh strip draws");
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 0u, @"count==0 skip includes the trails");
}

- (void) testDrawPlanNegativeCountTrailsOnly {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Negative count is reachable (cursor above the first visible cell):
    // y=44 -> first=3, cursorPos=1 -> count=(1+1-3)*4 = -4.  GL passes the
    // negative GLsizei to glDrawArrays -> GL_INVALID_VALUE, NOTHING drawn,
    // but the trail block still runs.  The engine must mirror that: no
    // main draw, 3 trail draws — and must NOT cast -4 to NSUInteger (that
    // would allocate a bogus giant range instead).
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:10 x:0.0f y:44.0f z:-100.0f
                                                 params:probeParams(1.0f, 1.0f)];
    XCTAssertNotNil(s, @"strip");
    XCTAssertEqual([s firstVisibleCell], 3, @"cells 0-2 above the visible top");
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 3u, @"main draw skipped, trails still drawn");
    for (int i = 0; i < 3; i++) {
        MetalDrawCall *t = plan[i];
        XCTAssertEqual(t.startVertex, 4u, @"trail %d at 4*cursorPos(1)", i);
        XCTAssertEqual(t.vertexCount, 4u, @"trail %d count", i);
        XCTAssertTrue(t.usesTrailColor, @"trail %d", i);
    }
}

- (void) testDrawPlanEraseMode {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Scenario E: erase mode -> lastcell = stripSize-1 = 19 (clamped by
    // lastVisible=20), count = 20*4 = 80, ONE call, no trails.
    struct MatrixStripParams p = probeParams(1.0f, 1.0f);
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:20 x:0.0f y:40.0f z:-100.0f params:p];
    XCTAssertNotNil(s, @"strip");
    [s setTestCursorDrawing:NO];
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 1u, @"erase mode: single draw, no trails");
    MetalDrawCall *main = plan[0];
    XCTAssertEqual(main.startVertex, 0u, @"erase main start");
    XCTAssertEqual(main.vertexCount, 80u, @"erase count = (1+19-0)*4");
    XCTAssertFalse(main.usesTrailColor, @"erase main uses the color array");
}

- (void) testDrawPlanTrailJitterGolden {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Scenario J: the strip's OWN tweaked cursorSpeed (2.0, not the default)
    // drives the jitter — pins the classic cumulative-translation
    // off-by-one: offsets are +1j/+2j/+3j = {1.5, 3.0, 4.5}, NOT i*j =
    // {0, 1.5, 3.0}.  jitter = 0.75*2.0*1.0 = 1.5.
    struct MatrixStripParams p = probeParams(1.0f, 2.0f);
    MatrixStrip *s = [[MatrixStrip alloc] initWithCells:20 x:0.0f y:40.0f z:-100.0f params:p];
    XCTAssertNotNil(s, @"strip");
    XCTAssertEqualWithAccuracy([s stripParams].cursorSpeed, 2.0f, 1e-6, @"params stored");
    NSArray <MetalDrawCall *> *plan = [engine drawPlanForStrip:s];
    XCTAssertEqual(plan.count, 4u, @"main + 3 trails");
    float j = 1.5f;
    for (int i = 0; i < 3; i++) {
        MetalDrawCall *t = plan[1 + i];
        XCTAssertEqualWithAccuracy(t.trailYOffset, (i + 1) * j, 1e-6,
                                   @"trail %d offset +%dj (cumulative, jitter from strip params)", i, i + 1);
        // The off-by-one trap: i*j would put trail 0 at offset 0.
        if (i == 0) {
            XCTAssertGreaterThan(t.trailYOffset, 0.0f, @"trail 0 must be at +1j, not i*j=0");
        }
    }
}

#pragma mark - MVP verbatim upload

- (void) testMvpBufferUploadedVerbatim {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // The exact matrix MatrixView.renderStrips: builds — compared against
    // what the engine uploaded (memcmp), never hardcoded numbers.
    GLKMatrix4 mvp = GLKMatrix4MakePerspective(FIELD_OF_VIEW * PI / 180.0, 1.5,
                                               CLIP_NEAR, CLIP_FAR);
    // Empty strip array: encodeStrips still uploads the MVP (and would
    // LogError on a nil glyph texture — bind a dummy to keep output clean).
    id<MTLTexture> dummy = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    [self renderProbeStrips:@[] texture:dummy mvp:mvp.m
                   fogStart:CLIP_NEAR fogEnd:CLIP_FAR * 1.2 fogEnabled:NO
            fogDistanceMode:0];
    id<MTLBuffer> buf = engine.lastMvpBuffer;
    XCTAssertNotNil(buf, @"encodeStrips must upload the MVP buffer");
    XCTAssertEqual(buf.length, 64u, @"MVP is 64 bytes (16 floats)");
    XCTAssertEqual(memcmp(buf.contents, mvp.m, 64), 0,
                   @"MVP uploaded VERBATIM (GLKit column-major == MSL float4x4; no transpose)");
}

// The MVP lives in a ring of 3 sets, rotated per frame — a single persistent
// buffer raced the GPU's reads of in-flight frames N-1/N-2 (CAMetalLayer
// default maximumDrawableCount 3).  Three consecutive encodes must land in
// three DISTINCT sets, and the fourth must wrap to the first.
- (void) testMvpBufferRotatesPerFrame {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    id<MTLTexture> dummy = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    GLKMatrix4 mvp = GLKMatrix4MakePerspective(FIELD_OF_VIEW * PI / 180.0, 1.5,
                                               CLIP_NEAR, CLIP_FAR);
    id<MTLBuffer> seen[4] = {nil, nil, nil, nil};
    for (int f = 0; f < 4; f++) {
        [self renderProbeStrips:@[] texture:dummy mvp:mvp.m
                       fogStart:CLIP_NEAR fogEnd:CLIP_FAR * 1.2 fogEnabled:NO
                fogDistanceMode:0];
        XCTAssertNotNil(engine.lastMvpBuffer, @"frame %d uploaded an MVP", f);
        seen[f] = engine.lastMvpBuffer;
        // Distinctness only holds for the first 3 frames; frame 4 wraps.
        if (f < 3) {
            for (int g = 0; g < f; g++) {
                XCTAssertNotEqualObjects(seen[f], seen[g],
                                         @"frames %d and %d must use distinct MVP sets", g, f);
            }
        }
    }
    XCTAssertEqualObjects(seen[3], seen[0],
                          @"the 4th frame must wrap to set 0 (ring of 3)");
}

#pragma mark - GPU probes (offscreen BGRA8, identity MVP unless noted)
//
// Golden derivations (tolerances ±1-2/255 cover float->8-bit rounding —
// the GL path ran 16-bit color + 8-bit alpha, Metal BGRA8):
// - Blend over the (0,0,0,0) clear: out = src.rgb*src.a, out.a = src.a².
// - BGRA8Unorm getBytes memory order is [B,G,R,A]; row 0 = top = NDC y=+1.
//
// NEGATIVE-NDC-Z QUIRK (this environment only): offscreen
// BGRA8 rendering rasterizes ONLY z >= 0 — z-sweep proof: +0.9/+0.4/0.0
// draw, -0.05 and below do not; the boundary is exactly 0; an explicit
// viewport (znear=-1, zfar=1) does NOT change it (clip-volume level, not
// viewport).  All probe geometry below therefore uses POSITIVE z; the
// shading under test (modulate/alpha-test/blend/fog/trail) is z-independent
// so the goldens are unchanged.  Note: the real MVP (near=40, far=250)
// maps z_view in (-69,-40) to NDC z<0 (~14% of the scene depth range) —
// if this quirk ever extended to drawable presentation, near strips would
// vanish.  Fog goldens
// use mode 1 (|eye_pos|) because mode 0 (-z_eye) yields d<0 for positive-z
// geometry -> f clamps to 1 everywhere (no effect, indistinguishable).

- (void) testGpuProbeModulateGolden {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // 1x1 texel I=128 -> texel (0.50196 x4).  Color (1, 0.5, 0.25, 1):
    // MODULATE src = (0.50196, 0.25098, 0.12549, 0.50196); alpha test
    // 0.50196 >= 0.0625 keeps; blend over clear: out = src*src.a =
    // (0.25196, 0.12598, 0.06299, 0.25196) -> bytes R64 G32 B16 A64.
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 128 } count:1];
    MatrixStrip *s = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
    const float color[4]  = { 1.0f, 0.5f, 0.25f, 1.0f };
    const float tc[8]     = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    writeProbeQuad(s, 0, -1.0f, -1.0f, 1.0f, 1.0f, 0.5f, color, tc);
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:40.0f fogEnd:300.0f fogEnabled:NO
                        fogDistanceMode:0];
    int B, G, R, A;
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 64.0, 2.0, @"modulate R (texel 128/255 * color 1.0, blended)");
    XCTAssertEqualWithAccuracy(G, 32.0, 2.0, @"modulate G (texel * color 0.5, blended)");
    XCTAssertEqualWithAccuracy(B, 16.0, 2.0, @"modulate B (texel * color 0.25, blended)");
    XCTAssertEqualWithAccuracy(A, 64.0, 2.0, @"modulate A (tex.a * color.a = 0.50196, squared by blend)");
}

- (void) testGpuProbeAlphaTestBoundary {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // 4x1 texels I = {0, 15, 16, 32}/255, color (1,1,1,1) -> combined a =
    // I/255.  GL_GEQUAL 0.0625 (= 16/256): 0 and 15/255=0.0588 discard;
    // 16/255=0.0627 and 32/255=0.1255 keep.  Kept fragments blend over the
    // clear: out = (I/255)² -> I=16: 1.006 -> byte 1; I=32: 4.016 -> byte 4.
    // The 15-vs-16 pair pins the quantization boundary exactly.
    const unsigned char intensities[4] = { 0, 15, 16, 32 };
    id<MTLTexture> tex = [self intensityTexture:intensities count:4];
    MatrixStrip *s = [self probeStripWithCells:4 params:probeParams(1.0f, 1.0f)];
    const float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    for (int i = 0; i < 4; i++) {
        float u = (i + 0.5f) / 4.0f; // texel center — no inter-texel blending
        const float tc[8] = { u, 0.5f, u, 0.5f, u, 0.5f, u, 0.5f };
        writeProbeQuad(s, i, -1.0f + 0.5f*i, -1.0f, -0.5f + 0.5f*i, 1.0f, 0.5f, color, tc);
    }
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:40.0f fogEnd:300.0f fogEnabled:NO
                        fogDistanceMode:0];
    int B, G, R, A;
    // Quad 0 (I=0): discarded.
    probePixel(px, 8, 32, &B, &G, &R, &A);
    XCTAssertEqual(R, 0, @"I=0 must discard");
    XCTAssertEqual(A, 0, @"I=0 discard leaves the clear");
    // Quad 1 (I=15): 0.0588 < 0.0625 — discarded.
    probePixel(px, 24, 32, &B, &G, &R, &A);
    XCTAssertEqual(R, 0, @"I=15 (0.0588) must discard — below GL_GEQUAL 0.0625");
    // Quad 2 (I=16): 0.0627 >= 0.0625 — kept, out = (16/255)² = 1.006 -> 1.
    probePixel(px, 40, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 1.0, 1.0, @"I=16 (0.0627) must keep — boundary");
    XCTAssertEqualWithAccuracy(A, 1.0, 1.0, @"I=16 kept alpha");
    // Quad 3 (I=32): kept, out = (32/255)² = 4.016 -> 4.
    probePixel(px, 56, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 4.0, 1.0, @"I=32 kept, blended");
    XCTAssertEqualWithAccuracy(A, 4.0, 1.0, @"I=32 kept alpha");
}

- (void) testGpuProbeAlphaTestCombined {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Pins the alpha-test contract: the test sees the COMBINED alpha
    // (tex.a * color.a), not texel.a alone.
    // Background: white texel (I=255), color (0.5,0.5,0.5,1) -> a=1 keeps,
    // out = 0.5 -> byte 127/128.  Overlay: texel I=16 (a=0.0627), color
    // (1,1,1,0.5) -> COMBINED a = 0.0314 < 0.0625 -> DISCARD.  A
    // texel.a-only test would keep it (0.0627 >= 0.0625) and blend ~3% of
    // (0.0627,0.0627,0.0627) onto the background -> byte ~124, outside
    // 128±2.
    const unsigned char intensities[2] = { 255, 16 };
    id<MTLTexture> tex = [self intensityTexture:intensities count:2];
    MatrixStrip *s = [self probeStripWithCells:2 params:probeParams(1.0f, 1.0f)];
    const float bgColor[4]    = { 0.5f, 0.5f, 0.5f, 1.0f };
    const float overlayColor[4] = { 1.0f, 1.0f, 1.0f, 0.5f };
    const float bgTC[8]  = { 0.25f, 0.5f, 0.25f, 0.5f, 0.25f, 0.5f, 0.25f, 0.5f };
    const float ovTC[8]  = { 0.75f, 0.5f, 0.75f, 0.5f, 0.75f, 0.5f, 0.75f, 0.5f };
    writeProbeQuad(s, 0, -1.0f, -1.0f, 1.0f, 1.0f, 0.6f, bgColor, bgTC);
    writeProbeQuad(s, 1, -1.0f, -1.0f, 1.0f, 1.0f, 0.4f, overlayColor, ovTC);
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:40.0f fogEnd:300.0f fogEnabled:NO
                        fogDistanceMode:0];
    int B, G, R, A;
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 128.0, 2.0, @"combined-alpha overlay must DISCARD (background unchanged)");
    XCTAssertEqualWithAccuracy(G, 128.0, 2.0, @"combined-alpha overlay must DISCARD");
    XCTAssertEqualWithAccuracy(B, 128.0, 2.0, @"combined-alpha overlay must DISCARD");
    XCTAssertEqualWithAccuracy(A, 255.0, 2.0, @"background alpha intact");
}

- (void) testGpuProbeBlendGolden {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Two full-screen quads, ARRAY order (painter's — no depth test): back
    // red (1,0,0,0.5) then front green (0,1,0,0.5), white texel (a=1).
    // Back over clear:  (0.5, 0, 0, 0.25).  Front over that:
    // rgb = 0.5*(0,1,0) + 0.5*(0.5,0,0) = (0.25, 0.5, 0); a = 0.5*0.5 +
    // 0.5*0.25 = 0.375 -> bytes R64 G128 B0 A96 (SRC_ALPHA/ONE_MINUS_SRC_ALPHA
    // on ALL components, like glBlendFunc).
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    MatrixStrip *s = [self probeStripWithCells:2 params:probeParams(1.0f, 1.0f)];
    const float back[4]  = { 1.0f, 0.0f, 0.0f, 0.5f };
    const float front[4] = { 0.0f, 1.0f, 0.0f, 0.5f };
    const float tc[8] = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    writeProbeQuad(s, 0, -1.0f, -1.0f, 1.0f, 1.0f, 0.6f, back, tc);
    writeProbeQuad(s, 1, -1.0f, -1.0f, 1.0f, 1.0f, 0.4f, front, tc);
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:40.0f fogEnd:300.0f fogEnabled:NO
                        fogDistanceMode:0];
    int B, G, R, A;
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 64.0, 2.0, @"blend R (front green leaves 50% of back red)");
    XCTAssertEqualWithAccuracy(G, 128.0, 2.0, @"blend G");
    XCTAssertEqualWithAccuracy(B, 0.0, 1.0, @"blend B");
    XCTAssertEqualWithAccuracy(A, 96.0, 2.0, @"blend A (0.375*255) — alpha blends too");
}

- (void) testGpuProbeFogGolden {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Fog GL_LINEAR toward black, start=0.25 end=0.75, MODE 1 (|eye_pos| —
    // see the section-header quirk note: mode 0 (-z_eye) yields d<0 for the
    // positive-z geometry this environment requires, clamping f to 1
    // everywhere, i.e. indistinguishable from fog-off).
    // fogDistance is computed PER VERTEX and interpolated (GL fog semantics,
    // mirrored by the shader) — |eye| is NOT linear, so a full-screen quad
    // would give every corner |eye| = sqrt(2+z²) >= 1.414 > fogEnd (f=0
    // everywhere, no depth discrimination).  Use a SMALL quad (+-0.02 ndc
    // around the probe pixel) instead: all four vertices share
    // |eye| = sqrt(0.0008 + z²) ~= z, so the interpolation is constant and
    // the center probe (32,32 — inside the quad; its pixel center ndc is
    // only ±0.0156) sees d ~= z:
    //   z=+0.15 -> d=0.1526 -> f = clamp((0.75-d)/0.5) = 1.0   -> rgb 255
    //   z=+0.5  -> d=0.5008 -> f = 0.4984                      -> rgb 127
    //   z=+0.9  -> d=0.9004 -> f < 0 -> 0                      -> rgb 0
    // White texel (I=255), white color -> src (1,1,1,1).  ALPHA UNCHANGED
    // throughout (GL fog touches RGB only): out.a = 255 (src.a=1 blended
    // over the (0,0,0,0) clear).
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    const float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    const float tc[8] = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    const float depths[3] = { 0.15f, 0.5f, 0.9f };
    const float expectedR[3] = { 255.0f, 127.0f, 0.0f };
    for (int i = 0; i < 3; i++) {
        MatrixStrip *s = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
        writeProbeQuad(s, 0, -0.02f, -0.02f, 0.02f, 0.02f, depths[i], color, tc);
        NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                                   fogStart:0.25f fogEnd:0.75f fogEnabled:YES
                            fogDistanceMode:1];
        int B, G, R, A;
        probePixel(px, 32, 32, &B, &G, &R, &A);
        XCTAssertEqualWithAccuracy(R, expectedR[i], 2.0,
                                   @"fog z=+%.2f: rgb *= f", depths[i]);
        XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"fog never touches alpha");
    }
    // Fog OFF (the slider's ONLY effect — density is inert under GL_LINEAR):
    // the beyond-end depth renders unmodified.
    MatrixStrip *s = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
    writeProbeQuad(s, 0, -0.02f, -0.02f, 0.02f, 0.02f, 0.9f, color, tc);
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:0.25f fogEnd:0.75f fogEnabled:NO
                        fogDistanceMode:1];
    int B, G, R, A;
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 255.0, 1.0, @"fog disabled: rgb unmodified");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"fog disabled: alpha");
}

- (void) testGpuProbeFogDistanceMode {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // Fog-distance-mode discriminator: the same scene must give DIFFERENT
    // results under -z_eye (mode 0, default) and |eye_pos| (mode 1) — the
    // two modes pinned empirically against each other.  Full-screen
    // white quad at z=+0.5 (positive — see the section-header quirk note).
    // fogDistance is per-vertex + interpolated (GL semantics; |eye| is not
    // linear — see testGpuProbeFogGolden for the small-quad design that
    // pins mid-range factors).  Here every corner of the full-screen quad
    // has |eye| = sqrt(1+1+0.25) = 1.5 (constant across the quad):
    // - mode 0: d = -z_eye = -0.5 -> f = clamp((0.75+0.5)/0.5) = 1 -> 255
    //     (center (32,32) AND corner (60,3), ndc (0.890625, 0.890625))
    // - mode 1: d = 1.5 -> f = (0.75-1.5)/0.5 < 0 -> 0 -> rgb 0
    // 255 vs 0 is the maximal discrimination; testGpuProbeFogGolden pins
    // the mid-range (f~=0.5) side of mode 1.
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    MatrixStrip *s = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
    const float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    const float tc[8] = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    writeProbeQuad(s, 0, -1.0f, -1.0f, 1.0f, 1.0f, 0.5f, color, tc);
    int B, G, R, A;
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:0.25f fogEnd:0.75f fogEnabled:YES
                        fogDistanceMode:0];
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 255.0, 1.0, @"mode 0 (-z_eye): d=-0.5 -> f=1 at center");
    probePixel(px, 60, 3, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 255.0, 1.0, @"mode 0: d=-0.5 -> f=1 at corner");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"mode 0 alpha unchanged");
    px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                       fogStart:0.25f fogEnd:0.75f fogEnabled:YES
                fogDistanceMode:1];
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 0.0, 1.0, @"mode 1 (|eye_pos|): d=1.5 -> f=0 at center");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"mode 1 alpha unchanged");
    probePixel(px, 60, 3, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 0.0, 1.0, @"mode 1: d=1.5 -> f=0 at corner — modes must differ");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"mode 1 corner alpha unchanged");
}

// Regression pin for the 2026-12-15 fog bug: fog distance must come from
// EYE space (the GL path's modelview was the IDENTITY — P was loaded into
// GL_PROJECTION, then MODELVIEW reset, so eye space == model space), NOT
// clip space (mvp*pos).  With the
// shipping perspective MVP, -clip.z is at/below CLIP_NEAR for every
// in-frustum vertex, so a clip-space fog distance clamps f to 1 everywhere
// and fog is invisible.  The identity-MVP fog goldens above cannot see this
// (clip == eye there); this test uses the REAL shipping projection over
// model-space geometry.  Scene: white quad (texel I=255, color 1,1,1,1) at
// z=-200 spanning +-40 model units — the frustum half-width at 200 (aspect
// 1, 45° fovy) is 200*tan(22.5°) ≈ 82.8, so the quad covers NDC ±0.48
// (center pixel safe).  Constant z across the quad → fogDistance constant
// → no interpolation ambiguity.  Fog GL_LINEAR toward black, shipping
// start/end (40/300):
//   mode 0 (-z_eye):  d = 200 -> f = (300-200)/260 = 0.3846 -> R ~= 98
//   fog OFF:                         R = 255
//   (buggy clip-space variant: d = -181 -> f clamps to 1 -> R = 255 ON)
- (void) testGpuProbeFogGoldenPerspectiveMvp {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    GLKMatrix4 projection = GLKMatrix4MakePerspective(FIELD_OF_VIEW * PI / 180.0,
                                                      1.0, CLIP_NEAR, CLIP_FAR);
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    const float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
    const float tc[8] = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    MatrixStrip *s = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
    writeProbeQuad(s, 0, -40.0f, -40.0f, 40.0f, 40.0f, -200.0f, color, tc);
    int B, G, R, A;
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:projection.m
                               fogStart:CLIP_NEAR fogEnd:CLIP_FAR * 1.2 fogEnabled:YES
                        fogDistanceMode:0];
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 98.0, 4.0,
        @"fog ON at z=-200: eye-space d=200 -> f=(300-200)/260 -> rgb *= 0.3846 (a clip-space distance would clamp f to 1 and leave R=255)");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"fog never touches alpha");
    // Fog OFF control: same geometry, same MVP, unmodified.
    MatrixStrip *s2 = [self probeStripWithCells:1 params:probeParams(1.0f, 1.0f)];
    writeProbeQuad(s2, 0, -40.0f, -40.0f, 40.0f, 40.0f, -200.0f, color, tc);
    px = [self renderProbeStrips:@[s2] texture:tex mvp:projection.m
                      fogStart:CLIP_NEAR fogEnd:CLIP_FAR * 1.2 fogEnabled:NO
               fogDistanceMode:0];
    probePixel(px, 32, 32, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 255.0, 1.0, @"fog OFF: rgb unmodified");
    XCTAssertEqualWithAccuracy(A, 255.0, 1.0, @"fog OFF: alpha");
}

- (void) testGpuProbeTrailGolden {
    MetalRenderEngine *engine = [MetalRenderEngineTests sharedEngine];
    XCTAssertNotNil(engine, @"engine");
    // End-to-end trail integration: 2-cell strip, cursorPos=1 (fresh),
    // cursorDrawing=YES, jitter = 0.75*cursorSpeed(0.5)*cellSize(1.0) =
    // 0.375.  Both cells' colors are (1,1,1,0) -> combined alpha 0 -> the
    // MAIN draw discards everywhere; only the 3 trail draws (constant
    // colors, cumulative +1j/+2j/+3j Y offsets in MODEL space) paint.
    // Cell quad band y ∈ [-0.9,-0.4] -> trail bands [-0.525,-0.025],
    // [-0.15,0.35], [0.225,0.725].  White texel, fog off.  Blend over
    // clear: out = src*src.a:
    //   trail0 (1,1,1,0.5) -> (0.5,0.5,0.5,0.25)  -> 128,128,128,64
    //   trail1 (0.9,0.9,0.9,0.4) -> (0.36,...,0.16) -> 92,92,92,41
    //   trail2 (0.8,0.8,0.8,0.3) -> (0.24,...,0.09) -> 61,61,61,23
    id<MTLTexture> tex = [self intensityTexture:(const unsigned char []){ 255 } count:1];
    MatrixStrip *s = [self probeStripWithCells:2 params:probeParams(1.0f, 0.5f)];
    [s setTestCursorDrawing:YES]; // fresh strips draw; trails need this
    XCTAssertEqual([s cursorPos], 1, @"fresh cursor position");
    const float color[4] = { 1.0f, 1.0f, 1.0f, 0.0f }; // alpha 0 -> main discards
    const float tc[8] = { 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f };
    writeProbeQuad(s, 0, -1.0f, -0.9f, 1.0f, -0.4f, 0.5f, color, tc);
    writeProbeQuad(s, 1, -1.0f, -0.9f, 1.0f, -0.4f, 0.5f, color, tc);
    NSData *px = [self renderProbeStrips:@[s] texture:tex mvp:kIdentityMVP
                               fogStart:40.0f fogEnd:300.0f fogEnabled:NO
                        fogDistanceMode:0];
    int B, G, R, A;
    // Main-draw-only region (below trail0): combined alpha 0 -> discard.
    probePixel(px, 32, 54, &B, &G, &R, &A); // ndcY = -0.703
    XCTAssertEqual(R, 0, @"main draw with color alpha 0 must discard (combined alpha test)");
    XCTAssertEqual(A, 0, @"discard leaves the clear");
    // Trail 0 only: y = -0.359 ∈ [-0.525,-0.025], outside trail1/trail2.
    probePixel(px, 32, 43, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 128.0, 2.0, @"trail0 (1.0, a0.5) blended");
    XCTAssertEqualWithAccuracy(G, 128.0, 2.0, @"trail0 g");
    XCTAssertEqualWithAccuracy(B, 128.0, 2.0, @"trail0 b");
    XCTAssertEqualWithAccuracy(A, 64.0, 2.0, @"trail0 a (0.25*255)");
    // Trail 1 only: y = 0.078 ∈ (-0.025, 0.225).
    probePixel(px, 32, 29, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 92.0, 2.0, @"trail1 (0.9, a0.4) blended");
    XCTAssertEqualWithAccuracy(A, 41.0, 2.0, @"trail1 a (0.16*255)");
    // Trail 2 only: y = 0.484 ∈ (0.35, 0.725).
    probePixel(px, 32, 16, &B, &G, &R, &A);
    XCTAssertEqualWithAccuracy(R, 61.0, 2.0, @"trail2 (0.8, a0.3) blended");
    XCTAssertEqualWithAccuracy(G, 61.0, 2.0, @"trail2 g");
    XCTAssertEqualWithAccuracy(B, 61.0, 2.0, @"trail2 b");
    XCTAssertEqualWithAccuracy(A, 23.0, 2.0, @"trail2 a (0.09*255)");
}

@end