//
//  MatrixMetalViewTests.h
//  RedPill — tests for MatrixMetalView
//
//  Pins: view configuration (paused YES, enableSetNeedsDisplay NO,
//  BGRA8Unorm pinned to the PSO attachment, engine/device non-nil LOUDLY,
//  exact real frame — never NSZeroRect); the drawRect: NO-OP override
//  (structural IMP pin + behavioral no-render pin); zero-size and
//  nil-device safety (alive, black, never a crash, never
//  presentDrawable:nil); the headless full render path (CAMetalLayer
//  drawable → manual descriptor → engine encode → lastMvpBuffer seam set —
//  proving the whole chain ran); frame/resize propagation; and the ~1s
//  runloop quiet probe — the plan's MTKView draw-semantics probe made
//  permanent (automatic draw machinery must NEVER fire; manual renders
//  still draw).
//

#import <XCTest/XCTest.h>

@interface MatrixMetalViewTests : XCTestCase

@end