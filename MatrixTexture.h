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
// Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307  USA
// or visit <URL:http://www.fsf.org/>

#import <Cocoa/Cocoa.h>
#import "GLUtils.h"

// This code encapsulates all the ugly details of loading a texture from a graphics file
// into allocated memory, and converting it into the format needed by the renderer.
// (Purely a CPU-side bitmap decoder here — it feeds MetalGlyphTexture.)
@interface MatrixTexture : NSObject {
   // Size of texture (height and width)
   NSSize size;

   // Raw data
   char *data;

   // Stride of `data` (bytes per row) — set by loadBitmap: on success.
   // Exposed for MetalGlyphTexture: decoded rows are
   // tight (pinned by MetalGlyphTextureTests).
   NSUInteger rowBytes;

   // Has the texture data been successfully loaded?
   BOOL fileWasLoaded;
}

// Load the bitmap file CPU-side into `data` (row-flipped; stride recorded
// in `rowBytes`).  The sole load path: MetalGlyphTexture.loadFromFile:
// decodes the atlas with this.
- (BOOL)loadBitmap:(NSString *)filename;

// Accessor method for whether the file has been loaded successfully yet
@property (NS_NONATOMIC_IOSONLY, readonly) BOOL fileLoaded;

// Stride (bytes per row) of the raw bitmap `data` — valid after a
// successful loadBitmap:.
@property (NS_NONATOMIC_IOSONLY, readonly) NSUInteger rowBytes;

// Raw row-flipped bitmap buffer (stride = `rowBytes`) and its dimensions —
// valid after a successful loadBitmap:.  The ivars above are @protected by
// default, so consumers need public accessor surface: MetalGlyphTexture
// consumes the decoded buffer.
@property (NS_NONATOMIC_IOSONLY, readonly) char *data;
@property (NS_NONATOMIC_IOSONLY, readonly) NSSize size;
@end
