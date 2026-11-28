//
//  MetalGlyphTexture.h
//  RedPill — Metal glyph atlas
//
//  The glyph atlas: loads Glyphs.png via MatrixTexture's public loadBitmap:
//  (one decode implementation — the row-flip lives there, not here),
//  CPU-expands it to RGBA with alpha = intensity = r (the atlas is pinned
//  R==G==B by tests; the GL atlas used GL_INTENSITY, which uses intensity
//  as BOTH color and alpha, so this mirror keeps shader sampling
//  identical and makes readback comparison a trivial same-format blit),
//  and uploads a 256×256 RGBA8Unorm texture via replaceRegion
//  (bytesPerRow = width·4).
//

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

@interface MetalGlyphTexture : NSObject

// The uploaded atlas — nil until a successful loadFromFile:, nil after
// unloadTexture.  Usage flags: ShaderRead (engine sampling) | RenderTarget
// (lets the tests blit-read it back for exact byte comparison; harmless
// for sampling).
@property (nonatomic, readonly, strong, nullable) id<MTLTexture> texture;

// Atlas dimensions — 0 until loaded.
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;

// Has a file been loaded successfully?  (Mirrors MatrixTexture.fileLoaded.)
@property (nonatomic, readonly) BOOL fileLoaded;

// The CPU-expanded RGBA source buffer (width·height·4, alpha = r) —
// exactly the bytes uploaded via replaceRegion.  TEST SEAM: tests
// byte-compare a texture readback against this (exact memcmp, no
// tolerance — blit RGBA8→RGBA8 is a pure copy).
@property (nonatomic, readonly, strong, nullable) NSData *rgbaData;

// device may be nil: init still returns self (never nil — the
// MatrixMetalView pattern, encoded as the nonnull instancetype return);
// loadFromFile: then LogErrors and returns NO.
- (nonnull instancetype)initWithDevice:(id<MTLDevice> _Nullable)device;

// Resolves filename against the bundle's resources (Contents/Resources
// in the installed saver; the repo dir for the CLI test runner).
// Returns NO for a missing file (silent), or for a nil device / decode /
// upload failure (LogError).  Idempotent: reloading replaces the texture
// (the old one is released by ARC).
- (BOOL)loadFromFile:(NSString * _Nonnull)filename;

// Explicitly release the GPU resource while it is still usable;
// idempotent.  There is no context-bound ID to leak (ARC frees the
// texture with the last reference) — this exists for explicit lifecycle
// control and freeing VRAM early.  CPU-side rgbaData/flags are kept.
- (void)unloadTexture;

@end