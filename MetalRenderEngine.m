//
//  MetalRenderEngine.m
//  RedPill — Metal render engine implementation
//
//  See the header for the GL-state contract this replicates.
//
//  Buffer lifecycle (2026-12-21 optimization): the old encode path malloc'd
//  four CPU arrays and created four MTLBuffers PER STRIP PER FRAME (~10k
//  allocations/sec at the default 50 strips, 30 fps).  The frame's vertex
//  data now goes into ONE ring-buffer set (kMetalRingSets sets, rotated per
//  frame) at per-strip offsets, the quad->triangle index pattern is ONE
//  process-lifetime buffer (the pattern is identical for every strip — the
//  indices are LOCAL to each strip's packed range), the MVP is a
//  kMetalRingSets-set rotation of 64-byte buffers (one per in-flight frame,
//  indexed by _mvpNext — a single persistent buffer raced the GPU's reads
//  of frames N-1/N-2), and only the VISIBLE cell range is packed (the draw
//  plan never references cells outside [lo..hi]).  The bytes the GPU sees
//  are identical to the old path — same expansion, same verbatim copies,
//  same draw ranges — only their lifecycle changed.
//

#import "MetalRenderEngine.h"
#import "GLUtils.h"

// Ring of frame-scratch buffers.  Three sets so a frame never overwrites a
// buffer the GPU may still be reading: with the CAMetalLayer's default
// maximumDrawableCount (3), at most frames N-1/N-2 can be in flight when
// frame N encodes, and set N%3 was last written by frame N-3.  (An enum,
// not a static const — it sizes the _ring ivar array.)
enum { kMetalRingSets = 3 };
// Per-cell scratch: positions 4 verts * 16B + colors 4 verts * 16B +
// texcoords 4 verts * 8B.
static const NSUInteger kMetalCellBytes = 160;
// Per-strip block alignment (cache lines; offsets need no alignment, this
// is just friendly to the memory system).
static const NSUInteger kMetalBlockAlign = 256;

@implementation MetalDrawCall {
    float _trailColor[4];
}

- (void) setTrailColorR:(float)r g:(float)g b:(float)b a:(float)a {
    _trailColor[0] = r;
    _trailColor[1] = g;
    _trailColor[2] = b;
    _trailColor[3] = a;
}

- (const float *) trailColor { return _trailColor; }

@end

#pragma mark - Draw plan core (plain ints — no ObjC churn on the hot path)

// One strip's GL-equivalent draw plan as plain ints.  drawPlanForStrip:
// wraps this in MetalDrawCall objects for the tests; encodeStrips consumes
// it directly.  startVertex/mainStart/trailStart are ABSOLUTE strip vertex
// units (the glDrawArrays numbers); lo/hi are the inclusive cell range the
// encoder packs — the main draw's cells PLUS the trail cell (the trail
// geometry is read from the same packed arrays, so cursorPos must be
// covered even when the main draw is skipped or ends above it).
typedef struct {
    int lo;
    int hi;
    int mainStart; // first visible cell of the main draw (absolute)
    int mainCells; // main draw cell count (0 = main draw skipped)
    int trailStart; // cursor cell for the 3 trail draws (absolute), -1 = none
} MetalStripDrawPlan;

