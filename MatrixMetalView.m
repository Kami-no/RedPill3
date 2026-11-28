//
//  MatrixMetalView.m
//  RedPill — Metal drawing view implementation
//
//  Environment facts verified by probe (2026-12-11, Darwin 27.2.0 /
//  Xcode 27.2 SDK): MTKView's layer IS a CAMetalLayer (even windowless);
//  the layer's nextDrawable works headless (drawable texture =
//  BGRA8Unorm = 80); a manual render pass + presentDrawable + commit
//  completes without errors; MTKView with a NIL device returns a live
//  instance whose nextDrawable returns nil; a zero-frame view yields a
//  nil drawable and drawableSize 0×0.  MTKView in this SDK declares and
//  responds to NEITHER nextDrawable NOR presentDrawable — the layer is
//  the drawable source (see header).
//

#import "MatrixMetalView.h"
#import "MetalRenderEngine.h"
#import "GLUtils.h"
#import <QuartzCore/CAMetalLayer.h>

@implementation MatrixMetalView
{
    id<MTLCommandQueue> _commandQueue;
    MetalRenderEngine *_engine;
}

- (nonnull instancetype)initWithFrame:(NSRect)frameRect
{
    // MTLCreateSystemDefaultDevice returns the same singleton within a
    // process, so the engine (which creates its own) and this view share
    // one device.
    return [self initWithFrame:frameRect device:MTLCreateSystemDefaultDevice()];
}

- (nonnull instancetype)initWithFrame:(NSRect)frameRect
                              device:(id<MTLDevice>)device
{
    // MTKView tolerates a nil device (verified: initWithFrame:device:nil
    // returns a live instance whose layer's nextDrawable returns nil —
    // the renderFrame guards turn that into black, never a crash).
    self = [super initWithFrame:frameRect device:device];
    if (self) {
        // Pin the drawable format to the engine PSO's color attachment
        // (a BGRA8 PSO cannot target an RGBA8 texture).  MTKView's default
        // is the device recommendation (BGRA8Unorm on this machine —
        // verified), but pinning removes the assumption.
        self.colorPixelFormat = MTLPixelFormatBGRA8Unorm;

        // Defensive draw shutdown — the contract's first line.  The NO-OP
        // drawRect: below is the backstop that makes these settings
        // non-load-bearing.
        self.paused = YES;
        self.enableSetNeedsDisplay = NO;

        if (device == nil) {
            LogError("initWithFrame", "No Metal device - MatrixMetalView renders black (deliberate: the GL path returned nil on pixel-format failure; this one stays alive).");
        } else {
            _commandQueue = [device newCommandQueue];
            _engine = [[MetalRenderEngine alloc] init]; // nil → renderFrame no-ops (LogError)
            if (_engine == nil) {
                LogError("initWithFrame", "Metal render engine unavailable (library/PSO failure) - MatrixMetalView renders black.");
            }
        }
    }
    return self;
}

// MTKView marks initWithCoder: as a designated initializer too; this view
// is never nib-loaded (MatrixView creates it programmatically), but the
// override keeps the designated-initializer contract complete.  It routes
// through the designated initializer, so a nib-loaded instance would get
// the black-view path (nil device) — never a crash.
- (nonnull instancetype)initWithCoder:(nonnull NSCoder *)coder
{
    return [self initWithFrame:NSZeroRect device:nil];
}

- (MetalRenderEngine *)engine
{
    return _engine;
}

// NO-OP — the drawing contract's backstop.  Deliberately does NOT call
// [super drawRect:]: MTKView's implementation would render through its
// internal machinery (consuming and presenting a drawable) on whatever
// schedule its garbled-documented `paused` logic dictates.  The only draw
// path is -renderFrameWithStrips:...  Pinned by MatrixMetalViewTests:
// structural IMP check + behavioral no-render check + the ~1s runloop
// quiet probe.
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
}

