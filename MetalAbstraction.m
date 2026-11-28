//
//  MetalAbstraction.m
//  RedPill — Metal abstraction implementation
//

#import "MetalAbstraction.h"
#import "MatrixMacros.h"
#import <Accelerate/Accelerate.h>

// Mirrors MatrixStrip.m's safeRandom: random() % 0
// raises SIGFPE on x86_64 — arm64 silently returns 0 — so degenerate params
// (all probabilities zero, numGlyphs <= 1) would take down the whole test
// runner.  Guard every variable modulo.
static int safeRandom(int mod)
{
    return (mod > 0) ? (random() % mod) : 0;
}

@implementation MetalQuad {
    MetalVert _vertices[4];
    float _colors[16];
    float _texCoords[8];
}

- (instancetype)initWithVertices:(const MetalVert *)v colors:(const float *)c texCoords:(const float *)t glyphIndex:(int)g {
    if (self = [super init]) {
        _glyphIndex = g;
        memcpy(_vertices, v, sizeof(MetalVert) * 4);
        memcpy(_colors, c, sizeof(float) * 16);
        memcpy(_texCoords, t, sizeof(float) * 8);
    }
    return self;
}

- (MetalVert)vertex:(NSUInteger)i { return _vertices[i]; }
- (const float *)colors { return _colors; }
- (const float *)texCoords { return _texCoords; }

- (NSComparisonResult)compareByZ:(MetalQuad *)other {
    if (_vertices[0].z < other->_vertices[0].z) return NSOrderedAscending;
    if (_vertices[0].z > other->_vertices[0].z) return NSOrderedDescending;
    return NSOrderedSame;
}

- (id)copyWithZone:(NSZone *)zone {
    MetalQuad *copy = [[MetalQuad allocWithZone:zone]
                       initWithVertices:_vertices
                                colors:_colors
                             texCoords:_texCoords
                            glyphIndex:_glyphIndex];
    return copy;
}

- (void)dealloc {}

@end

@implementation MetalRenderState {
    NSMutableArray *_mutableQuads;
}

- (instancetype)initWithStrips:(NSArray *)strips {
    if (self = [super init]) {
        _mutableQuads = [NSMutableArray array];
        for (MetalStripState *s in strips) {
            [self collectQuadsFromStrip:s];
        }
        NSArray *sorted = [_mutableQuads sortedArrayUsingComparator:
                           ^(MetalQuad *a, MetalQuad *b) { return [a compareByZ:b]; }];
        _quads = [sorted copy];
    }
    return self;
}

- (void)collectQuadsFromStrip:(MetalStripState *)strip {
    for (int i = strip.firstVisibleCell; i <= strip.lastVisibleCell; i++) {
        if (i < 0 || i >= strip.stripSize) continue;

        float by = strip.position.y - QUAD_SQUISH_FACTOR * strip.params.cellSize * i;
        float size = strip.params.cellSize;
        float x = strip.position.x;
        float z = strip.position.z;

        MetalVert verts[4] = {
            MetalVertMake(x, by, z),
            MetalVertMake(x + size, by, z),
            MetalVertMake(x + size, by + size, z),
            MetalVertMake(x, by + size, z)
        };

        // read the per-cell RGBA corners from the strip's
        // colorArray (filled by computeColorVertices — the faithful mirror of
        // MatrixStrip's color cycling + cursor glow), instead of a flat
        // startColor for every cell.  Falls back to zeroed colors if the
        // array is not yet allocated (defensive; collectQuadsFromStrip runs
        // after init in practice).
        static const float zeroColors[16] = {0};
        const float *colors = strip.colorArray ? (strip.colorArray + 16 * i) : zeroColors;

        float texCoords[8] = {0};
        int g = strip.cellContents[i];
        float tx = ((g * 32) % 256) / 256.0f;
        // mirror MatrixStrip's computeTextureVertices, which
        // uses iy = 224 - 32*((g*32)/256) + 1 — the +1 keeps the glyph
        // row aligned with MatrixStrip's computation.
        float ty = (224.0f - 32.0f * ((g * 32) / 256) + 1.0f) / 256.0f;
        // shared canonical glyph texel edge — identical
        // to MatrixStrip's GLYPH_TEX_SIZE, so the model emits the same coords.
        float texSize = GLYPH_TEX_SIZE;
        texCoords[0] = tx;           texCoords[1] = ty;
        texCoords[2] = tx + texSize; texCoords[3] = ty;
        texCoords[4] = tx + texSize; texCoords[5] = ty + texSize;
        texCoords[6] = tx;           texCoords[7] = ty + texSize;

        MetalQuad *q = [[MetalQuad alloc] initWithVertices:verts colors:colors
                                                  texCoords:texCoords glyphIndex:g];
        [_mutableQuads addObject:q];
    }
}