static void computeStripDrawPlan(MatrixStrip *strip, MetalStripDrawPlan *plan)
{
    plan->lo = 0;
    plan->hi = -1;
    plan->mainStart = -1;
    plan->mainCells = 0;
    plan->trailStart = -1;
    if (strip == nil) {
        return;
    }
    int stripSize = [strip stripSize];
    if (stripSize <= 0) {
        return;
    }
    int firstVisibleCell = [strip firstVisibleCell];
    int lastVisibleCell = [strip lastVisibleCell];
    int cursorPos = [strip cursorPos];
    BOOL cursorDrawing = [strip cursorDrawing];

    // Mirror the GL draw path's range computation exactly:
    int lastcell = cursorDrawing ? cursorPos : (stripSize - 1);
    if (lastcell > lastVisibleCell) {
        lastcell = lastVisibleCell;
    }
    // No cell visible - bail before ANY draw (the GL path also skipped the
    // trail block here).
    if (firstVisibleCell < 0) {
        return;
    }
    int count = (1 + lastcell - firstVisibleCell) * 4;
    if (count == 0) {
        return; // also skips the trails
    }
    if ((count % 4) != 0 || (count / 4) > stripSize) {
        LogError("computeStripDrawPlan", "Likely error: GLsizei count incorrect");
    }
    // count < 0 is reachable in the real code (cursor above the first
    // visible cell: lastVisibleCell == -1 when cell 0 is entirely below the
    // screen bottom, or firstVisibleCell > lastcell).  GL passes the
    // negative GLsizei to glDrawArrays, which raises GL_INVALID_VALUE —
    // nothing is drawn — but the trail block below still runs.  Mirror the
    // outcome: skip the main draw, keep the trails.
    if (count > 0) {
        plan->mainStart = firstVisibleCell;
        plan->mainCells = lastcell - firstVisibleCell + 1;
    }
    if (cursorDrawing) {
        plan->trailStart = cursorPos;
    }
    if (plan->mainCells <= 0 && plan->trailStart < 0) {
        return; // nothing drawn (negative count in erase mode)
    }
    // Defensive clamp: cursorPos is in [0, stripSize-1] for every animated
    // strip; keep the packed range inside the arrays even for hand-built
    // test strips in exotic states.  trailStart == -1 means "no trails" —
    // do NOT clamp it (it must stay the skip sentinel).
    if (plan->trailStart > stripSize - 1) {
        plan->trailStart = stripSize - 1;
    }
    int lo = (plan->mainCells > 0) ? plan->mainStart : plan->trailStart;
    int hi = (plan->mainCells > 0) ? (plan->mainStart + plan->mainCells - 1) : plan->trailStart;
    if (plan->trailStart < lo) {
        lo = plan->trailStart;
    }
    if (plan->trailStart > hi) {
        hi = plan->trailStart;
    }
    if (lo < 0) {
        lo = 0;
    }
    if (hi > stripSize - 1) {
        hi = stripSize - 1;
    }
    plan->lo = lo;
    plan->hi = hi;
}

#pragma mark - CPU-side range packing (shared by the test seam and the encoder)

// Pack cells [lo..hi] of a strip's arrays into the GPU layouts the PSO
// consumes.  The single source of truth for the byte layout:
//   positions:  cells*4 floats, (x,y,z,1) expanded from quadArray
//   colors:     cells*4 floats, colorArray verbatim
//   texcoords:  cells*2 floats, textureArray verbatim
//   indices:    cells*6 uint32 — per quad (BL,BR,TR,BL,TR,TL), GL_QUADS ->
//               Metal triangle list expansion, LOCAL to the packed range
//               (vertex 4c = first vertex of cell lo+c).
// NULL out-pointers skip that section (the packStripArrays seam allows it).
static void packCellRange(const float *qa, const float *ca, const float *ta,
                          int lo, int hi,
                          float *outPositions, float *outColors, float *outTexcoords,
                          uint32_t *outIndices)
{
    NSUInteger c, v, q;
    NSUInteger cells = (NSUInteger)(hi - lo + 1);

    for (c = 0; c < cells; c++) {
        const float *srcQ = qa + 12 * (lo + c);
        for (v = 0; v < 4; v++) {
            if (outPositions != NULL) {
                // CPU-expand to Float4 with w=1 (the PSO's position format).
                NSUInteger d = 4 * (4 * c + v);
                outPositions[d + 0] = srcQ[3 * v + 0];
                outPositions[d + 1] = srcQ[3 * v + 1];
                outPositions[d + 2] = srcQ[3 * v + 2];
                outPositions[d + 3] = 1.0f;
            }
        }
        if (outColors != NULL) {
            memcpy(outColors + 16 * c, ca + 16 * (lo + c), 16 * sizeof(float)); // verbatim
        }
        if (outTexcoords != NULL) {
            memcpy(outTexcoords + 8 * c, ta + 8 * (lo + c), 8 * sizeof(float)); // verbatim
        }
    }
    if (outIndices != NULL) {
        // GL_QUADS -> Metal triangle list: per quad (BL,BR,TR,TL) emit
        // (BL,BR,TR) + (BL,TR,TL).  Matches GL's default CCW front face;
        // culling is off either way.
        for (q = 0; q < cells; q++) {
            uint32_t b = (uint32_t)(4 * q);
            outIndices[6*q + 0] = b + 0;
            outIndices[6*q + 1] = b + 1;
            outIndices[6*q + 2] = b + 2;
            outIndices[6*q + 3] = b + 0;
            outIndices[6*q + 4] = b + 2;
            outIndices[6*q + 5] = b + 3;
        }
    }
}

