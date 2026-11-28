//
//  MetalGlyphTextureTests.h
//  RedPill — tests for MetalGlyphTexture
//
//  Pins: loadFromFile dimensions/format; fileLoaded lifecycle; exact
//  byte-compare readback vs the CPU-expanded RGBA buffer; alpha == source
//  intensity (r); the rowBytes==768 tight-rows pin (the channels=stride/w
//  derivation depends on tight rows); the all-pixel R==G==B atlas pin
//  (fails loudly if Glyphs.png ever changes); reload idempotence;
//  unloadTexture idempotence; missing/non-image file failure; nil-device
//  safety (no crash, loud NO).
//

#import <XCTest/XCTest.h>

@interface MetalGlyphTextureTests : XCTestCase

@end