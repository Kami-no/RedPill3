// This file is part of Red Pill
// A 3D OpenGL "Matrix" screensaver for Mac OS X
// Copyright (C) 2002-2005 mathew <meta@pobox.com>
// Copyright (C) 2016 px3 <rr@rdsroot.net>
//
// Red Pill is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.   See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, write to the Free Software
// Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
// or visit <URL:http://www.fsf.org/>

#import "MatrixTexture.h"

// loadBitmap: is declared in the header — MetalGlyphTexture shares the
// one decode.

@implementation MatrixTexture

// Sole initializer (view-free): MetalGlyphTexture loads the bitmap CPU-side
// with this.
- (instancetype)init
{
   return [super init];
}

- (void) dealloc
{
   // Free CPU-side memory only.
   if (data) { free(data); }
}

- (BOOL) fileLoaded
{
   return fileWasLoaded;
}

- (NSUInteger) rowBytes
{
   return rowBytes;
}

- (char *) data
{
   return data;
}

- (NSSize) size
{
   return size;
}

// Load bitmap data from a file.
- (BOOL) loadBitmap:(NSString *)filename
{
   NSBitmapImageRep *img;
   long depth, rowsize;
   unsigned char *imgdata;
   int row, destrow;
  
   // Load image file
   img = (NSBitmapImageRep *)[NSBitmapImageRep imageRepWithContentsOfFile:filename];
   if (img == nil) {
      LogError("loadBitmap", "imageRepWithContentsOfFile returned nil. Image file is broken?");
      return FALSE;
   }

   // Validate the bitmap format: only 24-bit RGB and RGBA are supported.
   depth = [img samplesPerPixel];
   rowsize = [img bytesPerRow];
   if(depth != 3 && depth != 4) {
      LogError("loadBitmap", "unrecognized bitmap format.");
      return FALSE;
   }
   size.width = [img pixelsWide];
   size.height = [img pixelsHigh];
   // Allocate space for the bitmap data
   free(data);
   data = calloc(rowsize * size.height, 1);
   if (data == NULL) {
      LogError("loadBitmap", "failed to allocate space for the bitmap.");
      return FALSE;
   }
   // Copy the image into the bitmap,
   // flipping the rows top to bottom
   imgdata = [img bitmapData];
   destrow = 0;
   for(row = size.height - 1; row >= 0; row--, destrow++ ) {
      // Copy the entire row in one shot
      memcpy(data + (destrow * rowsize), imgdata + (row * rowsize), rowsize );
   }
   rowBytes = rowsize;
   fileWasLoaded = TRUE;
   return TRUE;
}

@end