@implementation MetalRenderEngine
{
    id<MTLBuffer> _ring[kMetalRingSets]; // frame-scratch sets, rotated
    NSUInteger _ringSize;                // bytes per set (0 = not allocated)
    NSUInteger _ringNext;                // next set to write this frame
    id<MTLBuffer> _indexPattern;         // process-lifetime quad->triangle pattern
    NSUInteger _indexQuads;              // quads the pattern holds
    id<MTLBuffer> _mvpBuffer[kMetalRingSets]; // 64-byte MVP upload ring
    NSUInteger _mvpNext;                // next MVP set to write this frame
}

#pragma mark - Factory

- (instancetype) init {
    if (self = [super init]) {
        _device = MTLCreateSystemDefaultDevice();
        if (_device == nil) {
            LogError("MetalRenderEngine", "MTLCreateSystemDefaultDevice returned nil - no Metal device.");
            return nil;
        }
        NSError *err = nil;
        // Resolve the library from the bundle that CONTAINS this code, NOT
        // [NSBundle mainBundle].  Inside the saver host, mainBundle is the
        // host process (the screen-saver engine / System Settings preview),
        // NOT RedPill.saver — so newDefaultLibrary ("Returns the default
        // library for the MAIN bundle", MTLDevice.h) and a mainBundle source
        // fallback BOTH miss the shipped Contents/Resources/default.metallib:
        // the engine comes back nil and the saver renders BLACK.
        // bundleForClass resolves to RedPill.saver in the host and to the
        // repo dir for the CLI test runner (the Glyphs.png precedent), and
        // equals mainBundle for the CLI runner — so the source-fallback path
        // is unchanged there while the host finds the metallib.
        NSBundle *shaderBundle = [NSBundle bundleForClass:[self class]];
        _library = [_device newDefaultLibraryWithBundle:shaderBundle error:&err];
        if (_library == nil) {
            // The Xcode build ships default.metallib.  The CLI test runner
            // has none, so compile MatrixMetalShaders.metal at runtime from
            // the bundle (tests run from the repo dir - the Glyphs.png
            // precedent).
            NSString *shaderPath = [shaderBundle pathForResource:@"MatrixMetalShaders" ofType:@"metal"];
            if (shaderPath != nil) {
                NSString *src = [NSString stringWithContentsOfFile:shaderPath
                                                          encoding:NSUTF8StringEncoding
                                                             error:&err];
                if (src != nil) {
                    _library = [_device newLibraryWithSource:src options:nil error:&err];
                }
            }
            if (_library == nil) {
                NSString *msg = [NSString stringWithFormat:@"Failed to create Metal library: %@",
                                 err.localizedDescription ?: @"no shader source found"];
                LogError("MetalRenderEngine", msg.UTF8String);
                return nil;
            }
        }
        _pipelineState = [self buildPipelineState];
        if (_pipelineState == nil) {
            LogError("MetalRenderEngine", "Failed to build the render pipeline state - engine unusable.");
            return nil;
        }
    }
    return self;
}

