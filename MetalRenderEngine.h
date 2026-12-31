//
//  MetalRenderEngine.h
//  RedPill — Metal render engine
//
//  A complete, test-verified Metal renderer that consumes MatrixStrip's
//  packed vertex/color/texcoord arrays VERBATIM and replicates the legacy
//  GL fixed-function state exactly (the GL path is gone; the state contract
//  below is its documented record).  MatrixMetalView owns an engine and is
//  the saver's live draw path.
//
//  GL state replicated (permanent record — the GL path is gone):
//  - Projection: GLKMatrix4MakePerspective(45°·π/180, aspect, 40, 250).m
//    uploaded VERBATIM as a 64-byte MTLBuffer (GLKit column-major == MSL
//    float4x4 column-major; identity modelview in GL, so MVP == P).
//  - NO depth test, NO culling — painter's algorithm; strips drawn in
//    ARRAY order (far-to-near).  The engine must NOT z-sort.
//  - Blend GL_SRC_ALPHA / GL_ONE_MINUS_SRC_ALPHA on ALL components.
//  - Alpha test GL_GEQUAL 0.0625 on the COMBINED fragment alpha after
//    MODULATE (tex.a × color.a) — not texel.a alone.
//  - Texture env MODULATE: rgb = texel.rgb × color.rgb, a = tex.a × color.a.
//  - Fog GL_LINEAR, black, START=40 (CLIP_NEAR), END=300 (CLIP_FAR×1.2);
//    GL_FOG_DENSITY is INERT under GL_LINEAR — the slider only gates
//    fog on/off (fogEnabled).  Fog affects RGB only.
//  - Motion trails: 3 extra draws of the cursor cell's quad at cumulative
//    +1j/+2j/+3j model-space Y offsets (j = 0.75·cursorSpeed·cellSize from
//    the strip's OWN tweaked params), constant colors (1.0,α0.5),
//    (0.9,α0.4), (0.8,α0.3) — GL disables the color array for them.
//    Both skip cases (firstVisibleCell < 0 and count == 0) also skip
//    the trails.
//

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import "MatrixStrip.h"
#import "MatrixStripParams.h"

#pragma mark - Draw plan

// One GL-equivalent draw call, mirroring MatrixStrip's draw logic exactly.
// Exposed as DATA so ranges/trails are testable without a GPU.
// startVertex/vertexCount are in GL_QUADS *vertex* units (the same numbers
// glDrawArrays receives): the main draw is (firstVisibleCell·4,
// (1+lastcell−firstVisibleCell)·4); a trail draw is (4·cursorPos, 4).
@interface MetalDrawCall : NSObject

// First vertex to draw.
@property (nonatomic) NSUInteger startVertex;
// Number of vertices (always a multiple of 4).
@property (nonatomic) NSUInteger vertexCount;
// Model-space Y added to every vertex BEFORE MVP and before the fog
// distance — GL translates the modelview cumulatively for the trails, and
// fog reads the translated eye position.  0.0 for the main draw.
@property (nonatomic) float trailYOffset;
// When YES the draw overrides the per-vertex color with trailColor (GL
// disables GL_COLOR_ARRAY for trail draws).
@property (nonatomic) BOOL usesTrailColor;
// trailColor RGBA — valid only when usesTrailColor.  Set via
// setTrailColorR:g:b:a: (trails are (1.0,1.0,1.0,0.5), (0.9,0.9,0.9,0.4),
// (0.8,0.8,0.8,0.3) for i = 0..2).
- (void) setTrailColorR:(float)r g:(float)g b:(float)b a:(float)a;
- (const float * _Nonnull) trailColor;

@end

#pragma mark - Engine

// Buffer indices — explicit and consistent between engine and shader.
typedef NS_ENUM(NSUInteger, MetalRenderBufferIndex) {
    // Uniforms (setVertexBytes / MTLBuffer):
    MetalRenderBufferIndexMVP        = 0, // 64-byte MTLBuffer (persistent): GLKMatrix4.m verbatim
    MetalRenderBufferIndexTrail      = 1, // bytes: float2 {trailYOffset, trailActive}
    MetalRenderBufferIndexTrailColor = 2, // bytes: float4 trail RGBA
    MetalRenderBufferIndexFog        = 3, // bytes: float4 {start, end, enabled, distanceMode}
    // Vertex attributes (setVertexBuffer at per-strip offsets into ONE
    // ring-buffer set — three shared-memory MTLBuffers rotated per frame,
    // grown on demand; the index pattern is a separate process-lifetime
    // buffer, identical for every strip):
    MetalRenderAttributePosition     = 4, // Float4 stride 16 — (x,y,z,1), w CPU-expanded
    MetalRenderAttributeColor        = 5, // Float4 stride 16 — colorArray verbatim
    MetalRenderAttributeTexCoord     = 6, // Float2 stride 8  — textureArray verbatim
};

