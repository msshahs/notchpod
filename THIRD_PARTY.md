# Third-party code

Notchpod is built on Apple frameworks (Foundation, AppKit, SwiftUI, IOKit, CoreAudio, AudioToolbox, IOBluetooth, EventKit, ImageIO, Carbon hot keys, ServiceManagement; AVFoundation only in the debug screen renderer). Folder grants and the drag-watching pattern come from our own Daisywheel (same studio, MIT).
Two MIT-licensed projects were reused in small parts; their notices follow.
The website build also bundles one BSD-licensed tool, **mediaremote-adapter**, for system-wide Now Playing; the App Store build doesn't include it.
GPL projects (boring.notch, Atoll, DynamicNotch, MewNotch) were only *read* to describe behaviour; none of their code is in this repo.

| Project | Commit studied | What we took |
|---|---|---|
| DynamicNotchKit by Kai Azim | `cd0b3e5` | `NotchShape` (the notch outline with concave top "ears" and animatable radii), adapted as a Core Animation `CGPath` in `Sources/NotchpodCore/NotchPath.swift`. The notch-rect formula from `NSScreen+Extensions.swift` (frame width minus `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`), re-written in `NotchpodCore/Geometry.swift`. |
| LocalConvert contributors (via Daisywheel) | `2b65eb6` | `Scripts/verify-privacy.sh`, adapted as `scripts/verify-privacy.sh`. |
| mediaremote-adapter by Jonas van den Berg and contributors (https://github.com/ungive/mediaremote-adapter) | `2ef957c` (2026-11-23) | Vendored unmodified in `Vendor/mediaremote-adapter/`; website build only: `scripts/make-app.sh` builds `MediaRemoteAdapter.framework` and bundles it with `mediaremote-adapter.pl`, which Notchpod runs with `/usr/bin/perl` (never linked). |

---

## DynamicNotchKit

MIT License

Copyright (c) 2025 Kai Azim

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

## LocalConvert

MIT License

Copyright (c) 2026 LocalConvert contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

## mediaremote-adapter

BSD 3-Clause License

Copyright (c) 2025, Jonas van den Berg and contributors

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
