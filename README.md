# RedPill3

This is Red Pill, a 3D "Matrix" screensaver for Mac OS X (renders with Metal since the 2026 rewrite below).

- Copyright © 2002-2012 mathew <meta@pobox.com>.
- Copyright © 2016 - px3 <rr@rdsroot.net>.
- Copyright © 2020 - Jason Short
- Copyright © 2026 - Kami-no

Yes, this is a fork of a fork. :)

The 2020 fork (Jason Short) updated the project to current Xcode and Mac OS
formats (OS 10.15 / Xcode 11.4) so it would run on then-current machines.

This fork (2026) rewrote the renderer to use Metal, completing the
OpenGL → Metal migration. The rewrite preserved GL↔Metal pixel equivalence,
proven by a throwaway pixel-comparison harness before the old OpenGL path
was deleted.

Upstream: https://github.com/jasonshortphd/RedPill2/
This fork: https://github.com/Kami-no/RedPill3/

Red Pill is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307 USA
or visit [http://www.fsf.org/](http://www.fsf.org/)
