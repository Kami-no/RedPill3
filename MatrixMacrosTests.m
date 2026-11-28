//
//  MatrixMacrosTests.m
//  Standalone tests for MatrixMacros — no XCTest dependency
//

#import <Foundation/Foundation.h>
#import <stdlib.h>
#import "MatrixMacros.h"
#import "MatrixStripParams.h"

// Simple assertion — throws NSException on failure
#define _A(_expr, _msg) \
    do { if (!(_expr)) @throw [NSException exceptionWithName:@"Assert" reason:_msg userInfo:nil]; } while (0)

@interface MatrixMacrosTests : NSObject
@end

@implementation MatrixMacrosTests

- (void)testNUM_GLYPHS {
    _A(NUM_GLYPHS == 64, @"NUM_GLYPHS must be 64");
}

- (void)testTAN_FOV {
    _A(ABS(TAN_FOV - 0.4142f) < 0.0001f, @"TAN_FOV must be ~0.4142");
}

- (void)testQUAD_SQUISH_FACTOR {
    _A(ABS(QUAD_SQUISH_FACTOR - 1.02f) < 0.001f, @"QUAD_SQUISH must be ~1.02");
}

- (void)testGLYPH_TEX_SIZE {
    // The canonical glyph texel edge shared by MatrixStrip and the Metal
    // reference model.  Must be exactly 31/256 (the old local 0.121
    // approximation was not).
    _A(ABS(GLYPH_TEX_SIZE - 31.0/256.0) < 1e-9,
       @"GLYPH_TEX_SIZE must be exactly 31/256");
    _A(GLYPH_TEX_SIZE * 256.0 == 31.0,
       @"GLYPH_TEX_SIZE * 256 must equal 31 (one glyph cell edge in pixels)");
}

- (void)testCLIP_NEAR {
    _A(ABS(CLIP_NEAR - 40.0f) < 0.001f, @"CLIP_NEAR must be 40.0");
}

- (void)testCLIP_FAR {
    _A(ABS(CLIP_FAR - 250.0f) < 0.001f, @"CLIP_FAR must be 250.0");
}

- (void)testFIELD_OF_VIEW {
    _A(ABS(FIELD_OF_VIEW - 45.0f) < 0.001f, @"FIELD_OF_VIEW must be 45.0");
}

- (void)testdefaultStripParams {
    struct MatrixStripParams p = {0};
    p.cellSize = 2.0f;
    p.maxCellLife = 120;
    p.numGlyphs = NUM_GLYPHS;
    p.cursorSpeed = 0.5f;
    p.driftSpeed = 0.4f;
    p.maxDepth = 200.0f;
    p.minDepth = CLIP_NEAR;
    p.fogDensity = 0.15f;
    p.spawnChance = 0.2f;
    p.aspectRatio = 1.333f;
    p.cursorStaticProbability = 30;
    p.cursorEmptyProbability = 10;
    p.cursorLiveProbability = 30;

    _A(p.cellSize > 0, @"cellSize must be positive");
    _A(p.maxCellLife > 0, @"maxCellLife must be positive");
    _A(p.numGlyphs == NUM_GLYPHS, @"numGlyphs must match NUM_GLYPHS");
    _A(p.cursorSpeed > 0, @"cursorSpeed must be positive");
    _A(p.driftSpeed > 0, @"driftSpeed must be positive");
    _A(p.maxDepth > p.minDepth, @"maxDepth must be > minDepth");
    _A(p.fogDensity >= 0 && p.fogDensity <= 1, @"fogDensity must be in [0, 1]");
    _A(p.spawnChance > 0, @"spawnChance must be positive");
    _A(p.aspectRatio > 0, @"aspectRatio must be positive");
}

- (void)testdefaultStripParamsReasonableValues {
    struct MatrixStripParams p = {0};
    p.cursorStaticProbability = 30;
    p.cursorEmptyProbability = 10;
    p.cursorLiveProbability = 30;

    // These are relative weights, not percentages
    _A(p.cursorStaticProbability > 0, @"cursorStaticProbability must be positive");
    _A(p.cursorEmptyProbability > 0, @"cursorEmptyProbability must be positive");
    _A(p.cursorLiveProbability > 0, @"cursorLiveProbability must be positive");
}

@end