@interface MetalRenderEngine : NSObject

@property (nonatomic, readonly, strong, nonnull) id<MTLDevice> device;
@property (nonatomic, readonly, strong, nonnull) id<MTLLibrary> library;
@property (nonatomic, readonly, strong, nullable) id<MTLRenderPipelineState> pipelineState;

// Glyph atlas: RGBA8Unorm 256×256 with alpha = intensity — the GL path
// uploaded GL_INTENSITY from RGB, so a sampled texel is (I,I,I,I) and
// intensity drives BOTH rgb and alpha.  MetalGlyphTexture produces it;
// the tests synthesize it.  encodeStrips: refuses to draw (LogError)
// when this is nil.
@property (nonatomic, strong, nullable) id<MTLTexture> glyphTexture;

// TEST SEAM: the MTLBuffer the most recent encodeStrips: call uploaded the
// MVP into (one of the kMetalRingSets rotation sets — contents == the mvp64
// argument verbatim, 64 floats).  The MVP test memcmps this against a
// freshly built GLKMatrix4MakePerspective, never hardcoded numbers.
@property (nonatomic, readonly, strong, nullable) id<MTLBuffer> lastMvpBuffer;

// Factory: MTLCreateSystemDefaultDevice → newDefaultLibrary → fallback
// newLibraryWithSource compiling MatrixMetalShaders.metal from the bundle
// (the CLI test runner has no default.metallib; tests run from the repo
// dir — the Glyphs.png precedent) → LogError on failure.  Returns nil only
// when no Metal device or no compilable library/pipeline exists; tests
// assert non-nil LOUDLY (no GPU must never silently skip — suite invariant).
- (nullable instancetype) init;

// CPU draw plan for one strip — mirrors MatrixStrip's ranges, skip cases
// and trails exactly (see header contract).  Empty array when the strip is
// skipped (firstVisibleCell < 0 or count == 0; both also skip the trails).
// Never z-sorts: the caller's array order IS the draw order.
- (NSArray <MetalDrawCall *> * _Nonnull) drawPlanForStrip:(MatrixStrip * _Nullable)strip;

// TEST SEAM: CPU-side packing of a strip's FULL arrays into the GPU layouts
// the PSO consumes.  encodeStrips: packs the same core (packCellRange) but
// only the VISIBLE range per strip; this seam pins the byte layout for the
// full strip, and tests memcmp the results against hand-built
// expectations.  All out buffers must hold:
//   positions:   vertexCount·4 floats, (x,y,z,1) expanded from quadArray
//   colors:      vertexCount·4 floats, colorArray verbatim
//   texcoords:   vertexCount·2 floats, textureArray verbatim
//   indices:     vertexCount/4·6 uint32 — per quad (BL,BR,TR,BL,TR,TL),
//                GL_QUADS → Metal triangle list expansion
//   outVertexCount: vertexCount (stripSize·4), set on return
- (void) packStripArrays:(MatrixStrip * _Nullable)strip
               positions:(float * _Nullable)outPositions
                  colors:(float * _Nullable)outColors
              texcoords:(float * _Nullable)outTexcoords
                indices:(uint32_t * _Nullable)outIndices
         vertexCount:(NSUInteger * _Nullable)outVertexCount;

// Encode all strips into a render command encoder, in ARRAY order
// (painter's algorithm — no depth, no z-sort).  mvp64 is 64 floats: a
// freshly built GLKMatrix4MakePerspective(...).m uploaded verbatim.  Fog
// replicates the GL state: GL_LINEAR toward black, start/end as given
// (GL uses CLIP_NEAR / CLIP_FAR·1.2), gated by fogEnabled (density is
// inert).  fogDistanceMode: 0 = -z_eye (default); 1 = |eye_pos| — the
// one-line flip point in the vertex shader; both modes are pinned by
// MetalRenderEngineTests.
//
// Buffer lifecycle: the frame's vertex data is written into ONE ring-buffer
// set (three shared-memory MTLBuffers rotated per frame, so a frame never
// overwrites a buffer the GPU may still be reading) at per-strip offsets,
// packing only each strip's VISIBLE cell range (main range + trail cell —
// everything the draw plan can reference).  The bytes the GPU sees and the
// draw ranges are identical to the old per-strip-buffer path.
- (void) encodeStrips:(NSArray <MatrixStrip *> * _Nullable)strips
        commandEncoder:(id<MTLRenderCommandEncoder> _Nullable)encoder
                 mvp64:(const float * _Nullable)mvp64
              fogStart:(float)fogStart
                fogEnd:(float)fogEnd
            fogEnabled:(BOOL)fogEnabled
       fogDistanceMode:(int)fogDistanceMode;

@end