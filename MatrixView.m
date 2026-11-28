// This file is part of Red Pill
// A 3D OpenGL "Matrix" screensaver for Mac OS X
// Copyright (C) 2002, 2003 mathew <meta@pobox.com>
// Copyright (C) 2016 px3 <rr@rdsroot.net>
//
// Red Pill is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, write to the Free Software
// Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
// or visit <URL:http://www.fsf.org/>

#import "MatrixView.h"
#import <AppKit/AppKit.h>
#import <AppKit/NSAttributedString.h>
#import "MatrixMacros.h"
#import "MatrixStripParams.h"
#import <GLKit/GLKMatrix4.h>
// The engine type is only forward-declared by MatrixMetalView.h, so reaching
// metalView.engine.device / .glyphTexture needs the full interface.
#import "MetalRenderEngine.h"

// Private Metal rendering helpers — internal, no external callers (verified
// across the tree).  renderStrips: is the shared per-frame render helper
// used by drawMetal (full frame) and the
// shared per-frame render helper used by drawMetal (full frame) and the
// clear-only paths (startAnimation pre-clear, blanking) with nil strips.
@interface MatrixView ()
{
}
- (void)initMetal;
- (void)resizeMetal:(int)width :(int)height;
- (void)drawMetal;
- (void)renderStrips:(NSArray <MatrixStrip *> * _Nullable)strips;
- (void)updateScreenAssignment;
- (void)screenParametersChanged:(NSNotification *)n;
@end

@implementation MatrixView

/// SECTION ONE
/// Core ScreenSaverView method implementations

// Override setFrameSize to resize the Metal universe too.
- (void)setFrameSize:(NSSize)newSize
{
   [super setFrameSize:newSize];
   if (metalView != nil) {
      [metalView setFrameSize:newSize];
      [self resizeMetal:(int)newSize.width :(int)newSize.height];
   }
}

