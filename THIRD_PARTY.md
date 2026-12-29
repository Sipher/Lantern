# Third-party components

**Lantern as a whole is licensed under GPL-3.0** because it includes HighballKit, which is GPL-3.0.
The full text is in `LICENSE`. The components below keep their own licences.

- Lantern: Copyright 2026 Sipher
- HighballKit and the engine manifest: Copyright 2026 Gauthier Piarrette and the other authors of Highball. Sipher changed
  HighballKit for Lantern on 2026-12-26 and 27; `docs/KIT_PATCHES.md` lists every change.

Lantern comes with no warranty, as sections 15 and 16 of the GPL say. You may pass it on and change it under the GPL's terms.

Exact versions, addresses and SHA-256 fingerprints are in `dependencies.lock.json`.

## In the source and the app bundle

| Component | Licence | Source |
|---|---|---|
| HighballKit, vendored from Highball v0.10.32 with the small patches listed in `docs/KIT_PATCHES.md` | GPL-3.0 | https://github.com/gauthierpiarrette/highball |
| Engine manifest (`engine-manifest.json`) | GPL-3.0 (part of Highball) | https://github.com/gauthierpiarrette/highball/tree/v0.10.32/spike |
| Recipes and game database (`*.json` recipes, `db-games/`) | CC0-1.0 | https://github.com/gauthierpiarrette/highball-db |
| Family View helper (`tools/steam-pin.exe`) | GPL-3.0, part of Lantern; the Go runtime in it is BSD-3-Clause, text below | `helpers/steam-pin`, https://go.dev |

## Downloaded at setup: default engine (`engine-manifest.json`, x64-sikarugir10.0_6-r30)

Lantern does not ship these. The app downloads them from the URLs in the manifest, which also pins
their SHA-256. "hb-engine" below is https://github.com/gauthierpiarrette/highball-engine/releases/tag

| Component | What it is | Licence | Source |
|---|---|---|---|
| wine | Wine 10.0, Sikarugir build | LGPL-2.1+ | hb-engine/inputs-sikarugir-v1.0 (upstream https://github.com/Sikarugir-App, https://www.winehq.org) |
| runtime | Sikarugir Template 1.0.11 frameworks | mixed, see below | hb-engine/inputs-sikarugir-v1.0 |
| dxmt | Direct3D 10/11 on Metal, Highball's branch, commit 331c552 | LGPL-2.1+ | https://github.com/gauthierpiarrette/dxmt (upstream https://github.com/3Shain/dxmt) |
| d3dmetal-tsshim | Direct3D 12 timestamp shim for D3DMetal; in the manifest, not downloaded | MIT | hb-engine/d3dmetal-tsshim-20260915 |
| winetricks | listed in the engine manifest, never downloaded by Lantern (commit 5a59ea07) | LGPL-2.1 | https://github.com/Winetricks/winetricks |
| moltenvk | Vulkan on Metal 1.4.1, patched | Apache-2.0 | https://github.com/KhronosGroup/MoltenVK, patches in Highball `spike/patches` |
| d9vk-modern | DXVK-MacOS 3.1 Direct3D 9 | zlib | hb-engine/d9vk-dxvk-macos-3.1-20260916 (upstream https://github.com/doitsujin/dxvk) |
| winemac | patched Wine macOS driver | LGPL-2.1+ | hb-engine/winemac-focus-20261006, patches in Highball `spike/patches` |
| wineserver | patched Wine server | LGPL-2.1+ | hb-engine/wine10-dep-20261003 |
| ntdll-unix | patched Wine ntdll.so | LGPL-2.1+ | hb-engine/wine10-dep-20261003 |
| audiobuf | Highball's audio buffer library | MIT | hb-engine/audiobuf-20261103 (source in Highball `spike/audiobuf`) |

DXMT was MIT up to v0.80. Its `LICENSE` says LGPL-2.1-or-later since 2026-04-25, so that holds for the engine's DXMT and for v0.81.

## Downloaded at setup, or in the background after an update

| Component | What it is | Licence | Source |
|---|---|---|---|
| DXMT v0.81 | the official Direct3D 10/11 on Metal, used instead of the engine's own by default | LGPL-2.1+ | https://github.com/3Shain/dxmt/tree/v0.81 |

The player's Mac fetches it from its makers' own release page. Lantern doesn't host, ship or change it, so the LGPL's duties of a distributor
(the matching source and the licence text along with the files) are the makers'; the archive itself holds no licence text, their repository does.
Lantern names the project, its licence and its source here. Wine loads it as separate files; nothing of it is linked into Lantern.
Lantern uses only the locked files. Somebody who wants their own build of DXMT can change the fingerprints in `NewerDXMT.swift` and build Lantern again.
If Lantern ever hosts or bundles these files, it has to give the matching source and the licence text with them. This is our reading, not legal advice.

Inside the `runtime` Template:

| Component | Licence | Source |
|---|---|---|
| GStreamer 1.0 | LGPL-2.1 | https://gstreamer.freedesktop.org |
| MoltenVK (replaced by the patched build above) | Apache-2.0 | https://github.com/KhronosGroup/MoltenVK |
| GnuTLS and other libraries | LGPL and others | https://www.gnutls.org |
| DXMT 0.74 | MIT | https://github.com/3Shain/dxmt |
| DXVK 1.10.3-async, d9vk 1.10.4-async | zlib | https://github.com/doitsujin/dxvk |
| cnc-ddraw 7.1.0.0 | MIT | https://github.com/FunkyFr3sh/cnc-ddraw |
| D3DMetal 3.0 | Apple Game Porting Toolkit licence (non-commercial, evaluation use) | https://developer.apple.com/games/game-porting-toolkit/ |

The Template contains D3DMetal, but Lantern does not offer it and never accepts Apple's licence for
you: graphics are DXMT or DXVK only.

The manifest also lists two alternative Wine builds under `alternatives`
(https://github.com/Gcenx/macOS_Wine_builds and https://github.com/Gcenx/game-porting-toolkit).
Lantern does not download them.

## Not included

Highball's name, icon and artwork, its update framework, `EpicGamesLauncher.exe` and
`highball-discord-bridge.exe`. Steam is downloaded from Valve and is under Valve's own terms.

## Trademarks

Steam and the Steam logo are trademarks of Valve. Lantern draws the logo itself (`SteamMark` in `BarButton.swift`), only to label the button that opens Steam, and
ships no file of Valve's for it. Lantern is not affiliated with or endorsed by Valve.

## Go's licence

For the parts of Go inside `tools/steam-pin.exe`:

    Copyright 2009 The Go Authors.

    Redistribution and use in source and binary forms, with or without
    modification, are permitted provided that the following conditions are
    met:

       * Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.
       * Redistributions in binary form must reproduce the above
    copyright notice, this list of conditions and the following disclaimer
    in the documentation and/or other materials provided with the
    distribution.
       * Neither the name of Google LLC nor the names of its
    contributors may be used to endorse or promote products derived from
    this software without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
    "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
    LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
    A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
    OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
    SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
    LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
    DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
    THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
    (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
    OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
