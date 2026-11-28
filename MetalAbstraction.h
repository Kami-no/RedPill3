//
//  MetalAbstraction.h
//  RedPill — Metal reference model: strip state machine, quads, texture data
//

#import <Foundation/Foundation.h>
#import "MatrixStripParams.h"  // struct MatrixStripParams

// Metal vertex (C struct, no ObjC overhead)
typedef struct {
    float x, y, z;
} MetalVert;

static inline MetalVert MetalVertMake(float x, float y, float z) {
    return (MetalVert){x, y, z};
}

#pragma mark - MetalQuad

@interface MetalQuad : NSObject <NSCopying>

@property (nonatomic, readonly) int glyphIndex;

- (instancetype)initWithVertices:(const MetalVert *)v colors:(const float *)c texCoords:(const float *)t glyphIndex:(int)g;
- (NSComparisonResult)compareByZ:(MetalQuad *)other;

// Accessors
- (MetalVert)vertex:(NSUInteger)i;
- (const float *)colors;
- (const float *)texCoords;

@end

#pragma mark - MetalRenderState

@interface MetalRenderState : NSObject

@property (nonatomic, readonly) NSUInteger quadCount;
@property (nonatomic, readonly, copy) NSArray <MetalQuad *> *quads;

- (instancetype)initWithStrips:(NSArray *)strips;
- (void)computeFrameState;
- (BOOL)isEqualToRenderState:(MetalRenderState *)other;

@end

#pragma mark - MetalStripState

@interface MetalStripState : NSObject

@property (nonatomic) MetalVert position;
@property (nonatomic) int stripSize;
@property (nonatomic, readonly) int *cellState;
@property (nonatomic, readonly) int *cellContents;
@property (nonatomic) int cursorPos;
@property (nonatomic) float cursorOffset;
@property (nonatomic) BOOL cursorDrawing;
@property (nonatomic) int cursorGlyph;
// The cursor's cell life-state (0 = static/empty, 1 = static, >1 = living).
// MatrixStrip stores THIS in cellState[cursorPos] when the cursor paints a
// cell (MatrixStrip.m animateSelfIsComplete), not the glyph.
@property (nonatomic) int cursorState;
@property (nonatomic) struct MatrixStripParams params;
@property (nonatomic) int framecounter;
@property (nonatomic) float startColor;
@property (nonatomic) int firstVisibleCell;
@property (nonatomic) int lastVisibleCell;
// Per-cell RGBA corner colors (stripSize * 16 floats), filled by
// computeColorVertices and read by collectQuadsFromStrip.  Mirrors
// MatrixStrip.colorArray.  Zero until first computed (calloc), exactly as
// MatrixStrip's colorArray is zeroed in init until animateSelfIsComplete.
@property (nonatomic, readonly) float *colorArray;

- (instancetype)initWithCells:(int)cells position:(MetalVert)pos params:(struct MatrixStripParams)p;
- (void)advanceFrame;
- (BOOL)isComplete;
- (void)releaseResources;

// faithful mirrors of MatrixStrip's state-machine and color
// computation, so MetalStripState is a true reference model.
- (void)randomizeCursorState:(int)current;
- (void)computeColorVertices;

// Test helpers
- (void)setCellState:(int)index toValue:(int)value;
- (void)setCellContents:(int)index toValue:(int)value;

@end

#pragma mark - MetalTextureData

@interface MetalTextureData : NSObject

@property (nonatomic, readonly) NSInteger width;
@property (nonatomic, readonly) NSInteger height;
@property (nonatomic, readonly) NSInteger bytesPerPixel;
@property (nonatomic, readonly, copy) NSData *bitmapData;
@property (nonatomic, readonly) unsigned int textureID;

- (instancetype)initWithPNG:(NSString *)path;
- (BOOL)loadFromFile:(NSString *)path;
- (BOOL)isEqualToTextureData:(MetalTextureData *)other;

@end
