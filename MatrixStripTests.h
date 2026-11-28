//
//  MatrixStripTests.h
//  RedPill Tests — unit tests for MatrixStrip animation logic
//
//  Purpose: Validate every MatrixStrip behavior before the Metal migration.
//  These tests exercise the pure logic paths (state machine, vertex math,
//  color/texture generation) so that a Metal replacement can be verified
//  against the same expected results.
//

#import <XCTest/XCTest.h>

@class MatrixStrip, MatrixStripParams;

@interface MatrixStripTests : XCTestCase

- (MatrixStrip *)createStripWithCells:(int)cells
                                  x:(float)x
                                  y:(float)y
                                  z:(float)z;
- (void)setDefaultSeed;

@end
