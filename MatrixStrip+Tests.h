//
//  MatrixStrip+Tests.h
//  Test-only category exposing internal state for validation tests.
//

#import "MatrixStrip.h"

@interface MatrixStrip (Tests)

@property (nonatomic, readonly) int *testCellContents;
@property (nonatomic, readonly) int *testCellState;
@property (nonatomic, readonly) int testCursorPos;
@property (nonatomic, readonly) int testStripSize;
@property (nonatomic, readonly) float testMyX;
@property (nonatomic, readonly) float testMyY;
@property (nonatomic, readonly) float testMyZ;
@property (nonatomic, readonly) float *testColorArray;
@property (nonatomic, readonly) float *testTextureArray;
@property (nonatomic, readonly) float *testQuadArray;
@property (nonatomic, readonly) float testStartColor;
@property (nonatomic, readonly) BOOL testCursorDrawing;
@property (nonatomic, readonly) int testCursorState;
// Test-only setter: the property above is readonly, so tests position the
// cursor explicitly with this message-style setter.
- (void)setTestCursorPos:(int)cursorPos;
// Test-only setter for the cursor glyph (equivalence tests need
// deterministic glyph state without waiting on the RNG).
- (void)setTestCursorGlyph:(int)cursorGlyph;
// Test-only setter for the cursor drawing state (the draw-plan range
// goldens need the erase-mode branch: lastcell = stripSize - 1 and no
// trails).
- (void)setTestCursorDrawing:(BOOL)cursorDrawing;

@end
