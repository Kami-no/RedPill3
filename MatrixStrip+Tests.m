//
//  MatrixStrip+Tests.m
//  Test-only category implementing accessor methods for MatrixStrip ivars.
//

#import "MatrixStrip+Tests.h"

@implementation MatrixStrip (Tests)

- (int *)testCellContents { return self->cellContents; }
- (int *)testCellState    { return self->cellState; }
- (int)testCursorPos      { return self->cursorPos; }
- (int)testStripSize      { return self->stripSize; }
- (float)testMyX          { return self->myX; }
- (float)testMyY          { return self->myY; }
- (float)testMyZ          { return self->myZ; }
- (float *)testColorArray { return self->colorArray; }
- (float *)testTextureArray { return self->textureArray; }
- (float *)testQuadArray { return self->quadArray; }
- (float)testStartColor  { return self->startColor; }
- (BOOL)testCursorDrawing  { return self->cursorDrawing; }
- (int)testCursorState     { return self->cursorState; }
- (void)setTestCursorPos:(int)cursorPos { self->cursorPos = cursorPos; }
- (void)setTestCursorGlyph:(int)cursorGlyph { self->cursorGlyph = cursorGlyph; }
- (void)setTestCursorDrawing:(BOOL)cursorDrawing { self->cursorDrawing = cursorDrawing; }

@end