// Constructor to initialize a screensaver in the specified rectangular frame.
// The frame may be a full screen, or a preview window.
- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)previewmode
{
   isPreview = previewmode;
   // Initialize the superclass to set up the environment for the screensaver
   self = [super initWithFrame:frame isPreview:isPreview];
   if (self == nil) {
      LogError("initWithFrame", "Failed to initialize screensaver environment. Not my fault.");
      return nil;
   }

   // Work out what our defaults are called
   NSBundle *bundle = [NSBundle bundleForClass:[self class]];
   NSString *identifier = [bundle bundleIdentifier];
   if(identifier == nil) {
      LogError("initWithFrame", "Trying to initialize preferences but identifier is nil!");
      return nil;
   }
   ScreenSaverDefaults *defaults = [ScreenSaverDefaults defaultsForModuleWithName:identifier];
   // Create and register an array of "default defaults"
   // Note that since the screensaver parameters are mostly between 0 and something < 1 internally,
   // and UI sliders only have a resolution of 0.1, we multiply 'em all by 100, so 0.15 becomes 15.
   NSDictionary *defdefs = @{STRIPS_KEY: STRIPS_DEFAULT,
      VELOCITY_KEY: VELOCITY_DEFAULT,
      DEPTH_KEY: DEPTH_DEFAULT,
      CYCLING_KEY: CYCLING_DEFAULT,
      FALLING_KEY: FALLING_DEFAULT,
      CURSOR_KEY: CURSOR_DEFAULT,
      FOG_KEY: FOG_DEFAULT,
      TOPSTART_KEY: TOPSTART_DEFAULT,
      MAINONLY_KEY: MAINONLY_DEFAULT};
   [defaults registerDefaults:defdefs];
   // Now load either those defaults, or the user's prior choice of preferences
   [self loadDefaults:nil];

   // Work out if we're running on the main display
   // This lets us offer a "run on main screen only" option for when the renderer doesn't like running two monitors
   // (the containment logic lives in isMainScreenForOrigin:isPreview: —
   // see there for the history, including the original "always main" bug).
   [self updateScreenAssignment];

   // If we're running in preview mode, we need to set up a notification so the preferences dialog
   // can tell us when we need to reload our parameters to show the changes.
   // Note that the notification center should always be set up, otherwise it's possible to cause
   // race conditions that result in a crash by clicking buttons quickly and repeatedly.
   [[NSNotificationCenter defaultCenter]
      addObserver:self
         selector:@selector(loadDefaults:)
             name:PREFS_NOTIFICATION
           object:nil];

   // Re-evaluate which screen we're on when the display configuration
   // changes (plug/unplug, rearrange, resolution switch).  isMainScreen
   // used to be computed ONCE here at init, so "main screen only" could
   // keep drawing on (or keep blanking) a display that had since moved —
   // wrong until the saver process restarted.  The handler just re-runs
   // updateScreenAssignment; drawRect/animateOneFrame pick the new flag up
   // on the next frame.
   [[NSNotificationCenter defaultCenter]
      addObserver:self
         selector:@selector(screenParametersChanged:)
             name:NSApplicationDidChangeScreenParametersNotification
           object:nil];

   // Create the Metal view.  Real frame — NOT NSZeroRect: an MTKView zero
   // frame yields zero-size drawables forever.  MatrixMetalView's designated
   // init NEVER returns nil (a nil device LogErrors and renders black), so
   // there is no "failed to initialize" nil path here.  [self bounds] makes
   // the MTKView fill the saver view; setFrameSize: keeps it in step.
   // Black-screen fix (compositing): make the saver view layer-backed
   // BEFORE the Metal subview joins, so its CAMetalLayer composites reliably
   // in the screensaver host.  A CAMetalLayer inside a non-layer-backed
   // hierarchy can present to a drawable that never reaches the screen — the
   // host renders black even though the engine produced pixels.  MTKView is
   // layer-backed on its own; this backstops the parent so the whole
   // hierarchy is in the window's layer tree.
   self.wantsLayer = YES;
   metalView = [[MatrixMetalView alloc] initWithFrame:[self bounds]];
   // We do the actual per-frame Metal work later (drawRect → drawMetal)
   didMetalInit = FALSE;
   // Make the Metal view a subview of us
   [self addSubview:metalView];
   // Under ARC the view hierarchy retains metalView for us (addSubview:)
   // Black-screen fix (degenerate projection): seed the aspect ratio from
   // the initial frame NOW.  resizeMetal: (aspectRatio's ONLY setter) runs
   // from setFrameSize:, which the host may not call before the first
   // drawRect — and metalView is created after [super initWithFrame:], so a
   // resize that lands during super-init is skipped (metalView == nil guard).
   // With aspectRatio == 0, renderStrips:'s GLKMatrix4MakePerspective(fov, 0,
   // 40, 250) produces m[0][0] = inf, clipping EVERY vertex's x to +/-inf:
   // the whole scene projects to nothing while encodeStrips still "succeeds"
   // (lastMvpBuffer non-null — a false positive).  Proven offscreen:
   // aspect-0 -> 0/307200 px vs aspect-OK -> 159 px on the SAME strips/engine/
   // texture.  Seeding it means the first frame is correct even if no resize
   // ever arrives; a later setFrameSize -> resizeMetal: overwrites it with
   // the same value.
   [self resizeMetal:(int)[self bounds].size.width :(int)[self bounds].size.height];
   // Set the animation speed
   [self setAnimationTimeInterval:1/30.0];
   // Initialize the parameters which aren't editable in the dialog box.
   // The idea is to parameterize everything in advance, so that you can
   // change what's editable in the dialog without too much pain.
   saverParams.cellSize = 2.0;
   saverParams.maxCellLife = 120;
   saverParams.numGlyphs = NUM_GLYPHS;
   saverParams.cursorChangeProbability = 20;
   saverParams.cursorLiveProbability = 30;
   saverParams.cursorStaticProbability = 30;
   saverParams.cursorEmptyProbability = 10;
   saverParams.framesPerLivingCellChange = 3;
   saverParams.minDepth = CLIP_NEAR;
   saverParams.spawnChance = 0.2;
   return self;
}