- (void)computeFrameState {}

// Explicit getter: without it clang auto-synthesizes an ivar that is
// never assigned (staying 0 forever).  It must mirror the collected
// quads.
- (NSUInteger)quadCount { return _quads.count; }

- (BOOL)isEqualToRenderState:(MetalRenderState *)other {
    if (self.quadCount != other.quadCount) return NO;
    for (NSUInteger i = 0; i < self.quadCount; i++) {
        MetalQuad *a = self.quads[i];
        MetalQuad *b = other.quads[i];
        if (memcmp([a colors], [b colors], sizeof(float) * 16) != 0) return NO;
        if (memcmp([a texCoords], [b texCoords], sizeof(float) * 8) != 0) return NO;
        // Check vertices
        BOOL verticesMatch = YES;
        for (int vi = 0; vi < 4; vi++) {
            MetalVert va = [a vertex:vi];
            MetalVert vb = [b vertex:vi];
            if (va.x != vb.x || va.y != vb.y || va.z != vb.z) { verticesMatch = NO; break; }
        }
        if (!verticesMatch) return NO;
    }
    return YES;
}

- (void)dealloc {}

@end

@implementation MetalStripState {
    int *_privateCellState;
    int *_privateCellContents;
    // per-cell RGBA corner colors (stripSize * 16 floats),
    // the faithful mirror of MatrixStrip.colorArray.  Filled by
    // computeColorVertices (called from advanceFrame) and read by
    // collectQuadsFromStrip; zeroed by calloc until first computed, exactly
    // as MatrixStrip's colorArray is zeroed in init.
    float *_privateColorArray;
    // set once the cursor has finished its draw/erase lifecycle.  MatrixStrip
    // treats that as strip-complete (animate returns TRUE and the strip is
    // discarded); without this signal exhausted strips would freeze in place
    // and isComplete could never fire.
    BOOL _cursorDone;
}

- (instancetype)initWithCells:(int)cells position:(MetalVert)pos params:(struct MatrixStripParams)p {
    if (self = [super init]) {
        _position = pos;
        _params = p;
        _stripSize = cells;
        _privateCellState = calloc(cells, sizeof(int));
        _privateCellContents = calloc(cells, sizeof(int));
        _privateColorArray = calloc(cells * 16, sizeof(float));
        _cursorPos = 1;
        _cursorOffset = 1.0f;
        _cursorDrawing = YES;
        _framecounter = 0;
        _startColor = 0.2f;
        _firstVisibleCell = -1;
        _lastVisibleCell = -1;

        // initialize the cursor life-state via the same state
        // machine MatrixStrip's init uses (randomizeCursorState).
        [self randomizeCursorState:-1];

        int x = safeRandom(p.cursorStaticProbability + p.cursorEmptyProbability + p.cursorLiveProbability);
        if (x < p.cursorEmptyProbability) _cursorGlyph = 0;
        else _cursorGlyph = 1 + safeRandom(p.numGlyphs - 1);

        float minY = pos.z * TAN_FOV;
        float maxY = -minY;
        for (int i = 0; i < cells; i++) {
            float by = pos.y - QUAD_SQUISH_FACTOR * p.cellSize * i;
            if (by < maxY && _firstVisibleCell == -1) _firstVisibleCell = i;
            if ((by + p.cellSize) < minY && _lastVisibleCell == -1) _lastVisibleCell = i - 1;
        }
        if (_lastVisibleCell == -1) _lastVisibleCell = cells;
    }
    return self;
}