// PSO replicating the GL fixed-function state (see the header contract):
// blend SRC_ALPHA/ONE_MINUS_SRC_ALPHA on all components, BGRA8Unorm target,
// NO depth attachment/state, NO culling.  Vertex layout: position Float4
// stride 16 (w=1 CPU-expanded), color Float4 stride 16 (verbatim),
// texcoord Float2 stride 8 (verbatim) - attribute/buffer indices shared
// with the shader via MetalRenderBufferIndex.
- (id<MTLRenderPipelineState>) buildPipelineState {
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = [_library newFunctionWithName:@"matrix_vertex"];
    desc.fragmentFunction = [_library newFunctionWithName:@"matrix_fragment"];
    if (desc.vertexFunction == nil || desc.fragmentFunction == nil) {
        LogError("MetalRenderEngine", "Library is missing matrix_vertex/matrix_fragment.");
        return nil;
    }
    MTLVertexDescriptor *vd = [[MTLVertexDescriptor alloc] init];
    vd.attributes[MetalRenderAttributePosition].format = MTLVertexFormatFloat4;
    vd.attributes[MetalRenderAttributePosition].offset = 0;
    vd.attributes[MetalRenderAttributePosition].bufferIndex = MetalRenderAttributePosition;
    vd.attributes[MetalRenderAttributeColor].format = MTLVertexFormatFloat4;
    vd.attributes[MetalRenderAttributeColor].offset = 0;
    vd.attributes[MetalRenderAttributeColor].bufferIndex = MetalRenderAttributeColor;
    vd.attributes[MetalRenderAttributeTexCoord].format = MTLVertexFormatFloat2;
    vd.attributes[MetalRenderAttributeTexCoord].offset = 0;
    vd.attributes[MetalRenderAttributeTexCoord].bufferIndex = MetalRenderAttributeTexCoord;
    vd.layouts[MetalRenderAttributePosition].stride = 16;
    vd.layouts[MetalRenderAttributePosition].stepRate = 1;
    vd.layouts[MetalRenderAttributePosition].stepFunction = MTLVertexStepFunctionPerVertex;
    vd.layouts[MetalRenderAttributeColor].stride = 16;
    vd.layouts[MetalRenderAttributeColor].stepRate = 1;
    vd.layouts[MetalRenderAttributeColor].stepFunction = MTLVertexStepFunctionPerVertex;
    vd.layouts[MetalRenderAttributeTexCoord].stride = 8;
    vd.layouts[MetalRenderAttributeTexCoord].stepRate = 1;
    vd.layouts[MetalRenderAttributeTexCoord].stepFunction = MTLVertexStepFunctionPerVertex;
    desc.vertexDescriptor = vd;
    // BGRA8Unorm: matches the view's drawable AND the offscreen probe
    // target - a BGRA8 PSO cannot target an RGBA8 texture.
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
    desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    // No depthAttachmentPixelFormat and no depth state: GL ran painter's
    // algorithm with the depth test off and culling disabled.
    NSError *err = nil;
    id<MTLRenderPipelineState> pso = [_device newRenderPipelineStateWithDescriptor:desc error:&err];
    if (pso == nil) {
        NSString *msg = [NSString stringWithFormat:@"Failed to create pipeline state: %@",
                         err.localizedDescription ?: @"unknown error"];
        LogError("MetalRenderEngine", msg.UTF8String);
    }
    return pso;
}

#pragma mark - Draw plan (CPU mirror of MatrixStrip's draw logic)

// Reports ABSOLUTE strip vertex units (the glDrawArrays numbers the old GL
// path received — firstVisibleCell*4 for the main draw, 4*cursorPos for a
// trail), byte-for-byte what the tests pin.  encodeStrips consumes the same
// core plan (computeStripDrawPlan) but converts to the packed range locally.
- (NSArray <MetalDrawCall *> *) drawPlanForStrip:(MatrixStrip *)strip {
    NSMutableArray <MetalDrawCall *> *calls = [NSMutableArray array];
    MetalStripDrawPlan plan;
    computeStripDrawPlan(strip, &plan);
    if (plan.mainCells > 0) {
        MetalDrawCall *main = [MetalDrawCall new];
        main.startVertex = (NSUInteger)(plan.mainStart * 4);
        main.vertexCount = (NSUInteger)(plan.mainCells * 4);
        [calls addObject:main];
    }
    if (plan.trailStart >= 0) {
        // Motion trails: 3 extra draws of the
        // cursor cell's quad.  GL translates the modelview CUMULATIVELY
        // (+j, +2j, +3j) - NOT i*j - and uses constant colors with the
        // color array disabled: (1.0, a0.5), (0.9, a0.4), (0.8, a0.3).
        // jitter uses the strip's OWN tweaked cursorSpeed/cellSize.
        struct MatrixStripParams params = [strip stripParams];
        float jitter = 0.75f * params.cursorSpeed * params.cellSize;
        for (int i = 0; i < 3; i++) {
            float tenths = (float)i * 0.1f;
            MetalDrawCall *t = [MetalDrawCall new];
            t.startVertex = (NSUInteger)(plan.trailStart * 4);
            t.vertexCount = 4;
            t.trailYOffset = (float)(i + 1) * jitter;
            t.usesTrailColor = YES;
            [t setTrailColorR:1.0f - tenths g:1.0f - tenths b:1.0f - tenths a:0.5f - tenths];
            [calls addObject:t];
        }
    }
    return calls;
}