// Handle a change of preferences/configuration
// Which screen this saver is on — a pure function of origin + preview over
// the NSScreen enumeration, so it is testable headless (MatrixViewTests
// calls it directly; instantiating a ScreenSaverView needs an AppKit
// context the CLI runner doesn't have).  Routes: init (once) and
// screenParametersChanged: (every display configuration change).
+ (BOOL)isMainScreenForOrigin:(NSPoint)origin isPreview:(BOOL)isPreview
{
   if (isPreview) {
      // The preview pane always renders (it lives in the prefs window,
      // which is by definition on the active/main display).
      return YES;
   }
   // Find the screen that actually contains this saver's frame and compare
   // *that* to the main screen.  The original code compared
   // [NSScreen mainScreen] to [[NSScreen screens] firstObject], which is
   // effectively always true and never looked at where this instance is
   // running — so "main only" never blanked a secondary display.
   NSScreen *myScreen = nil;
   for (NSScreen *screen in [NSScreen screens]) {
      if (NSPointInRect(origin, [screen frame])) {
         myScreen = screen;
         break;
      }
   }
   if (myScreen == nil) {
      // No screen contains our origin (odd geometry) — assume main.
      myScreen = [NSScreen mainScreen];
   }
   return (myScreen == [NSScreen mainScreen]);
}

// Re-read the screen assignment into isMainScreen (init + the
// display-configuration observer).
- (void)updateScreenAssignment
{
   isMainScreen = [MatrixView isMainScreenForOrigin:[self frame].origin
                                          isPreview:isPreview];
}

// NSApplicationDidChangeScreenParametersNotification handler — fires on
// display plug/unplug, arrangement and resolution changes.  drawRect and
// animateOneFrame consult isMainScreen every frame, so the new value takes
// effect on the next frame with no other coordination.
- (void)screenParametersChanged:(NSNotification *)n
{
   [self updateScreenAssignment];
}

- (void)loadDefaults:(NSNotification *) n
{
   // Work out what our defaults are called
   NSString *identifier = [[NSBundle bundleForClass:[self class]] bundleIdentifier];
   if(identifier == nil) {
      LogError("loadDefaults", "Trying to load preferences but identifier is nil.");
      return;
   }
   // Load defaults
   ScreenSaverDefaults *defaults = [ScreenSaverDefaults defaultsForModuleWithName:identifier];
   // Scale the values appropriately and set the saver parameters
   saverParams.maxStrips = [defaults floatForKey:STRIPS_KEY];
   saverParams.driftSpeed = [defaults floatForKey:VELOCITY_KEY] / 100.0;
   saverParams.maxDepth = [defaults floatForKey:DEPTH_KEY];
   saverParams.colorCycleSpeed = [defaults floatForKey:CYCLING_KEY] / 100.0;
   saverParams.colorFallSpeed = [defaults floatForKey:FALLING_KEY] / 100.0;
   saverParams.cursorSpeed = [defaults floatForKey:CURSOR_KEY] / 100.0;
   saverParams.fogDensity = [defaults floatForKey:FOG_KEY] / 100.0;
   saverParams.minStartY = ([defaults boolForKey:TOPSTART_KEY] ? 1.0 : 0.0);
   mainScreenOnly = ([defaults boolForKey:MAINONLY_KEY] ? 1 : 0);
   // Fog is passed PER FRAME (there is no persistent fog state to push):
   // drawMetal → renderStrips: computes fogEnabled = (fogDensity != 0) and
   // hands fogStart/fogEnd to renderFrame, so a prefs change takes effect on
   // the next frame automatically.  GL_FOG_DENSITY stays INERT under
   // GL_LINEAR (faithful — do not "fix"); the slider's only visual effect
   // is fog on/off at density==0.
}

