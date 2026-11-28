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

#import <ScreenSaver/ScreenSaver.h>
#import "MatrixStripParams.h"
#import "MatrixStrip.h"
#import "MatrixPrefsWindow.h"   // MATRIX_*_KEY preference keys
#import "GLUtils.h"             // LogError
// The Metal host view + glyph atlas — this class's live rendering path.
#import "MatrixMetalView.h"
#import "MetalGlyphTexture.h"

// This is the main control object for the screensaver.
// It inherits from and implements the ScreenSaverView API.
//
// Rendering is Metal: MatrixMetalView (an MTKView subclass) hosts the frame,
// MetalRenderEngine draws, MetalGlyphTexture supplies the glyph atlas.
@interface MatrixView : ScreenSaverView
{
   // The MTKView subclass where we draw the graphics (Metal).  Real frame —
   // NOT NSZeroRect: an MTKView zero frame yields zero-size drawables
   // forever (nextDrawable would return nil permanently).
   MatrixMetalView *metalView;

   // Flag to indicate Metal rendering has been initialized (lazy, first drawRect)
   BOOL didMetalInit;

   // Flag indicating whether this screensaver process is drawing on the main screen,
   // or on a second monitor
   BOOL isMainScreen;
   // Similar flag for preference checkbox
   BOOL mainScreenOnly;
   // and for whether we're running in the preview box
   BOOL isPreview;

   // The screen aspect ratio, stored and used to compute the ranges of X and Y allowed at given depth
   float aspectRatio;

   float x;
   float y;

   // The glyph atlas (Metal): Glyphs.png decoded via MatrixTexture.loadBitmap:,
   // uploaded as RGBA8Unorm with alpha = intensity.
   MetalGlyphTexture *matrixGlyphs;

   // Array of strips of Matrix
   NSMutableArray *matrixStrips;

   // Parameters for the animation
   struct MatrixStripParams saverParams;

   // Preferences window
   MatrixPrefsWindow *prefsWindow;
}

// Handle a change of preferences/configuration
- (void)loadDefaults:(NSNotification *)n;

// Which screen this saver is on (drives the "main screen only" blanking).
// Pure function of the frame origin + preview flag over the NSScreen
// enumeration — a CLASS method so it is testable without instantiating a
// ScreenSaverView (the test suite runs headless).  Both the init and the
// NSApplicationDidChangeScreenParametersNotification observer route
// through it, so a display configuration change (plug/unplug, rearrange,
// resolution switch) re-evaluates isMainScreen instead of leaving the
// init-time answer stale.  Preview is always "main" (it renders in the
// prefs pane); an origin no screen contains falls back to main (odd
// geometry — the documented historical behavior).
+ (BOOL)isMainScreenForOrigin:(NSPoint)origin isPreview:(BOOL)isPreview;

// The Metal setup/draw helpers (initMetal / resizeMetal: / drawMetal) plus
// the per-frame renderStrips: helper are PRIVATE (a class extension in
// MatrixView.m) — internal helpers with no external callers.
@end