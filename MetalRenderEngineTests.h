//
//  MetalRenderEngineTests.h
//  RedPill — tests for MetalRenderEngine
//
//  CPU-side: draw-plan goldens (ranges, skip cases, trails), buffer-packing
//  memcmp, MVP-verbatim memcmp.  GPU-side: offscreen BGRA8 probes pinning
//  modulate / combined-alpha test / blend / fog / trail behavior — the
//  permanent pixel regression net for the shaders.
//

#import <XCTest/XCTest.h>

@interface MetalRenderEngineTests : XCTestCase

@end