- (void)startAnimation
{
   // Anything to do?
   if (mainScreenOnly && !isMainScreen) {
      return;
   }

   if (metalView == nil) {
      LogError("startAnimation", "OS called startAnimation before the Metal view initialized. This should not happen.");
      return;
   }
   // Clear the screen to black, so that the screensaver fades to black.
   // A clear-only frame (nil strips → renderFrame clears (0,0,0,0), encodes
   // nothing, presents).
   [self renderStrips:nil];
   // Allocate the texture storage object if necessary
   if (matrixGlyphs == nil) {
      // The device comes from the engine (MatrixMetalView exposes engine,
      // not device); a nil device (no GPU) yields a texture-less atlas that
      // renders black — loud, not a silent skip (the MatrixMetalView pattern).
      matrixGlyphs = [[MetalGlyphTexture alloc] initWithDevice:metalView.engine.device];
   }
   // Load and bind the texture bitmap
   if (![matrixGlyphs fileLoaded]) {
      // Load the PNG of glyphs
      [matrixGlyphs loadFromFile:@"Glyphs.png"];
   }
   // Wire the loaded atlas into the engine so renderFrame's encodeStrips
   // samples it.  This MUST happen here (not only in initMetal): drawRect
   // can run before startAnimation (the OS does this "quite a lot" — see
   // animateOneFrame/drawMetal), and didMetalInit prevents re-init — so
   // wiring only in initMetal would leave engine.glyphTexture nil forever in
   // that order.  startAnimation always runs before the first real frame, so
   // it is the authoritative wiring site; initMetal re-wires defensively.
   metalView.engine.glyphTexture = matrixGlyphs.texture;
   // Set up some parameters
   x = 0.0;
   y = 0.0;
   [super startAnimation];
}

- (void)stopAnimation
{
   // Release the textures and strips
   if (matrixGlyphs != nil) {
      // very important! Free the texture explicitly while it's still usable
      // — dealloc-time release is fragile.  MetalGlyphTexture.unloadTexture
      // nils the MTLTexture reference; idempotent.
      [matrixGlyphs unloadTexture];
      matrixGlyphs = nil;
   }
   // Also drop the engine's reference to the atlas so the MTLTexture is
   // actually released — the engine holds it strongly across stop/start, so
   // without this the texture lingers in VRAM until the next startAnimation
   // re-wires it.  Setting a property on a nil engine/metalView is a safe
   // no-op.
   metalView.engine.glyphTexture = nil;
   if (matrixStrips != nil) {
      [matrixStrips removeAllObjects];
      matrixStrips = nil;
   }
   [super stopAnimation];
}

// Draw the current frame
- (void)drawRect:(NSRect)rect
{
   [super drawRect:rect];


   // Initialize Metal if necessary.  The persistent render state lives in
   // the engine's render pipeline state (created with the engine) + the
   // shader; fog start/end/enabled and the MVP are passed PER FRAME
   // (renderStrips:), so there is no persistent state to initialize here.
   // initMetal is a guard + defensive atlas wiring (startAnimation is the
   // authoritative wiring site).
   if (!didMetalInit) {
      didMetalInit = TRUE;
      [self initMetal];
   }

   if (metalView == nil) {
     return;
   }

   if (mainScreenOnly && !isMainScreen) {
     // Blanking path: clear-only frame.  Metal's renderFrame always presents
     // (commits), so there is no flush distinction to mirror; this and
     // startAnimation's pre-clear are both clear-only renderStrips:nil, kept
     // as separate call sites.
     [self renderStrips:nil];
     return;
   }

   [self drawMetal];

   // No flush needed — renderFrame presents the drawable (commit) inside
   // drawMetal.
}