#pragma mark - CPU-side buffer packing (test seam)

// Full-strip packing, semantics unchanged (the tests memcmp the results
// against hand-built expectations): now a thin wrapper over the same
// packCellRange core the encoder uses, with the full range [0..stripSize-1]
// — the output bytes are identical to the pre-ring implementation.
- (void) packStripArrays:(MatrixStrip *)strip
               positions:(float *)outPositions
                  colors:(float *)outColors
              texcoords:(float *)outTexcoords
                indices:(uint32_t *)outIndices
         vertexCount:(NSUInteger *)outVertexCount {
    NSUInteger n = (NSUInteger)[strip stripSize];
    NSUInteger vertexCount = n * 4;
    if (outVertexCount != NULL) {
        *outVertexCount = vertexCount;
    }
    const float *qa = [strip quadArray];
    const float *ca = [strip colorArray];
    const float *ta = [strip textureArray];
    if (qa == NULL || ca == NULL || ta == NULL) {
        LogError("packStripArrays", "Strip arrays are NULL - cannot pack.");
        return;
    }
    if (n == 0) {
        return;
    }
    packCellRange(qa, ca, ta, 0, (int)n - 1,
                  outPositions, outColors, outTexcoords, outIndices);
}

#pragma mark - Encoding

- (void) encodeStrips:(NSArray <MatrixStrip *> *)strips
        commandEncoder:(id<MTLRenderCommandEncoder>)encoder
                 mvp64:(const float *)mvp64
              fogStart:(float)fogStart
                fogEnd:(float)fogEnd
            fogEnabled:(BOOL)fogEnabled
       fogDistanceMode:(int)fogDistanceMode {
    if (encoder == nil || mvp64 == nil) {
        LogError("encodeStrips", "encodeStrips called with nil encoder or MVP matrix.");
        return;
    }
    [encoder setRenderPipelineState:_pipelineState];
    // MVP: upload GLKMatrix4MakePerspective(...).m VERBATIM (64 bytes).
    // GLKit column-major == MSL float4x4 column-major; the tests memcmp
    // against a freshly built matrix, never hardcoded numbers.  RING of
    // kMetalRingSets buffers, rotated with the vertex ring (_ringNext): the
    // old single persistent buffer was memcpy'd every frame while up to
    // frames N-1/N-2 could still be in flight, racing the GPU's reads (the
    // rotation makes set N%3 last written by frame N-3, safe).  The
    // lastMvpBuffer seam reads the most recent set's contents.
    for (NSUInteger i = 0; i < kMetalRingSets; i++) {
        if (_mvpBuffer[i] == nil) {
            _mvpBuffer[i] = [_device newBufferWithLength:64
                                                 options:MTLResourceStorageModeShared];
            if (_mvpBuffer[i] == nil) {
                LogError("encodeStrips", "MVP buffer allocation failed - frame skipped.");
                return;
            }
        }
    }
    id<MTLBuffer> mvpBuffer = _mvpBuffer[_mvpNext];
    _mvpNext = (_mvpNext + 1) % kMetalRingSets;
    _lastMvpBuffer = mvpBuffer;
    memcpy(mvpBuffer.contents, mvp64, 64);
    [encoder setVertexBuffer:mvpBuffer offset:0 atIndex:MetalRenderBufferIndexMVP];
    // Fog scalars: {start, end, enabled, distanceMode} as one float4.  Set
    // on BOTH stages: the vertex stage needs the distance mode (it computes
    // the interpolated eye distance), the fragment stage needs start/end/
    // enabled (it computes the fog factor).
    float fog[4] = {fogStart, fogEnd, fogEnabled ? 1.0f : 0.0f, (float)fogDistanceMode};
    [encoder setVertexBytes:fog length:sizeof(fog) atIndex:MetalRenderBufferIndexFog];
    [encoder setFragmentBytes:fog length:sizeof(fog) atIndex:MetalRenderBufferIndexFog];
    if (_glyphTexture == nil) {
        // The GL path's "someone stole our texture" guard, Metal style:
        // without a bound atlas every fragment's combined alpha is
        // undefined - refuse to draw rather than emit garbage.
        LogError("encodeStrips", "No glyph texture bound; skipping draws.");
        return;
    }
    [encoder setFragmentTexture:_glyphTexture atIndex:0];

    // ARRAY order - painter's algorithm.  Never sort by z (the GL path
    // draws far-to-near because MatrixView inserts new strips at index 0).

    // PASS 1 (sizes): walk the strips once to total the scratch this frame
    // needs and find the largest packed cell count.  No per-strip
    // allocation: the frame's vertex data goes into ONE ring-buffer set at
    // per-strip offsets (see the file-header comment).
    NSUInteger totalBytes = 0;
    NSUInteger maxCells = 0;
    for (MatrixStrip *strip in strips) {
        if (strip == nil) {
            continue;
        }
        MetalStripDrawPlan plan;
        computeStripDrawPlan(strip, &plan);
        if (plan.mainCells <= 0 && plan.trailStart < 0) {
            continue; // skipped strip (no visible cell / count == 0)
        }
        if ([strip quadArray] == NULL || [strip colorArray] == NULL
            || [strip textureArray] == NULL) {
            // The GL path's glIsTexture-class guard: a strip without arrays
            // is skipped entirely (the old path would have uploaded
            // uninitialized staging memory here — strictly worse).
            LogError("encodeStrips", "Strip arrays are NULL - strip skipped.");
            continue;
        }
        NSUInteger cells = (NSUInteger)(plan.hi - plan.lo + 1);
        if (cells > maxCells) {
            maxCells = cells;
        }
        totalBytes += (cells * kMetalCellBytes + kMetalBlockAlign - 1)
                      & ~(kMetalBlockAlign - 1);
    }
    if (totalBytes == 0) {
        return; // nothing to draw (MVP + fog already uploaded)
    }

    // Ring capacity: grow (2x, min 64 KiB) when a frame outgrows the sets.
    // Replacing the old sets is safe while they may be in flight — Metal
    // defers deallocation until the GPU is done with a buffer.
    if (totalBytes > _ringSize) {
        NSUInteger newSize = totalBytes * 2;
        if (newSize < 65536) {
            newSize = 65536;
        }
        for (NSUInteger i = 0; i < kMetalRingSets; i++) {
            id<MTLBuffer> b = [_device newBufferWithLength:newSize
                                                   options:MTLResourceStorageModeShared];
            if (b == nil) {
                LogError("encodeStrips", "Ring buffer allocation failed - frame skipped.");
                return;
            }
            _ring[i] = b;
        }
        _ringSize = newSize;
        _ringNext = 0;
    }
    // Index pattern: the quad->triangle expansion is IDENTICAL for every
    // strip (the indices are LOCAL to each strip's packed range), so ONE
    // process-lifetime buffer holds it, grown on demand; each draw indexes
    // into it at (cell - lo) offsets.  (The old path built a per-strip
    // index buffer every frame.)
    if (maxCells > _indexQuads) {
        NSUInteger cap = maxCells * 2;
        if (cap < 256) {
            cap = 256;
        }
        id<MTLBuffer> ib = [_device newBufferWithLength:cap * 6 * sizeof(uint32_t)
                                                options:MTLResourceStorageModeShared];
        if (ib == nil) {
            LogError("encodeStrips", "Index pattern allocation failed - frame skipped.");
            return;
        }
        uint32_t *idx = (uint32_t *)ib.contents;
        for (NSUInteger q = 0; q < cap; q++) {
            uint32_t b = (uint32_t)(4 * q);
            idx[6*q + 0] = b + 0;
            idx[6*q + 1] = b + 1;
            idx[6*q + 2] = b + 2;
            idx[6*q + 3] = b + 0;
            idx[6*q + 4] = b + 2;
            idx[6*q + 5] = b + 3;
        }
        _indexPattern = ib;
        _indexQuads = cap;
    }

    // PASS 2 (fill + encode): write each strip's VISIBLE range into the
    // current ring set (only the cells the draw plan can reference: the
    // main range plus the trail cell) and bind it at per-strip offsets.
    id<MTLBuffer> ring = _ring[_ringNext];
    _ringNext = (_ringNext + 1) % kMetalRingSets;
    char *base = (char *)ring.contents;
    NSUInteger cursor = 0;
    for (MatrixStrip *strip in strips) {
        if (strip == nil) {
            continue;
        }
        MetalStripDrawPlan plan;
        computeStripDrawPlan(strip, &plan);
        if (plan.mainCells <= 0 && plan.trailStart < 0) {
            continue;
        }
        const float *qa = [strip quadArray];
        const float *ca = [strip colorArray];
        const float *ta = [strip textureArray];
        if (qa == NULL || ca == NULL || ta == NULL) {
            continue; // counted out in pass 1
        }
        NSUInteger cells = (NSUInteger)(plan.hi - plan.lo + 1);
        NSUInteger posOff = cursor;
        NSUInteger colOff = cursor + cells * 64;  // 4 verts * 16B per cell
        NSUInteger tcOff  = cursor + cells * 128; // 4 verts * 8B per cell
        packCellRange(qa, ca, ta, plan.lo, plan.hi,
                      (float *)(base + posOff), (float *)(base + colOff),
                      (float *)(base + tcOff), NULL);
        cursor += (cells * kMetalCellBytes + kMetalBlockAlign - 1)
                  & ~(kMetalBlockAlign - 1);
        [encoder setVertexBuffer:ring offset:posOff atIndex:MetalRenderAttributePosition];
        [encoder setVertexBuffer:ring offset:colOff atIndex:MetalRenderAttributeColor];
        [encoder setVertexBuffer:ring offset:tcOff atIndex:MetalRenderAttributeTexCoord];

        // Main draw (vertex/index ranges LOCAL to the packed range).  The
        // trail uniforms are zeroed — the shader ignores them unless
        // trail.active, matching the old MetalDrawCall-for-main behavior.
        if (plan.mainCells > 0) {
            float trail[2] = {0.0f, 0.0f};
            float color[4] = {0.0f, 0.0f, 0.0f, 0.0f};
            [encoder setVertexBytes:trail length:sizeof(trail) atIndex:MetalRenderBufferIndexTrail];
            [encoder setVertexBytes:color length:sizeof(color) atIndex:MetalRenderBufferIndexTrailColor];
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                                indexCount:(NSUInteger)(plan.mainCells * 6)
                                 indexType:MTLIndexTypeUInt32
                               indexBuffer:_indexPattern
                         indexBufferOffset:(NSUInteger)((plan.mainStart - plan.lo) * 6)
                                          * sizeof(uint32_t)];
        }
        // Motion trails: 3 draws of the cursor cell's quad with cumulative
        // +1j/+2j/+3j model-space Y offsets and constant colors (the shader
        // overrides the color array when trail.active).
        if (plan.trailStart >= 0) {
            struct MatrixStripParams params = [strip stripParams];
            float jitter = 0.75f * params.cursorSpeed * params.cellSize;
            NSUInteger trailOffset = (NSUInteger)(plan.trailStart - plan.lo)
                                     * 6 * sizeof(uint32_t);
            for (int i = 0; i < 3; i++) {
                float tenths = (float)i * 0.1f;
                float trail[2] = {(float)(i + 1) * jitter, 1.0f};
                float color[4] = {1.0f - tenths, 1.0f - tenths, 1.0f - tenths,
                                  0.5f - tenths};
                [encoder setVertexBytes:trail length:sizeof(trail) atIndex:MetalRenderBufferIndexTrail];
                [encoder setVertexBytes:color length:sizeof(color) atIndex:MetalRenderBufferIndexTrailColor];
                [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                                    indexCount:6
                                     indexType:MTLIndexTypeUInt32
                                   indexBuffer:_indexPattern
                             indexBufferOffset:trailOffset];
            }
        }
    }
}

@end