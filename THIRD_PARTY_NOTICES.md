# Third-party notices

FlagLift is released under the GNU General Public License v3.0 or later (see `LICENSE`).

## Vendored binary and header

`scripts/fetch_airlift.sh` downloads these files from
`iOSVNNews/M7C10` at commit `de592e4e9abbcc66ec8ea4d8221f90bc24565774`:

- `vendor/AirliftFFI/ios-arm64/libairlift_ffi.a` (arm64 device static library)
- `vendor/AirliftFFI/ios-arm64/Headers/airlift.h`

`M7C10` is distributed under GPL-3.0-or-later and is itself a fork/adaptation of
`WQFiles` and the AirLift FFI work from `Mak5er/AirCard-iOS` (MIT) and the
original AirLift research by `0xjohnnydev` (`https://github.com/0xjohnnydev/airlift`).

The Rust core includes `idevice` / `idevice-ffi` and other crates whose licenses
are retained by their authors. See the M7C10 and AirCard-iOS repositories for
their full notices.

## MIT-licensed source adapted into this repository

`Sources/GrappaHelper.h` and `Sources/GrappaHelper.m` are taken from
`Mak5er/AirCard-iOS` (`ios-app/GrappaHelper.*`). `Sources/PairingController.swift`,
`Sources/Utilities.swift`, and `Sources/NetworkStatus.swift` adapt the pairing
host, Local Network probe, audio keep-alive, and interface detection patterns
from AirCard-iOS, which in turn adapted its pairing code from SideInstaller's
`pairing.rs`.

```text
MIT License

Copyright (c) 2026 Johnny Franks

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
```

## AirLift research

- `0xjohnnydev/airlift` — AirTraffic/ATAirlock Books-sync sandbox escape for iOS 27.0.
- `jiutinglifeng/airbeep-calltone-research` — `airlift-read-file.patch`, the `al_exploit_read_file` design and its read-channel failure notes.
- `LinkPass888/AirBeep` — field reports of the AirTraffic read-channel failure; v2.5.1 write-channel-first behavior informed the unverified-write fallback.
- `rooootdev/blobswap` / `forcequitOS/worse_query` are not included and are not used by FlagLift.

## hotd0g / WQ Files (GPL-3.0-or-later)

`Sources/WQHotdog.h`, `Sources/WQHotdog.m`, `Sources/WQAccessSafety.h`, and
`Sources/WQLocalization.{h,m}` are taken from WQ Files / M7C10
(`https://github.com/kolbicz/WQFiles`, `https://github.com/iOSVNNews/M7C10`),
licensed GPL-3.0-or-later. `Sources/WQSupport.m` and `Sources/WQAccess.h` are
small shims that route `wq_log` into FlagLift's Log tab.

hotd0g is by Simon Münch (`lostfnm`, `https://github.com/lostfnm/hotd0g`).
The Solarium preference keys (`com.apple.SwiftUI.DisableSolarium`,
`SolariumForceFallback`, and the optional SpringBoard keys) follow M7C10/Samae's
SpringBoard catalog and Nugget's original Liquid Glass tweak.

The border/specular cleanup key set and the direct-plist write synchronization
approach (flushing `cfprefsd` with `_CFPreferencesFlushCachesForIdentifier` and
re-asserting writes over multiple rounds) are adapted from public GPL-3.0
sources: `huami1314/Facet`, `Mikasa-san/Samae`, `rooootdev/lara`, and
`GoldensHQ/GoldenNugget`.