- (void)advanceFrame {
    BOOL nearfront = (-_position.z - _params.minDepth) < 5.0;
    if (nearfront) {
        float zapchance = 1.0f / (5.0f / _params.driftSpeed);
        for (int c = _stripSize - 1; c >= 0; c--) {
            float r = (float)((int)random() % 100) / 100.0f;
            if (r < zapchance) {
                _privateCellState[c] = 0;
                _privateCellContents[c] = 0;
            }
        }
    }

    _cursorOffset -= _params.cursorSpeed;
    if (_cursorOffset < 0) {
        _cursorOffset = 1.0f;
        if (_cursorDrawing) {
            if (_cursorPos < _stripSize) {
                // paint the cursor's LIFE STATE into cellState
                // and the glyph into cellContents — mirrors MatrixStrip's
                // animateSelfIsComplete (cellState[cursorPos] = cursorState;
                // cellContents[cursorPos] = cursorGlyph): the life state,
                // not the glyph, is what ages.
                _privateCellState[_cursorPos] = _cursorState;
                _privateCellContents[_cursorPos] = _cursorGlyph;
            }
            _cursorPos++;
            if ((random() % 100) < _params.cursorChangeProbability) {
                // re-pick the life state, mirroring MatrixStrip's
                // animateSelfIsComplete (randomizeCursorState: re-roll).
                // MatrixStrip NEVER flips drawing mode on this roll —
                // draw→erase happens only at the bottom/off-screen check
                // below.
                [self randomizeCursorState:_cursorState];
            }
        } else {
            if (_cursorPos < _stripSize) {
                _privateCellState[_cursorPos] = 0;
                _privateCellContents[_cursorPos] = 0;
            }
            _cursorPos++;
        }
    }

    // mirror MatrixStrip's animateSelfIsComplete bottom/off-screen check —
    // the cursor is "at the bottom" when it ran off the end of the strip OR
    // the cell at the cursor is below the visible bottom edge (cursorTopY <
    // minY).  Drawing → switch to erase; erase → lifecycle over.  NOTE:
    // MatrixStrip reads quadArray
    // computed from the PREVIOUS frame's z here (a one-frame lag; quadArray is
    // recomputed at the end of animateSelfIsComplete), so perfect lockstep is
    // unattainable — this uses the current frame's geometry and is covered by
    // golden/behavioral tests, not random-stream alignment.
    float offScreenMinY = _position.z * TAN_FOV;
    float cursorTopY = _position.y - QUAD_SQUISH_FACTOR * _params.cellSize * _cursorPos + _params.cellSize;
    if (_cursorPos >= _stripSize || cursorTopY < offScreenMinY) {
        if (_cursorDrawing) { _cursorPos = 0; _cursorDrawing = NO; }
        // erase pass exhausted — the strip's lifecycle is over
        // (MatrixStrip returns TRUE here). Fall through so the strip still
        // drifts; isComplete reports done.
        else { _cursorDone = YES; }
    }

    // mirror MatrixStrip's `framecounter++ == N` (fires when the
    // pre-increment value equals N, then resets).
    if (_framecounter++ == _params.framesPerLivingCellChange) {
        _framecounter = 0;
        // mirror MatrixStrip's animateSelfIsComplete — the aging cycle
        // re-rolls the cursor glyph (this is what makes the falling glyphs
        // change).
        if (_cursorDrawing) {
            _cursorGlyph = 1 + safeRandom(_params.numGlyphs - 1);
        } else {
            _cursorGlyph = 0;
        }
        for (int c = _stripSize - 1; c >= 0; c--) {
            if ((_privateCellState[c] > 1) || (nearfront && _privateCellState[c] > 0)) {
                if (c == 0) _privateCellContents[c] = 1 + safeRandom(_params.numGlyphs - 1);
                else if (_privateCellState[c - 1] <= 1) _privateCellContents[c] = 1 + safeRandom(_params.numGlyphs - 1);
                else _privateCellContents[c] = _privateCellContents[c - 1];
                _privateCellState[c] -= 1;
                if (_privateCellState[c] < 0) _privateCellState[c] = 0;
                if (c + 1 < _stripSize && _privateCellState[c + 1] > _privateCellState[c])
                    _privateCellState[c] = _privateCellState[c + 1];
            }
        }
    }

    // mirror MatrixStrip's animateSelfIsComplete — recompute the per-cell
    // colors (and fall startColor) every frame, before the drift.
    [self computeColorVertices];

    _position.z += _params.driftSpeed;
    float maxY = -(_position.z * TAN_FOV);
    float minY = _position.z * TAN_FOV;
    _firstVisibleCell = -1;
    _lastVisibleCell = -1;
    for (int i = 0; i < _stripSize; i++) {
        float by = _position.y - QUAD_SQUISH_FACTOR * _params.cellSize * i;
        if (by < maxY && _firstVisibleCell == -1) _firstVisibleCell = i;
        if ((by + _params.cellSize) < minY && _lastVisibleCell == -1) _lastVisibleCell = i - 1;
    }
    if (_lastVisibleCell == -1) _lastVisibleCell = _stripSize;
}

