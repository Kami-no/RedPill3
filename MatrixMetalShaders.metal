//
//  MatrixMetalShaders.metal
//  RedPill — Metal shaders for the Matrix screensaver
//
//  These shaders replace the legacy OpenGL fixed-function pipeline:
//    glVertexPointer  → vertex attribute at buffer(4)   (Float4, w=1 CPU-expanded)
//    glColorPointer   → vertex attribute at buffer(5)   (Float4 verbatim)
//    glTexCoordPointer→ vertex attribute at buffer(6)   (Float2 verbatim)
//    glMultMatrixf(P) → MVP float4x4 MTLBuffer at buffer(0), uploaded verbatim
//    glAlphaFunc      → fragment discard on COMBINED alpha (see below)
//    glTexEnvf MODULATE → fragment multiply
//    glBlendFunc SRC_ALPHA/ONE_MINUS_SRC_ALPHA → MTLRenderPipelineColorAttachment
//    fog GL_LINEAR/black → vertex fog distance + fragment factor
//    trail glDisable(GL_COLOR_ARRAY)+glColor4f+glTranslatef → trail uniforms
//
//  Buffer indices are shared with MetalRenderEngine via MetalRenderBufferIndex.
//  Attribute indices 4/5/6 match the MTLVertexDescriptor the engine builds.
//
//  GL state facts this file encodes (the GL path is gone; this is the
//  permanent record):
//  - Alpha test: glAlphaFunc(GL_GEQUAL, 0.0625) applies to the fragment's
//    FINAL alpha after texture env MODULATE — tex.a * color.a, NOT texel.a
//    alone.  0.0625 = 1/16 = 16/256 exactly in 8-bit quantization.
//  - Fog: GL_LINEAR toward black, START=CLIP_NEAR(40), END=CLIP_FAR*1.2(300).
//    GL_FOG_DENSITY is INERT under GL_LINEAR — the prefs slider's only
//    effect is enable/disable (fogEnabled gates it here).  Fog affects RGB
//    only; alpha is unchanged.  GL's modelview is the IDENTITY (the GL path
//    loaded P into GL_PROJECTION, then reset MODELVIEW), so GL's fog reads
//    the true eye position == model space — the vertex pos below, NOT
//    mvp*pos (clip space — see the vertex shader's fog comment).  Default
//    distance is -z_eye; fogDistanceMode==1 flips to |eye_pos| — the
//    one-line flip point the off-axis harness pins empirically.
//  - Trails: GL draws the cursor quad 3 extra times with the color array
//    DISABLED and constant colors (1.0,α0.5),(0.9,α0.4),(0.8,α0.3), and a
//    CUMULATIVE glTranslatef(0, jitter, 0) each iteration (offsets +1j/+2j/
//    +3j).  The offset is applied in MODEL space before MVP and before the
//    fog distance — GL translates the modelview before fog reads it.
//  - Texture: grayscale atlas (R==G==B), uploaded GL_INTENSITY → sampled
//    texel is (I,I,I,I).  GL_LINEAR min+mag filters; default GL_REPEAT
//    wrap (glyph row 0 samples v up to exactly 1.0, where repeat blends
//    rows 255/0).
//

#include <metal_stdlib>
using namespace metal;

#pragma mark - Inputs / outputs

// Vertex attributes (indices match the engine's MTLVertexDescriptor).
struct VertexIn {
    float4 position [[attribute(4)]]; // (x,y,z,1) — w CPU-expanded
    float4 color    [[attribute(5)]]; // colorArray verbatim
    float2 texCoord [[attribute(6)]]; // textureArray verbatim
};

struct VertexOut {
    float4 position [[position]];
    float4 color;
    float2 texCoord;
    float  fogDistance; // interpolated to the fragment, like GL's fog coord
};

#pragma mark - Vertex shader

vertex VertexOut matrix_vertex(
    VertexIn in [[stage_in]],
    constant float4x4 &mvp       [[buffer(0)]], // GLKMatrix4MakePerspective(...).m verbatim
    constant float2   &trail     [[buffer(1)]], // {yOffset, active}
    constant float4   &trailColor[[buffer(2)]], // constant trail RGBA
    constant float4   &fog       [[buffer(3)]]  // {start, end, enabled, distanceMode}
) {
    VertexOut out;

    // Trail Y offset: model space, BEFORE MVP and before the fog distance
    // (GL translates the modelview cumulatively, then fog reads the
    // translated eye position).
    float4 pos = in.position;
    if (trail.y > 0.5) {
        pos.y += trail.x;
    }
    out.position = mvp * pos;

    // Trail draws disable the color array and use the constant color;
    // MODULATE still applies to it in the fragment shader.
    out.color = (trail.y > 0.5) ? trailColor : in.color;
    out.texCoord = in.texCoord;

    // Fog coordinate — EYE space, NOT clip space.  GL's modelview here is
    // the IDENTITY (the GL path loaded P into GL_PROJECTION, then reset
    // MODELVIEW), so GL's fog reads distances from the true eye position
    // == model space: the trail-adjusted pos above (GL translates the
    // modelview, then fog reads the translated position).  Computing fog
    // from mvp*pos (clip space) instead puts -z at/below CLIP_NEAR for
    // every in-frustum vertex, clamping f to 1 everywhere — fog invisible
    // (pinned by MetalRenderEngineTests
    // testGpuProbeFogGoldenPerspectiveMvp).  Default: -z_eye.  The
    // mode==1 flip point: length(eye.xyz).  One-line change; the harness
    // decides.
    float4 eye = pos; // trail-adjusted model space == GL eye space (MV = I)
    out.fogDistance = (fog.w < 0.5) ? -eye.z : length(eye.xyz);

    return out;
}

#pragma mark - Fragment shader

fragment float4 matrix_fragment(
    VertexOut in [[stage_in]],
    texture2d<float> glyphTexture [[texture(0)]],
    constant float4 &fog [[buffer(3)]] // {start, end, enabled, distanceMode}
) {
    // GL_LINEAR min+mag, default GL_REPEAT wrap.
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::repeat
    );

    // Grayscale atlas: sampled texel is (I,I,I,I) — intensity drives rgb
    // (MODULATE) and alpha (alpha test + blend) alike.
    float4 texel = glyphTexture.sample(s, in.texCoord);

    // Alpha test on the COMBINED alpha after MODULATE — glAlphaFunc
    // (GL_GEQUAL, 0.0625) sees tex.a * color.a, not texel.a alone.
    // 0.0625 = 1/16 = 16/256 in 8-bit quantization.
    float a = texel.a * in.color.a;
    if (a < 0.0625f) {
        discard_fragment();
    }

    // MODULATE: rgb = texel.rgb * color.rgb.
    float3 rgb = texel.rgb * in.color.rgb;

    // Fog GL_LINEAR toward black: f = clamp((end - d)/(end - start), 0, 1),
    // rgb *= f, alpha unchanged.  d is the interpolated vertex fog distance
    // (GL computes the fog coordinate per-vertex and interpolates it too).
    // fogEnabled is the slider's only effect — density is inert.
    if (fog.z > 0.5) {
        float f = clamp((fog.y - in.fogDistance) / (fog.y - fog.x), 0.0f, 1.0f);
        rgb *= f;
    }

    return float4(rgb, a);
}