- (void)animateOneFrame
{
float xs,ys;
float d;
int cells;
MatrixStrip *strip;
MatrixStrip *newstrip;
long maxi;
int newstripi;
int i;
struct MatrixStripParams tweaked;


   if (metalView == nil) {
      LogError("animateOneFrame", "OS called animateOneFrame before the Metal view initialized. This should not happen.");
      return;
   }

   // Anything to do?
  if (mainScreenOnly && !isMainScreen) {
    return;
  }

   if (matrixGlyphs == nil) {
      // Unfortunately the OS calling "draw frame" before "initialize screensaver" happens quite a lot,
       // and shouldn't be reported as an error
      return;
   }

   // Allocate the array of matrix strips if necessary
   if (matrixStrips == nil) {
      matrixStrips = [[NSMutableArray alloc] init];
   }
   // If the number of Matrix strips is less than the max, create another every now and again
   maxi = [matrixStrips count];
   if ((maxi < saverParams.maxStrips) && (RANDOM_FLOAT_01 < saverParams.spawnChance)) {
      // Copy the current parameters
      tweaked = saverParams;
      // If the velocity is 0, we make the depth random
      if (saverParams.driftSpeed == 0.0) {
         d = -CLIP_NEAR - RANDOM_FLOAT_01 * (CLIP_FAR - CLIP_NEAR);
      } else {
         // Depth is whatever the current parameters are, only negative (away from the viewer)
         d = -saverParams.maxDepth;
      }
      // Work out range of X and Y at that depth
       ys = -d * TAN_FOV;
      xs = ys * aspectRatio;
       // Position the strip
      x = xs * RANDOM_FLOAT_11;
      y = saverParams.cellSize + ys * (saverParams.minStartY == 0.0 ? RANDOM_FLOAT_01 : saverParams.minStartY);
      // Work out how many cells it needs to cover the screen vertically
      cells = (int) ((y + ys) / saverParams.cellSize / QUAD_SQUISH_FACTOR) + 2;
      // Tweak the cursor speed a bit, randomly
       tweaked.cursorSpeed = saverParams.cursorSpeed + 0.2 * RANDOM_FLOAT_01;
       // I guess we could tweak the other parameters to vary things a bit, but it looks good enough anyway
      // Now create a strip
      newstrip = [[MatrixStrip alloc] initWithCells:cells x:x y:y z:d params:tweaked];
      newstripi = -1;
      // Add it to the array
       if (saverParams.driftSpeed == 0.0) {
          // In "zero velocity mode", we need to find the first strip that's in front of this one
          for (i = 0; i < maxi; i++) {
             strip = matrixStrips[i];
             if ([strip z] > d) {
                break;
             }
          }
          [matrixStrips insertObject:newstrip atIndex:i];
       } else {
          // In regular mode, strips are always added at the back
          if (maxi == 0) {
             // Adding first strip to array, so add it to the end
             [matrixStrips addObject:newstrip];
          } else {
             // Add it to the start of the array
             [matrixStrips insertObject:newstrip atIndex:0];
          }
       }
      // Under ARC the array retains the strip for us; nothing to release
   }
   // Animate all the strips
   maxi = [matrixStrips count];
   for (i = 0; i < maxi; i++) {
      strip = matrixStrips[i];
      if ([strip animateSelfIsComplete]) {
         // Strip has finished doing anything interesting, so delete it from the array
         // Note that the array releases it for us
         [matrixStrips removeObjectAtIndex:i];
         // The array is now one smaller, and we need to loop over the same index again
         i -= 1;
         maxi -= 1;
         // Plus we can now spawn new strips faster
         // (Intentional: never reset — after the first completion the spawn
         // rate ratchets up by 0.05 per completion, up to 1.0.)
         if (saverParams.spawnChance < 1.0) {
            saverParams.spawnChance += 0.05;
         }
      }
   }
   // Trigger a rectangle redraw
   [self setNeedsDisplay:YES];
}

/// SECTION TWO
/// Everything Metal

