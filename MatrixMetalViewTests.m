//
//  MatrixMetalViewTests.m
//  RedPill — MatrixMetalView test implementation
//
//  Environment facts these tests rely on (all probe-verified 2026-12-11,
//  Darwin 27.2.0 / Xcode 27.2 SDK): MTKView's layer IS a CAMetalLayer even
//  windowless; the layer's nextDrawable works headless (drawable texture =
//  BGRA8Unorm); a manual render pass + presentDrawable + commit completes;
//  a zero-frame view yields drawableSize 0×0 and a nil drawable; MTKView
//  with a nil device returns a live instance.  MTKView in this SDK declares
//  and responds to NEITHER nextDrawable NOR presentDrawable — the drawable
//  source is the view's CAMetalLayer (see MatrixMetalView.h).
//

#import "MatrixMetalViewTests.h"
#import "MatrixMetalView.h"
#import "MetalRenderEngine.h"
#import "MetalGlyphTexture.h"
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>

// Identity MVP — 16 floats = 64 bytes, exactly what encodeStrips uploads
// verbatim (newBufferWithBytes:length:64 — the engine header's "64 floats"
// comment is a typo; the buffer is 64 BYTES).  The view tests only need
// the upload to HAPPEN (the lastMvpBuffer seam); pixel correctness is the
// engine tests' job.
static const float kIdentityMVP[16] = {
    1, 0, 0, 0,
    0, 1, 0, 0,
    0, 0, 1, 0,
    0, 0, 0, 1
};

// Counting subclass — the plan's draw-semantics probe, made permanent.
// drawRect: counts EVERY invocation (automatic or manual) before the
// NO-OP super call; renderFrame counts manual draws.  The quiet-probe
// test asserts autoDrawRectCount stays 0 across a ~1s runloop spin:
// paused + enableSetNeedsDisplay=NO + the NO-OP drawRect: override mean
// MTKView's internal machinery must never drive a frame — and even if it
// tried, the NO-OP consumes no drawable and renders nothing.
@interface MatrixMetalViewProbe : MatrixMetalView
@property (nonatomic) NSUInteger autoDrawRectCount;
@property (nonatomic) NSUInteger manualRenderCount;
@end

@implementation MatrixMetalViewProbe

- (void)drawRect:(NSRect)dirtyRect
{
    self.autoDrawRectCount++;
    [super drawRect:dirtyRect];
}

- (void)renderFrameWithStrips:(NSArray <MatrixStrip *> *)strips
                          mvp:(const float *)mvp64
                     fogStart:(float)fogStart
                       fogEnd:(float)fogEnd
                   fogEnabled:(BOOL)fogEnabled
             fogDistanceMode:(int)fogDistanceMode
{
    self.manualRenderCount++;
    [super renderFrameWithStrips:strips
                             mvp:mvp64
                        fogStart:fogStart
                          fogEnd:fogEnd
                      fogEnabled:fogEnabled
                fogDistanceMode:fogDistanceMode];
}

@end

@implementation MatrixMetalViewTests

// 1. Configuration pin: real frame (never NSZeroRect — an MTKView zero
// frame yields zero-size drawables forever), defensive draw shutdown,
// format pinned to the PSO attachment, engine/device present LOUDLY
// (no GPU must never silently skip — suite invariant).
- (void)testViewConfiguration
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    XCTAssertNotNil(view, @"initWithFrame: never returns nil (deliberate divergence from the GL path's nil return)");
    XCTAssertNotNil(view.device, @"no Metal device must never silently pass (suite invariant)");
    XCTAssertNotNil(view.engine, @"engine must exist with a real device (loud)");
    XCTAssertTrue(view.isPaused, @"paused must be YES (defensive draw shutdown)");
    XCTAssertFalse(view.enableSetNeedsDisplay, @"enableSetNeedsDisplay must be NO");
    XCTAssertEqual(view.colorPixelFormat, MTLPixelFormatBGRA8Unorm, @"drawable format pinned to the engine PSO's color attachment");
    XCTAssertTrue(NSEqualRects(view.frame, NSMakeRect(0, 0, 320, 240)), @"frame must be the REAL frame — never NSZeroRect");
}

