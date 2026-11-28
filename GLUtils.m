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

#import "GLUtils.h"
#import <string.h>

// get_gl_error_name and CheckGLError are gone with the
// OpenGL path.  LogError (below) stays — the rate-limited general error
// logger used on every failure path in the Metal codebase.

// PER-SITE rate limit (2026-12-21).  The old budget was ONE process-wide
// counter (the first 4 LogErrors, ever): a screensaver process can live for
// days, so after 4 unrelated hiccups every later failure was silent — early
// transients masked persistent ones, and field diagnostics went dark.  Now
// each distinct `func` gets its own budget of kLogErrorBudget logs, so
// unrelated failure sites can't exhaust each other.  The site table holds
// kLogErrorMaxSites distinct function names; a call from one MORE distinct
// site than the table holds is silent (no call site in this codebase comes
// close to 32 — it is headroom, not a limit in practice).
//
// Thread model unchanged from the original: not atomic, callers are
// main-thread (the screensaver draws and animates on the main thread).

#define kLogErrorBudget 4
#define kLogErrorMaxSites 32

__private_extern__ void LogError(const char *func, const char *note)
{
  static struct { const char *func; int count; } sites[kLogErrorMaxSites];
  static int siteCount = 0;
  int i;

  for (i = 0; i < siteCount; i++) {
    if (strcmp(sites[i].func, func) == 0) {
      if (sites[i].count < kLogErrorBudget) {
        sites[i].count += 1;
        NSLog(@"%s: %s", func, note);
      }
      return;
    }
  }
  if (siteCount < kLogErrorMaxSites) {
    sites[siteCount].func = func;
    sites[siteCount].count = 1;
    siteCount += 1;
    NSLog(@"%s: %s", func, note);
  }
  // Beyond the table: silent by design (see the comment above).
}