- (BOOL)isComplete {
    // cursor lifecycle exhausted => strip is done, like
    // MatrixStrip's animateSelfIsComplete returning TRUE.
    if (_cursorDone) return YES;
    if (-_position.z < _params.minDepth) return YES;
    float maxX = -_position.z * TAN_FOV * _params.aspectRatio;
    float cursLX = _position.x;
    float cursRX = _position.x + _params.cellSize;
    if (cursLX > maxX || cursRX < -maxX) return YES;
    return NO;
}

- (void)releaseResources {
    // NULL the pointers after freeing so this is idempotent: dealloc calls
    // this too, and tests may call it explicitly (double-free otherwise).
    free(_privateCellState);
    _privateCellState = NULL;
    free(_privateCellContents);
    _privateCellContents = NULL;
    free(_privateColorArray);
    _privateColorArray = NULL;
}

// Explicit getters for the readonly cellState/cellContents/colorArray
// properties.  Without these, clang auto-synthesizes unrelated NULL ivars
// (the real storage is _privateCellState/_privateCellContents/
// _privateColorArray) and every access through the property — including
// collectQuadsFromStrip: — NULL-derefs.
- (int *)cellState { return _privateCellState; }
- (int *)cellContents { return _privateCellContents; }
- (float *)colorArray { return _privateColorArray; }

// faithful mirror of MatrixStrip.randomizeCursorState:
// (MatrixStrip.m randomizeCursorState:).  Picks the cursor's next cell
// life-state from the current one.  safeRandom-guarded against degenerate
// zero probabilities.
- (void)randomizeCursorState:(int)current {
    if (current == 0) {
        // Was drawing empty space → next is live or static.
        _cursorState = (safeRandom(_params.cursorLiveProbability + _params.cursorStaticProbability)) < _params.cursorLiveProbability ?
            safeRandom(_params.maxCellLife) : 1;
    } else if (current == 1) {
        // Was drawing static → next is live or empty.
        _cursorState = (safeRandom(_params.cursorLiveProbability + _params.cursorEmptyProbability)) < _params.cursorLiveProbability ?
            safeRandom(_params.maxCellLife) : 0;
    } else if (current > 1) {
        // Was drawing live → next is static or empty.
        _cursorState = (safeRandom(_params.cursorStaticProbability + _params.cursorEmptyProbability)) < _params.cursorStaticProbability ?
            1 : 0;
    } else {
        // None of the above (initial pick) → random state.
        int x = safeRandom(_params.cursorStaticProbability + _params.cursorEmptyProbability + _params.cursorLiveProbability);
        if (x < _params.cursorEmptyProbability) {
            _cursorState = 0;
        } else if (x < (_params.cursorEmptyProbability + _params.cursorStaticProbability)) {
            _cursorState = 1;
        } else {
            _cursorState = safeRandom(_params.maxCellLife);
        }
    }
}