- (void)renderFrameWithStrips:(NSArray <MatrixStrip *> *)strips
                          mvp:(const float *)mvp64
                     fogStart:(float)fogStart
                       fogEnd:(float)fogEnd
                   fogEnabled:(BOOL)fogEnabled
             fogDistanceMode:(int)fogDistanceMode
{
    if (_engine == nil) {
        // No device / library / PSO: black, but never a crash.
        LogError("renderFrame", "No render engine - frame skipped (black).");
        return;
    }
    // Zero-size guard: a zero drawableSize yields a nil drawable anyway
    // (verified: zero-frame view → nil drawable), and skipping here avoids
    // the CAMetalLayer 1s nextDrawable timeout wait.  Transient state
    // (view not laid out yet) — silent by design; the nil-drawable guard
    // below covers the persistent case loudly.
    if (self.drawableSize.width < 1.0 || self.drawableSize.height < 1.0) {
        return;
    }
    // Drawable source: the view's CAMetalLayer (this SDK's MTKView does
    // not declare or respond to nextDrawable/presentDrawable — verified).
    // Capability check — respondsToSelector:@selector(nextDrawable) —
    // rather than isKindOfClass:[CAMetalLayer class]: the latter references
    // the CAMetalLayer class symbol, which pulls QuartzCore into the link
    // (a framework the target does not link, and the plan adds no new
    // frameworks).  MTKView's layer IS a CAMetalLayer (verified), so the
    // capability check is equivalent in practice — and it checks the one
    // thing renderFrame actually needs (a layer that can hand back a
    // drawable).  A nil layer also fails this check (messaging nil).
    if (![self.layer respondsToSelector:@selector(nextDrawable)]) {
        LogError("renderFrame", "View layer cannot provide drawables - frame skipped.");
        return;
    }
    CAMetalLayer *metalLayer = (CAMetalLayer *)self.layer;
    CGFloat effScale = (self.bounds.size.width > 0.0)
        ? (self.drawableSize.width / self.bounds.size.width) : 0.0;
    // FIX — layer-configuration sync (PERMANENT; proven on-device
    // 2026-12-15, user-confirmed rain — see TESTS.md "Field-proven fix"):
    // the sandboxed legacyScreenSaver host does not always run MTKView's
    // layer-configuration sync — the CAMetalLayer's OWN drawableSize can
    // stay (0,0) and contentsScale 0.0 while MTKView.drawableSize is
    // correct.  nextDrawable on a zero-sized layer fails ("allocation
    // failed") on EVERY frame: the intermittent black screen ("works
    // sometimes" = the activations whose layer DID get configured).  Sync
    // the layer from MTKView's authoritative values before allocating.
    // Both writes are no-ops once sane, and the healed values stick for
    // the layer's lifetime (field-verified: PRESENTED on the healed frame,
    // no refire afterwards).  Pinned by MatrixMetalViewTests
    // testRenderFrameSyncsZeroedLayerConfiguration.
    if (metalLayer.contentsScale <= 0.0) {
        CGFloat scale = effScale;
        if (scale <= 0.0) { scale = self.window.backingScaleFactor; }
        if (scale <= 0.0) { scale = 1.0; }
        metalLayer.contentsScale = scale;
    }
    if (metalLayer.drawableSize.width != self.drawableSize.width
        || metalLayer.drawableSize.height != self.drawableSize.height) {
        metalLayer.drawableSize = self.drawableSize;
    }
    id<CAMetalDrawable> drawable = [metalLayer nextDrawable];
    if (drawable == nil) {
        // Never presentDrawable:nil.
        LogError("renderFrame", "nextDrawable returned nil - frame skipped.");
        return;
    }
    // Manual render pass descriptor — currentRenderPassDescriptor is only
    // reliable inside the delegate cycle, and we draw manually.  Clear
    // (0,0,0,0): the GL path's clear color, replicated; an alpha-0 clear
    // keeps readback alpha comparisons free of phantom diffs.
    MTLRenderPassDescriptor *rd = [MTLRenderPassDescriptor renderPassDescriptor];
    rd.colorAttachments[0].texture = drawable.texture;
    rd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    rd.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [_commandQueue commandBuffer];
    if (cb == nil) {
        LogError("renderFrame", "Command buffer creation failed - frame skipped.");
        return;
    }
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rd];
    [_engine encodeStrips:strips
            commandEncoder:enc
                     mvp64:mvp64
                  fogStart:fogStart
                    fogEnd:fogEnd
                fogEnabled:fogEnabled
           fogDistanceMode:fogDistanceMode];
    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
}

@end