// 2. The drawRect: NO-OP, pinned twice:
// structural — MatrixMetalView overrides drawRect: with its OWN IMP (not
// MTKView's/NSView's); behavioral — a direct drawRect: call renders
// NOTHING (no drawable consumed, no encode; the lastMvpBuffer seam stays
// nil).  The engine assert makes the behavioral half meaningful (with a
// nil engine the nil check would be trivially true).
- (void)testDrawRectIsOwnNoOpOverride
{
    Method own = class_getInstanceMethod([MatrixMetalView class], @selector(drawRect:));
    Method base = class_getInstanceMethod([MTKView class], @selector(drawRect:));
    XCTAssertNotNil(own, @"MatrixMetalView must implement drawRect: itself");
    XCTAssertNotNil(base, @"baseline drawRect: must resolve (MTKView or NSView)");
    XCTAssertTrue(method_getImplementation(own) != method_getImplementation(base),
                  @"drawRect: IMP must differ from the superclass implementation");

    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    XCTAssertNotNil(view.engine, @"engine must exist for this test to be meaningful");
    XCTAssertNil(view.engine.lastMvpBuffer, @"no encode before any draw");
    [view drawRect:NSMakeRect(0, 0, 10, 10)];
    XCTAssertNil(view.engine.lastMvpBuffer, @"drawRect: is a NO-OP — no drawable, no encode");
}

// 3. Zero-size safety: NSZeroRect frame → drawableSize 0×0 → renderFrame
// skips SILENTLY (transient state by design; the persistent case is the
// nil-drawable guard's job).  No crash, no encode, view alive.
- (void)testRenderFrameZeroSizeSafe
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSZeroRect];
    XCTAssertNotNil(view, @"zero-frame init must still return a live view");
    XCTAssertNotNil(view.engine, @"engine exists (real device)");
    XCTAssertNil(view.engine.lastMvpBuffer, @"no encode before any draw");
    [view renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    XCTAssertNil(view.engine.lastMvpBuffer, @"zero-size guard must skip the frame (silent by design)");
}

// 4. Nil-device safety (TEST SEAM): the view stays ALIVE — a deliberate
// small divergence from the GL path's pixel-format-failure nil return
// (see MatrixMetalView.h) — with no engine, and renderFrame LogErrors and
// returns.  No crash is the assertion.
- (void)testNilDeviceRenderFrameSafe
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240) device:nil];
    XCTAssertNotNil(view, @"nil device must NOT nil the view");
    XCTAssertNil(view.device, @"device stays nil");
    XCTAssertNil(view.engine, @"no engine without a device");
    [view renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    // Reaching here without a crash IS the assertion (renderFrame
    // LogErrors and returns on the nil-engine guard).
}

// 5. The full manual path, windowless: CAMetalLayer drawable → manual
// render pass descriptor → engine encode → present.  encodeStrips sets
// lastMvpBuffer AFTER its encoder/mvp guards, and renderFrame only reaches
// encodeStrips when the drawable is non-nil — so a non-nil lastMvpBuffer
// proves the WHOLE chain ran (drawable acquired + descriptor + command
// buffer + encoder + encode).  The glyph atlas is the real Glyphs.png via
// MetalGlyphTexture (the engine's nil-glyphTexture guard would LogError
// otherwise — this is the configuration the saver runs).
- (void)testRenderFrameHeadlessFullpath
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    XCTAssertNotNil(view.device, @"no Metal device must never silently pass (suite invariant)");
    XCTAssertNotNil(view.engine, @"engine must exist (loud)");
    MetalGlyphTexture *gt = [[MetalGlyphTexture alloc] initWithDevice:view.device];
    XCTAssertTrue([gt loadFromFile:@"Glyphs.png"], @"glyph atlas must load (loud — repo dir precedent)");
    view.engine.glyphTexture = gt.texture;
    XCTAssertNil(view.engine.lastMvpBuffer, @"no encode before any draw");
    [view renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    XCTAssertNotNil(view.engine.lastMvpBuffer, @"full path must run: drawable → descriptor → encode");
}