// Initialize Metal
- (void)initMetal
{
   // Check there's a Metal view before we continue
   if (metalView == nil) {
      LogError("initMetal", "Screensaver called initMetal before the Metal view initialized. This should not happen.");
      return;
   }
   // The GL path set persistent context state at this point — shade model
   // (GL_FLAT), texenv MODULATE, texture enable, alpha test (GEQUAL 0.0625),
   // blend (SRC_ALPHA/ONE_MINUS_SRC_ALPHA), fog mode/color/density/start/end,
   // and the three client-array enables.  ALL of that lives in the engine's
   // render pipeline state (created with the engine: blend
   // SRC_ALPHA/ONE_MINUS_SRC_ALPHA on RGB+A, no depth, no cull) and the
   // shader (combined-alpha test, MODULATE, GL_LINEAR fog toward black);
   // fog start/end/enabled and the MVP are passed PER FRAME (renderStrips:).
   // So there is NO persistent Metal state to initialize here.
   //
   // The one wiring step: ensure the engine samples the glyph atlas.
   // startAnimation wires it too (and is the authoritative site — see the
   // comment there), so this is a defensive no-op when the atlas isn't loaded
   // yet; the engine's nil-glyphTexture guard refuses draws until then.
   if (matrixGlyphs != nil) {
      metalView.engine.glyphTexture = matrixGlyphs.texture;
   }
}

// Set up the projection for the given screen rectangle
- (void)resizeMetal:(int)width :(int) height
{
   if (metalView == nil) {
      LogError("resizeMetal", "Screensaver called resizeMetal before the Metal view initialized. This should not happen.");
      return;
   }
   // Black-screen fix: zero-size guard.  A 0/0 aspect is NaN and x/0 is
   // BOTH consumers read: the per-frame MVP (renderStrips: ->
   // GLKMatrix4MakePerspective -> m[0]=NaN/inf -> every vertex NaN/inf ->
   // black) and the spawn math in animateOneFrame (xs = ys * aspectRatio ->
   // strips at NaN x, invisible until they complete and are replaced).  The
   // host hands some activation paths a ZERO frame at init, so the seed in
   // initWithFrame: would divide by zero; keep the previous value instead —
   // drawMetal's per-frame self-heal sync and any later setFrameSize: both
   // re-run this with the real size once it arrives.  Silent by design: a
   // zero-size transient is legitimate host behavior, not an error (console
   // hygiene); the heal is observable in the rendered frame.
   if (width <= 0 || height <= 0) {
      return;
   }
   // The GL path set the viewport (glViewport) here and pushed the projection
   // matrix (glMultMatrixf(GLKMatrix4MakePerspective...)) onto the identity
   // modelview.  Metal has NO persistent projection state
   // — the MVP is built PER FRAME in renderStrips: from aspectRatio and handed
   // to renderFrame.  So a resize only updates the aspect ratio (which the
   // spawn math in animateOneFrame and the per-frame MVP both read).
   // 45 degrees FOV = 50mm lens on a 35mm camera, should look natural
   // Store the aspect ratio for later use
   aspectRatio = (float) width / (float) height;
   saverParams.aspectRatio = aspectRatio;
}

