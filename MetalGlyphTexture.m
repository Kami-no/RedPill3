//
//  MetalGlyphTexture.m
//  RedPill — Metal glyph atlas
//

#import "MetalGlyphTexture.h"
#import "MatrixTexture.h"
#import "GLUtils.h"

@interface MetalGlyphTexture () {
    id<MTLDevice> _device;
    id<MTLTexture> _texture;
    NSData *_rgbaData;
    NSUInteger _width;
    NSUInteger _height;
    BOOL _fileLoaded;
}
@end

@implementation MetalGlyphTexture

- (instancetype)initWithDevice:(id<MTLDevice>)device
{
    if (self = [super init]) {
        _device = device;
    }
    return self;
}

- (id<MTLTexture>)texture { return _texture; }
- (NSUInteger)width { return _width; }
- (NSUInteger)height { return _height; }
- (BOOL)fileLoaded { return _fileLoaded; }
- (NSData *)rgbaData { return _rgbaData; }

- (BOOL)loadFromFile:(NSString *)filename
{
    if (_device == nil) {
        LogError("loadFromFile", "MetalGlyphTexture has no MTLDevice — cannot upload the atlas.");
        return FALSE;
    }
    // Bundle-resource resolution: Contents/Resources in the installed
    // saver; the repo dir for the CLI test runner (bundleForClass finds
    // either).
    NSString *filespec = [NSString stringWithFormat:@"%@/%@",
        [[NSBundle bundleForClass:[self class]] resourcePath], filename];
    NSFileManager *fileman = [NSFileManager defaultManager];
    if (![fileman fileExistsAtPath:filespec]) {
        return FALSE; // silent, exactly like MatrixTexture.loadFromFile
    }
    // View-free MatrixTexture + public loadBitmap: — the one decode
    // implementation (the row-flip lives in MatrixTexture, not here).
    MatrixTexture *mt = [[MatrixTexture alloc] init];
    if (![mt loadBitmap:filespec]) {
        NSString *msg = [NSString stringWithFormat:@"loadBitmap failed for %@", filename];
        LogError("loadFromFile", msg.UTF8String);
        return FALSE;
    }
    // `data`/`size`/`rowBytes` are readonly properties (the ivars are
    // @protected — not externally accessible).
    NSUInteger w = (NSUInteger)mt.size.width;
    NSUInteger h = (NSUInteger)mt.size.height;
    NSUInteger stride = mt.rowBytes;
    if (w == 0 || h == 0 || stride == 0 || (stride % w) != 0) {
        LogError("loadFromFile", "Bitmap geometry invalid (zero size or non-integral stride).");
        return FALSE;
    }
    NSUInteger channels = stride / w;
    if (channels != 3 && channels != 4) {
        LogError("loadFromFile", "Unsupported bitmap channel count — need 3 (RGB) or 4 (RGBA).");
        return FALSE;
    }
    // CPU-expand to RGBA: alpha = intensity = r.  The atlas is pinned
    // R==G==B (grayscale intensity ramp — GL_INTENSITY uses intensity as
    // both color and alpha), so a=r is the faithful mirror.
    // Row-major pixel i → row i/w, column i%w (decomposed — correct for
    // any stride, though loadBitmap: always produces packed rows).
    const unsigned char *src = (const unsigned char *)mt.data;
    NSMutableData *rgba = [NSMutableData dataWithLength:w * h * 4];
    unsigned char *dst = (unsigned char *)rgba.mutableBytes;
    for (NSUInteger i = 0; i < w * h; i++) {
        const unsigned char *px = src + (i / w) * stride + (i % w) * channels;
        dst[i * 4 + 0] = px[0];
        dst[i * 4 + 1] = px[1];
        dst[i * 4 + 2] = px[2];
        dst[i * 4 + 3] = px[0];
    }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                             mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> tex = [_device newTextureWithDescriptor:td];
    if (tex == nil) {
        LogError("loadFromFile", "newTextureWithDescriptor returned nil.");
        return FALSE;
    }
    [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
           mipmapLevel:0
             withBytes:rgba.bytes
           bytesPerRow:w * 4];
    _texture = tex; // replaces any previous (idempotent reload; ARC frees it)
    _rgbaData = [rgba copy];
    _width = w;
    _height = h;
    _fileLoaded = TRUE;
    return TRUE;
}

- (void)unloadTexture
{
    // Idempotent (nil stays nil).  Nothing context-bound to leak: ARC
    // releases the texture with the last reference; this nils it
    // explicitly and early.
    _texture = nil;
}

@end