// faithful mirror of MatrixStrip.computeColorVertices
// (MatrixStrip.m computeColorVertices) — per-cell color cycling from
// startColor with whitening above 0.7, the startColor fall, and the cursor
// glow pass.  Fills _privateColorArray.  Uses no RNG, so given
// cellState/startColor/cursorPos/cursorDrawing the output is exact (this is
// what the equivalence tests pin).
- (void)computeColorVertices {
    int i, maxi, c;
    float g, gstep, cursorglow;

    if (_privateColorArray == NULL) return; // defensive (post-release)
    gstep = _params.colorCycleSpeed;
    // First, run down the strip cycling colors to bright then back to dark.
    g = _startColor;
    maxi = _cursorDrawing ? _cursorPos : _stripSize;
    for (i = 0; i < maxi; i++) {
        for (c = 0; c < 4; c++) {
            _privateColorArray[16*i + 4*c + 1] = (_privateCellState[i] == 0) ? 0.0f : g;
            _privateColorArray[16*i + 4*c + 0] = ((g > 0.7f) && (_privateCellState[i] != 0)) ? (g - 0.6f) : 0.0f;
            _privateColorArray[16*i + 4*c + 2] = ((g > 0.7f) && (_privateCellState[i] != 0)) ? (g - 0.6f) : 0.0f;
            _privateColorArray[16*i + 4*c + 3] = (_privateCellState[i] == 0) ? 0.0f : 1.0f;
        }
        g += gstep;
        if (g > 1.0f) {
            g = 0.2f;
        }
    }
    // Cycle the start color used above, to make the colors appear to fall.
    _startColor -= _params.colorFallSpeed;
    if (_startColor < 0.2f) {
        _startColor = 1.0f;
    }
    // If the cursor's drawing, work up from its position making sure the
    // cells aren't too dark.
    if (_cursorDrawing) {
        maxi = _cursorPos - 1;
        cursorglow = 0.8f;
        for (i = maxi; i >= 0 && cursorglow > 0.2f; i--) {
            if (_privateColorArray[16*i + 1] < cursorglow) {
                for (c = 0; c < 4; c++) {
                    _privateColorArray[16*i + 4*c + 1] = (_privateCellState[i] == 0) ? 0.0f : cursorglow;
                    _privateColorArray[16*i + 4*c + 0] = ((cursorglow > 0.7f) && (_privateCellState[i] != 0)) ? (cursorglow - 0.6f) : 0.0f;
                    _privateColorArray[16*i + 4*c + 2] = ((cursorglow > 0.7f) && (_privateCellState[i] != 0)) ? (cursorglow - 0.6f) : 0.0f;
                    _privateColorArray[16*i + 4*c + 3] = (_privateCellState[i] == 0) ? 0.0f : 1.0f;
                }
            }
            cursorglow -= gstep;
        }
    }
}

- (void)setCellState:(int)index toValue:(int)value {
    if (index >= 0 && index < _stripSize) _privateCellState[index] = value;
}

- (void)setCellContents:(int)index toValue:(int)value {
    if (index >= 0 && index < _stripSize) _privateCellContents[index] = value;
}

- (void)dealloc { [self releaseResources]; }

@end

@implementation MetalTextureData

- (instancetype)initWithPNG:(NSString *)path {
    if (self = [super init]) {
        _textureID = 0;
        [self loadFromFile:path];
    }
    return self;
}

- (BOOL)loadFromFile:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return NO;
    _bitmapData = data;
    _width = 256;
    _height = 256;
    _bytesPerPixel = 3;
    return YES;
}

- (BOOL)isEqualToTextureData:(MetalTextureData *)other {
    if (!_bitmapData && !other.bitmapData) return YES;
    if (!_bitmapData || !other.bitmapData) return NO;
    return [_bitmapData isEqual:other.bitmapData];
}

- (void)dealloc {}

@end