- (void)drawMetal
{
   if (metalView == nil) {
      LogError("drawMetal", "Screensaver called drawMetal before the Metal view initialized. This should not happen.");
      return;
   }
   // Black-screen fix: per-frame geometry self-heal.  The host's frame
   // delivery varies by activation
   // path — some hand us the real frame at init (the initWithFrame: seed
   // works), others hand us a ZERO frame and set it later, and a resize that
   // lands during super-init is dropped by the metalView==nil guard.  From
   // now on, whenever the LIVE bounds are a real size, re-sync metalView's
   // frame and aspectRatio from them here, so the first frame that CAN
   // render always does — no matter what the host did.  The aspect
   // comparison uses the same (int)-truncated ratio resizeMetal: stores, so
   // a healed state compares exactly equal and this is a no-op (a NaN or
   // stale aspectRatio compares unequal and re-heals).
   NSSize liveBounds = [self bounds].size;
   if (liveBounds.width > 0.0 && liveBounds.height > 0.0) {
      if (!NSEqualSizes(liveBounds, [metalView frame].size)) {
         [metalView setFrameSize:liveBounds];
      }
      if (aspectRatio != (float)(int)liveBounds.width / (float)(int)liveBounds.height) {
         [self resizeMetal:(int)liveBounds.width :(int)liveBounds.height];
      }
   }
   if (matrixGlyphs == nil) {
      // Unfortunately the OS calling "draw frame" before "initialize screensaver" happens quite a lot,
       // and shouldn't be reported as an error
      return;
   }
   // renderFrame clears (0,0,0,0) internally (manual render pass descriptor),
   // so the explicit clear is inherent.  A nil matrixStrips is passed
   // straight through: renderFrame still clears + presents.
   //
   // Metal nil-texture guard (the GL path's glIsTexture "someone stole our
   // texture" check): the engine samples engine.glyphTexture; if the atlas
   // failed to load, the engine's encodeStrips nil-glyphTexture guard refuses
   // the draw.  Log here too so the failure is attributable to MatrixView's
   // draw path.  We do NOT return — renderFrame still clears + presents
   // (black), like the GL path continued after its glIsTexture LogError.
   if (matrixGlyphs.texture == nil) {
      LogError("drawMetal", "Glyph texture is nil — the engine will refuse to draw (mirror of the GL glIsTexture check).");
   }
   // Draw all the strips: the engine consumes the strips' packed arrays in
   // ARRAY order (painter's, far-to-near).  renderFrame presents (commit).
   [self renderStrips:matrixStrips];
}

// The shared per-frame render helper.  Builds the MVP verbatim from
// GLKMatrix4MakePerspective (GLKit column-major == MSL float4x4 column-major;
// the engine uploads .m verbatim as a 64-byte MTLBuffer) and hands the fog
// params to the Metal view's renderFrame.  Used by drawMetal (full frame) and
// the clear-only paths (startAnimation pre-clear, blanking) with nil strips.
- (void)renderStrips:(NSArray <MatrixStrip *> * _Nullable)strips
{
   // Projection onto identity modelview (the GL path pushed this onto the
   // identity modelview once; Metal rebuilds it per frame).  GLKit's
   // column-major layout matches MSL float4x4, so .m uploads verbatim.
   GLKMatrix4 projection = GLKMatrix4MakePerspective((FIELD_OF_VIEW*PI/180.0), aspectRatio, CLIP_NEAR, CLIP_FAR);
   // Fog gating: fogEnabled = (fogDensity != 0).  GL_FOG_DENSITY is INERT
   // under GL_LINEAR — the slider's only visual effect is enable/disable at
   // density==0; do NOT push density (faithful).  Fog start/end: CLIP_NEAR /
   // CLIP_FAR*1.2.  fogDistanceMode 0 = -z_eye (default; the mode
   // discriminator is pinned empirically by MetalRenderEngineTests).
   BOOL fogEnabled = (saverParams.fogDensity != 0.0);
   [metalView renderFrameWithStrips:strips
                                mvp:projection.m
                           fogStart:CLIP_NEAR
                             fogEnd:CLIP_FAR*1.2
                         fogEnabled:fogEnabled
                   fogDistanceMode:0];
}

/// SECTION THREE
/// Configuration sheet handling

- (BOOL)hasConfigureSheet
{
   return YES;
}

- (NSWindow*)configureSheet
{
   if (!prefsWindow) {
      prefsWindow = [[MatrixPrefsWindow alloc]
      initWithWindowNibName:@"Matrix"];
   }
   return [prefsWindow window];
}

/// SECTION FOUR
/// Clean up after ourselves
- (void) dealloc
{
   [[NSNotificationCenter defaultCenter]
      removeObserver:self
                name:PREFS_NOTIFICATION
              object:nil];
   [[NSNotificationCenter defaultCenter]
      removeObserver:self
                name:NSApplicationDidChangeScreenParametersNotification
              object:nil];
}
@end