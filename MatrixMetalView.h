//
//  MatrixMetalView.h
//  RedPill — Metal drawing view
//
//  MTKView subclass — the saver's live drawing view (MatrixView owns one
//  and drives it once per animation frame).
//
//  Drawing contract (the whole point of this class):
//  - paused = YES + enableSetNeedsDisplay = NO + drawRect: overridden as
//    a NO-OP.  MTKView's `paused` documentation is garbled (it claims
//    paused=TRUE drives drawRect: on an internal timer — the opposite of
//    the real behavior), so no single paused value is trusted: even if
//    something calls drawRect:, nothing renders and no drawable is
//    consumed.  The ONLY draw path is -renderFrameWithStrips:... — driven
//    manually by MatrixView once per animation frame; MTKView's own draw
//    machinery is fully disabled.
//  - -renderFrameWithStrips:...: drawable from the view's CAMetalLayer
//    (this SDK's MTKView declares and responds to NEITHER nextDrawable
//    nor presentDrawable — verified in the headers AND at runtime; the
//    layer is the documented manual drawable source and MTKView's layer
//    IS a CAMetalLayer) → nil guard (never presentDrawable:nil) →
//    manually built MTLRenderPassDescriptor from drawable.texture
//    (currentRenderPassDescriptor is only reliable inside the delegate
//    cycle) → clear (0,0,0,0) → engine encodeStrips → present.
//  - No device → LogError + renderFrame no-ops (black); initWithFrame:
//    never returns nil (deliberate small divergence from the GL path's
//    pixel-format-failure nil return).
//

#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>

@class MetalRenderEngine;
@class MatrixStrip;

@interface MatrixMetalView : MTKView

// Render engine (nil when there is no device / library / PSO — renderFrame
// then no-ops).  Readonly: MatrixView sets engine.glyphTexture through
// this.
@property (nonatomic, readonly, strong, nullable) MetalRenderEngine *engine;

// Designated initializer — device injectable (TEST SEAM: passing nil
// exercises the black-view path without a GPU).  frameRect must be a REAL
// frame — never NSZeroRect (an MTKView zero frame yields zero-size
// drawables → nextDrawable nil forever — verified).  Never returns nil.
- (nonnull instancetype)initWithFrame:(NSRect)frameRect
                              device:(id<MTLDevice> _Nullable)device NS_DESIGNATED_INITIALIZER;

// Convenience: the system default device.  Never returns nil — a nil
// device LogErrors and the view renders black.
- (nonnull instancetype)initWithFrame:(NSRect)frameRect;

// The only sanctioned draw path.  Parameters mirror the engine's
// encodeStrips: exactly (strips in ARRAY order — painter's algorithm,
// never z-sorted; mvp64 = 64 floats, GLKMatrix4MakePerspective(...).m
// verbatim; GL_LINEAR fog toward black gated by fogEnabled — density is
// inert under GL_LINEAR; fogDistanceMode 0 = -z_eye / 1 = |eye_pos|, the
// one-line flip point the tests pin).  Safe to call at any time: no engine
// / zero size / no drawable all skip (LogError where abnormal), never
// presentDrawable:nil, never crash.
- (void)renderFrameWithStrips:(NSArray <MatrixStrip *> * _Nullable)strips
                          mvp:(const float * _Nullable)mvp64
                     fogStart:(float)fogStart
                       fogEnd:(float)fogEnd
                   fogEnabled:(BOOL)fogEnabled
             fogDistanceMode:(int)fogDistanceMode;

@end