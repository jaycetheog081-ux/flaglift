# HotSlop

**HotSlop** is a hotd0g-only iOS app for toggling the iOS 27 Liquid Glass / Solarium and remaining border/specular preference keys. It is named as a play on **hotd0g**, the sandbox-extension route it uses to reach the real system preference files without a computer, pairing file, or VPN.

Airlift, FeatureFlags editing, on-device pairing, and the VPN/tunnel UI have been removed from this app. They may be reintroduced later; for now HotSlop is focused on preference-domain writes.

## What it writes

HotSlop edits `.GlobalPreferences.plist` and `com.apple.springboard.plist` in both reachable stores:

- `/private/var/mobile/Library/Preferences/` — the live mobile Library domain (the original working Solarium path)
- `/private/var/Managed Preferences/mobile/` — the managed copy used by Nugget/lara when reachable

The **Disable Liquid Glass (Solarium)** switch writes the two original working keys:

- `com.apple.SwiftUI.DisableSolarium = true`
- `SolariumForceFallback = true`

The **Border cleanup** set writes:

- `UISolariumFloatingContentViewUnfocusedBorderOpacity = 0.0`
- `UISolariumFloatingContentViewUnfocusedBorderWidth = 0.0`
- `UISolariumFloatingContentViewSpecularHighlightOpacity = 0.0`
- `SBDisableFolderSpecular`
- `SBUseFlatIconsEverywhere`
- `SBDisableSpecularEverywhere`
- `SBDisableSpecularEverywhereUsingLSSAssertion`
- `SBDisableDockSpecular`
- `SBDisableWidgetSpecular`
- `SBExcludeAllClearGlassShadows`
- `SBDisallowGlassButtons`
- `SolariumDisableOuterRefraction = true`
- `SolariumAllowHDR = false`

Every `SB*` key is written to **both** `.GlobalPreferences.plist` and `com.apple.springboard.plist`. SpringBoard's `SBHomeScreenDefaults` natively persists these keys in `com.apple.springboard`, and iOS 27 does not consistently pick them up from `.GlobalPreferences` alone.

## Why borders may not stick — and what HotSlop does about it

Direct edits to preference plists bypass `cfprefsd`, the daemon that caches shared domains in RAM and serves them to SpringBoard. A direct write can be verified immediately and then reverted by `cfprefsd`, or served stale to a freshly respawned SpringBoard. HotSlop therefore:

1. Flushes `cfprefsd` before and after each write through the private `_CFPreferencesFlushCachesForIdentifier` XPC call (the same approach Facet uses).
2. Writes directly through the granted directory (no random temp-file rename that narrow path grants may not cover).
3. Re-asserts every changed plist over multiple rounds until it survives a second read-back ~0.3 seconds later.
4. Probes the changed preference domain after flushing so the shared-memory generation counter is bumped.
5. Reports each copy separately — Managed Preferences and mobile Library for both `.GlobalPreferences` and `com.apple.springboard` — and keeps Apply enabled so missing copies can be synced again.

After **Apply**, respring SpringBoard. If the UI does not refresh, force-restart (Volume Up, Volume Down, hold Side button). Border keys are private SpringBoard/UIKit defaults; the main Disable Liquid Glass keys are the most reliable part, and some surfaces can still require a full restart or may ignore a given key on some iOS 27 point releases.

## Access route (hotd0g)

- HotSlop tries **worse_query first** when the app has an App Group entitlement. This is the no-carrier route for LiveContainer / AltStore / SideStore installs.
- If worse_query is unavailable, it falls back to **hotd0g**, which needs a FileProvider carrier folder. Pick a folder under **On My iPhone** with **Carrier folder…** (or initialize iCloud Drive).
- No pairing file, no VPN, no local-network permission, and no AirLift tunnel are used.

Pre-write copies of each plist are saved under `Documents/HotSlopBackups/` (visible in Files). Turning a switch off and tapping Apply removes the corresponding key / numeric override.

## Build

Prebuilt unsigned IPA: [latest release](https://github.com/jaycetheog081-ux/flaglift/releases/latest) (`HotSlop.ipa`). Sign it with ESign, AltStore, SideStore, or Xcode before installing.

Build from source on macOS:

```bash
./scripts/build_ipa.sh     # xcodegen + xcodebuild -> build/HotSlop.ipa (unsigned)
```

GitHub Actions builds the unsigned arm64 IPA on every push (`.github/workflows/build.yml`, uploaded as the `HotSlop-ipa` artifact). No special entitlements are required. The app keeps file sharing enabled so backups are reachable in Files.

## Use

1. Install and open HotSlop (through LiveContainer, AltStore, SideStore, or direct signing).
2. On the **Liquid Glass** tab, tap **Read preferences**. Four status lines show what was read from each copy.
3. Turn on **Disable Liquid Glass (Solarium)**. This also arms the border cleanup set. You can toggle individual border keys afterwards.
4. Tap **Apply to .GlobalPreferences + SpringBoard** and wait for the read-back + cfprefsd sync to finish.
5. **Respring SpringBoard.** Force-restart if the UI does not refresh.
6. Reopen the tab and tap **Read preferences** again to confirm the switches persisted in all existing copies. If a key is missing from one copy, tap **Apply** again to sync it.

## Target / requirements

- arm64 iPhone on iOS 27 (tested target: iOS 27.0).
- An App Group entitlement (normal in LiveContainer/AltStore/SideStore signing) for the no-carrier worse_query route, or a carrier folder under On My iPhone for hotd0g.
- `hotd0g`/`worse_query` grants are kept for the lifetime of the app process; reboot or re-sign if the signing profile does not grant an App Group and no carrier folder is available.

## Repository layout

```text
Sources/
  HotSlopApp.swift             @main, Liquid Glass + Log tabs
  SolariumManager.swift        preference catalog, grants, cfprefsd flush, verified writes
  SolariumView.swift           Liquid Glass UI
  LogCenter.swift, LogView.swift
  BackupStore.swift            pre-write backups in Documents/HotSlopBackups
  Info.plist, HotSlop-Bridging-Header.h
  FLWorseQuery.{h,m}           worse_query fallback for LiveContainer / App Group builds
  WQHotdog.{h,m}, WQAccessSafety.h, WQLocalization.{h,m}, WQSupport.m, WQAccess.h
scripts/
  build_ipa.sh                 XcodeGen + xcodebuild + IPA packaging
.github/workflows/build.yml    CI unsigned IPA
project.yml                    XcodeGen project
```

## Credits and license

GPL-3.0-or-later. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- **hotd0g** — Simon Münch (`lostfnm/hotd0g`) and kolbicz/WQFiles (`WQFiles`), GPL-3.0-or-later.
- **worse_query fallback** — Taj C (`forcequitOS/worse_query`), GPL-3.0-or-later; App Group selection and LiveContainer stand-in handling follow WQFiles.
- **Liquid Glass keys and write synchronization** — Nugget, lara (`rooootdev/lara`), WorkPlot, M7C10/Samae, Facet (`huami1314/Facet`, including the `_CFPreferencesFlushCachesForIdentifier` + re-assert pattern), and GoldenNugget (`GoldensHQ/GoldenNugget`).
- **Legacy repo name** — the GitHub repository is still `jaycetheog081-ux/flaglift`; the app itself is HotSlop.