// 6. Frame/resize propagation: exact frames at both sizes, non-zero
// drawableSize with a real frame, and a working render AFTER a resize
// (windowless — drawableSize may lag stale-nonzero; the guard still
// passes either way; a zero drawableSize here would mean a layout bug).
- (void)testFrameAndResize
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 640, 480)];
    XCTAssertNotNil(view, @"view must exist");
    XCTAssertTrue(NSEqualRects(view.frame, NSMakeRect(0, 0, 640, 480)), @"exact frame at init");
    XCTAssertGreaterThan(view.drawableSize.width, 0.0, @"drawableSize must be non-zero with a real frame");
    XCTAssertGreaterThan(view.drawableSize.height, 0.0, @"drawableSize must be non-zero with a real frame");
    [view setFrameSize:NSMakeSize(320, 200)];
    XCTAssertTrue(NSEqualRects(view.frame, NSMakeRect(0, 0, 320, 200)), @"frame must track the resize exactly");
    XCTAssertNil(view.engine.lastMvpBuffer, @"no encode before any draw");
    [view renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    XCTAssertNotNil(view.engine.lastMvpBuffer, @"render must work after resize");
}

// 7. The plan's draw-semantics probe, made permanent: an offscreen,
// NEVER-ordered-front windowed instance must never be driven
// automatically — across a ~1s runloop spin autoDrawRectCount stays 0
// (MTKView's garbled `paused` docs claim paused=TRUE drives drawRect: on
// an internal timer; whatever the real behavior, our contract says
// NOTHING renders automatically).  Manual renderFrames still draw
// (count == 3) and still trigger no automatic draws.
- (void)testDisplayLinkStaysQuiet
{
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 320, 240)
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    XCTAssertNotNil(win, @"offscreen window creation");
    MatrixMetalViewProbe *probe = [[MatrixMetalViewProbe alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    XCTAssertNotNil(probe.engine, @"engine must exist (loud)");
    [win setContentView:probe];
    // NEVER orderFront — the window stays offscreen and deferred.
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while ([deadline timeIntervalSinceNow] > 0.0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    XCTAssertEqual(probe.autoDrawRectCount, 0u, @"MTKView's automatic draw machinery must NEVER fire (paused + enableSetNeedsDisplay=NO + NO-OP drawRect:)");
    for (int i = 0; i < 3; i++) {
        [probe renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    }
    XCTAssertEqual(probe.manualRenderCount, 3u, @"manual renders must be counted");
    XCTAssertEqual(probe.autoDrawRectCount, 0u, @"manual renders must NOT trigger automatic draws");
}

// 8. The layer-configuration sync (FIX, proven on-device 2026-12-15 —
// see TESTS.md "Field-proven fix"): the sandboxed legacyScreenSaver host does not
// always run MTKView's layer-configuration sync — the CAMetalLayer's OWN
// drawableSize can stay (0,0) and contentsScale 0.0 while MTKView's
// drawableSize is correct; nextDrawable then fails on EVERY frame
// ("allocation failed") — the intermittent black screen.  renderFrame must
// resync the layer from MTKView's authoritative values BEFORE allocating,
// so the frame renders.  Simulate the host's failure signature by zeroing
// the layer's own state, then assert the sync ran and the full path
// completed (lastMvpBuffer non-nil = drawable acquired — the black
// screen's absence).  Follows test 6's precedent: lastMvpBuffer is set
// even with a nil glyphTexture.
- (void)testRenderFrameSyncsZeroedLayerConfiguration
{
    MatrixMetalView *view = [[MatrixMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
    XCTAssertNotNil(view.engine, @"engine must exist (loud)");
    CAMetalLayer *layer = (CAMetalLayer *)view.layer;
    // The host's failure signature, reproduced: the layer's OWN state
    // zeroed while MTKView's values stay correct.
    layer.contentsScale = 0.0;
    layer.drawableSize = CGSizeZero;
    XCTAssertGreaterThan(view.drawableSize.width, 0.0, @"MTKView's own drawableSize stays authoritative");
    [view renderFrameWithStrips:nil mvp:kIdentityMVP fogStart:40.0f fogEnd:300.0f fogEnabled:YES fogDistanceMode:0];
    XCTAssertGreaterThan(layer.contentsScale, 0.0, @"sync must restore contentsScale (effective scale)");
    XCTAssertEqual(layer.drawableSize.width, view.drawableSize.width, @"sync must resync the layer's drawableSize to MTKView's");
    XCTAssertEqual(layer.drawableSize.height, view.drawableSize.height, @"sync must resync the layer's drawableSize to MTKView's");
    XCTAssertNotNil(view.engine.lastMvpBuffer, @"healed layer must yield a drawable — full path must run");
}

@end