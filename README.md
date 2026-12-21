# FlagLift

iOS app that uses **AirLift** (the AirTraffic/ATAirlock Books-sync sandbox escape) to read and write the system FeatureFlags plists at `/private/var/preferences/FeatureFlags/`, with **on-device pairing** modeled on SideInstaller — no Mac and no app on a host required.

- Pair the iPhone with itself over the local RemotePairing service (Bonjour `_remotepairing-pairable-host._tcp`, PIN confirmed in Settings → Privacy & Security → Developer Mode), or import an existing pairing file.
- Connect over the loopback tunnel (LocalDevVPN / SideStore WireGuard style) to RSD port 49152.
- Read `Settings.plist` (iOS 27 default) or `Global.plist` from `/private/var/preferences/FeatureFlags/` through AirLift's `al_exploit_read_file`; if the first name misses, the other known name is tried automatically.
- Browse flags by domain, toggle `Bool` and `{"Enabled": <bool>}` entries, edit raw XML, add new flags.
- Write back through `al_exploit_write_dir`, read the plist back, and compare bytes. Mismatch triggers rollback to the previous remote contents; if the read channel itself is unavailable, the write is reported as submitted without read-back verification.
- Local backups under `Documents/FlagLiftBackups/` (visible in Files), a canary test for the target directory, and AirTraffic respring.
- **Solarium tab (v1.3.1 Remastered):** rebased on v1.2.0's working Solarium write path and fixes why the border keys from v1.3.0 did not stick: it writes both `.GlobalPreferences.plist` and `com.apple.springboard.plist` in `/private/var/mobile/Library/Preferences/` and `/private/var/Managed Preferences/mobile/` (when reachable), flushes `cfprefsd` before/after via `_CFPreferencesFlushCachesForIdentifier`, and re-asserts changed files over ~2 seconds so the daemon cache cannot revert them before respring. Border keys: `UISolariumFloatingContentViewUnfocusedBorderOpacity` / `UnfocusedBorderWidth` / `SpecularHighlightOpacity` = 0.0, `SBDisableFolderSpecular`, `SBUseFlatIconsEverywhere`, `SBDisableSpecularEverywhere` (+ LSS assertion), `SBDisableDockSpecular`, `SBDisableWidgetSpecular`, `SBExcludeAllClearGlassShadows`, `SBDisallowGlassButtons`, `SolariumDisableOuterRefraction`, `SolariumAllowHDR` = false.
- **LiveContainer / App Group route:** Solarium grants try **worse_query first** (App Group `Library/Caches` symlink -> containermanagerd token) and only fall back to hotd0g. Under LiveContainer, where a FileProvider carrier folder cannot be picked, worse_query uses the App Group from the signing profile (e.g. SideStore/AltStore groups injected by LiveContainer) and needs no carrier. The LiveContainer stand-in is handled by deriving the real group folder from the issued token, as WQFiles 0.9.17 does.

## Target / requirements

- **Device:** arm64 iPhone on **iOS 27.0** (24A435 RC / 24A437 final tested by AirLift upstream). AirLift's path was fixed in iOS 27.2 beta 3; on later builds the exploit step fails.
- **Books:** install and open the official Apple Books app once so the `com.apple.atc` sync path is ready.
- **Pairing:** in-app pairing needs Developer Mode, the Local Network permission prompt, and background audio while the PIN is approved. Requires iOS 27+.
- **Tunnel:** a loopback VPN such as LocalDevVPN or SideStore's WireGuard tunnel must be running so the app can reach the device's own RSD port (`10.7.0.1:49152` by default; `127.0.0.1` is rejected by `remotepairingdeviced`).
- **Build:** macOS with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The app links an arm64 device-only Rust static library; there is no simulator slice.

## Download / build

Prebuilt unsigned IPA: [latest release](https://github.com/jaycetheog081-ux/flaglift/releases/latest) (`FlagLift.ipa`). Sign it with ESign, AltStore, SideStore, or Xcode before installing. Solarium writes try worse_query first (needs an App Group, which LiveContainer/AltStore/SideStore profiles normally provide) and fall back to hotd0g (needs a FileProvider carrier on iOS 27).

Build from source on macOS:

```bash
./scripts/fetch_airlift.sh     # downloads pinned AirliftFFI + header, verifies SHA-256
./scripts/build_ipa.sh         # xcodegen + xcodebuild -> build/FlagLift.ipa (unsigned)
```

Sign the IPA with ESign, AltStore, SideStore, or your own certificate. No special entitlements are required. The app uses:

- `NSLocalNetworkUsageDescription` + `NSBonjourServices` (`_remotepairing-pairable-host._tcp`, `_flagliftprobe._tcp`) for the pairing host.
- `UIBackgroundModes: audio` to stay alive while you approve the pairing PIN in Settings.
- `UIFileSharingEnabled` / `LSSupportsOpeningDocumentsInPlace` so backups are reachable in Files.

GitHub Actions builds the unsigned IPA on every push (`.github/workflows/build.yml`, uploaded as the `FlagLift-ipa` artifact).

## Use

1. **Pairing tab → Pair this device.** Allow Local Network access. The app advertises a pairing host and shows a PIN.
2. On the same iPhone: **Settings → Privacy & Security → Developer Mode → Pair with FlagLift**, enter the PIN. The pairing file is saved as `Documents/flaglift_pairing.plist`. (Alternatively import a pairing plist produced by AirLift on a Mac.)
3. Start **LocalDevVPN** (button in Tunnel section) or your SideStore WireGuard tunnel; confirm **Tunnel interface up**.
4. **Flags tab:** the filename defaults to `Settings.plist` (typed filename allowed). Tap **Read**; if the requested name fails, FlagLift automatically tries the other known name (`Global.plist` / `Settings.plist`).
5. Toggle flags, edit raw XML from the ⋯ menu, or add a flag. Edits stay in memory until **Write**.
6. **Write** stages the plist and sends it via AirTraffic. Read-back verification runs only when a read already succeeded in this session; on byte mismatch the app rolls back to the previous remote contents. If the read channel is unavailable, the write is reported as submitted (skipped verification) instead of failing or risking a move-out.
7. If neither Settings.plist nor Global.plist can be read, use **⋯ → New empty plist** or **Import local plist…**, edit/add flags or raw XML, then **Write**. The write channel is independent of the read channel.
8. **Respring** to reload SpringBoard or reboot for flags read at boot. Some flags apply only after a reboot.

### Disable Liquid Glass (Solarium) on iOS 27

Feature Flags are not the working path for Liquid Glass on iOS 27: the Solarium feature-flag payloads were an iOS 26.0–26.1 method (bare booleans in `/var/preferences/FeatureFlags/Global.plist`), and AirLift's write call returns success without confirming that ATAirlock actually moved the file over an existing target.

Use the **Solarium tab** instead:

1. **LiveContainer / App Group sign-ins:** no carrier folder is needed — the Solarium tab shows `worse_query App Group: ...` when the app has an App Group. **Without an App Group:** open Files, create/pick a folder under **On My iPhone** (or initialize iCloud Drive), then tap **Carrier folder…** and pick it for the hotd0g fallback.
2. Tap **Read preferences**. It reads `.GlobalPreferences.plist` and `com.apple.springboard.plist` from `/private/var/mobile/Library/Preferences/` and, when reachable, `/private/var/Managed Preferences/mobile/` — four copies total. Status lines show the active-key count for each copy.
3. Turn on **Disable Liquid Glass (Solarium)**. This writes `com.apple.SwiftUI.DisableSolarium = true`, `SolariumForceFallback = true`, and arms the border cleanup set.
4. If any rims remain, check **Border cleanup (remastered)**: one tap enables all border/rim switches:
   - **CC borders:** `UISolariumFloatingContentViewUnfocusedBorderOpacity = 0.0`, `UISolariumFloatingContentViewUnfocusedBorderWidth = 0.0`, `UISolariumFloatingContentViewSpecularHighlightOpacity = 0.0`, `SBDisallowGlassButtons`, `SBDisableSpecularEverywhere` + `SBDisableSpecularEverywhereUsingLSSAssertion`
   - **Folder borders:** `SBDisableFolderSpecular`
   - **Icon borders:** `SBUseFlatIconsEverywhere`
   - **Edge shine / HDR:** `SolariumDisableOuterRefraction = true`, `SolariumAllowHDR = false`
   - **Dock / widget rims / shadows:** `SBDisableDockSpecular`, `SBDisableWidgetSpecular`, `SBExcludeAllClearGlassShadows`
   - Every `SB*` key is written to **both** `.GlobalPreferences.plist` and `com.apple.springboard.plist`. The SpringBoard domain is where `SBHomeScreenDefaults` lives; iOS 27 does not consistently pick these keys up from GlobalPreferences alone.
5. Tap **Apply to .GlobalPreferences + SpringBoard**. FlagLift snapshots each original plist to `Documents/FlagLiftBackups/`, writes binary plists non-atomically through the granted directory, flushes `cfprefsd` before and after each write with `_CFPreferencesFlushCachesForIdentifier`, and re-asserts each changed file across rounds until it survives a second read-back. This prevents cfprefsd from serving stale keys to SpringBoard or reverting the direct edit.
6. **Respring SpringBoard.** On the v1.2.0 path the Solarium switches take effect after a respring; a full force-restart (Volume Up, Volume Down, hold Side button) is the fallback when the UI does not refresh.
7. Reopen **Solarium → Read preferences** to confirm the switches persisted in all four copies. Toggle switches off and Apply to write false values back; numeric keys are removed when their toggles are off.

**Version note:** v1.3.1 Remastered replaces v1.3.0 Remastered and fixes two reasons its border keys had no visible effect: (1) the SB* keys were only written to `.GlobalPreferences.plist`, not the native `com.apple.springboard` domain, and (2) direct plist writes were not synchronized with `cfprefsd`, so the daemon could overwrite them or serve stale values to a freshly respawned SpringBoard. v1.3.1 writes both domains in both locations, flushes cfprefsd before/after, and re-asserts the writes. The FeatureFlags page ("Flags" tab) still works for other flags; expect older/blur or plain black/white fallback surfaces plus possible Control Center layout glitches, not a pixel-perfect iOS 18 theme.

The FeatureFlags page ("Flags" tab) still works for other flags; expect older/blur or plain black/white fallback surfaces in some system UI, not a pixel-perfect iOS 18 theme.

Tap **Canary test** to have AirLift create and recover a random file inside `/private/var/preferences/FeatureFlags`; this is the quickest way to verify that the current build and tunnel allow writes there.

## Troubleshooting

### `AirTraffic did not recover /var/preferences/FeatureFlags/Global.plist; any moved copy remains in Media`

That message comes from `al_exploit_read_file`'s move-out → AFC read → restore cycle:

1. **Wrong filename.** iOS 27 `FeatureFlags.framework` names `/var/preferences/FeatureFlags/Settings.plist`, while older tooling targets `Global.plist`. v1.1.0 defaults to `Settings.plist` and automatically falls back to the other name. A request for a non-existent file fails with exactly this error because AirTraffic has nothing to move out.
2. **AirTraffic cannot remove the file from the source directory.** `ATAirlock` runs as `mobile`; the move needs write permission on the source directory (and sandbox access to it). A root-owned directory with mode 0755 blocks even when the file itself is `mobile`-owned.
3. **Read channel unreliable on some builds.** The read half is a move + readback + write; on several iOS builds the moved copy never appears at the Media destination. The write half still works. FlagLift v1.1.0 therefore treats a read-back failure after a successful `al_exploit_write_dir` as *write submitted, verification unavailable*, and offers local-document creation/import so a plist can be written without reading first.
4. **A copy may be in Media.** If the error says a moved copy remains, look for `/var/mobile/Media/airlift-recovered-*` (visible only through the Media/AFC layer or a jailbroken shell). The app cannot delete or restore it without the same read channel.

Quick test order: try **Settings.plist** → **Global.plist** → **Canary test** → **⋯ → New empty plist** with one harmless flag → **Write** → **Respring**.

### "I wrote Disable Solarium to FeatureFlags and nothing happened"

Three independent reasons:

1. **AirLift write is not verified.** `al_exploit_write_dir` returns success when the ATC `FileComplete` calls return; ATAirlock's `moveItemAtPath:` can still fail (for example if the destination already exists). AirLift's own README says only fresh-file writes were confirmed. If read-back failed, FlagLift now reports the write as submitted/unverified rather than verified.
2. **Wrong FeatureFlags keys.** The iOS 26 FeatureFlags payload was `{"SwiftUI": {"Solarium": false}, "SpringBoard": {"SolariumElasticHUD": false}, "IconServices": {"EnhancedGlass": false, "SolariumCornerRadius": false}, "DocumentCamera": {"CaptureLiquidGlass": false}, "Photos": {"SolariumGridMagicPocket": false}, "AppleMediaServices": {"Solarium": false}, "Sharing": {"ShareSheetSolarium": false}, "Mail": {"SolariumSearch": false}}` — bare booleans, not `{"Enabled": ...}` under a rogue `Solarium` domain. M7C10's old preset uses different keys and is not the Nugget/EnsWilde list.
3. **FeatureFlags Solarium is obsolete on iOS 27.** Use the **Solarium tab** and `.GlobalPreferences.plist` as above.

Note on v1.1.0 write verification: because AirLift's read is a move-out → read-back → restore cycle, FlagLift does **not** run a read-back after a write unless a read already succeeded in the current session. A successful `al_exploit_write_dir` is reported as "write reported success"; verification is skipped when the read channel has not been proven, so the app never turns a successful write into a speculative move-out.

## How it works

```text
FlagLift (SwiftUI, on-device)
  PairingController        RPPairing host via al_pairing_run_host
    -> Bonjour _remotepairing-pairable-host._tcp
    -> PIN approved in Developer Mode
    -> flaglift_pairing.plist
  AirliftClient            pushes pairing file + target hosts into AirliftFFI
    -> RSD/Lockdown tunnel (loopback VPN host, default 10.7.0.1:49152)
  FeatureFlagsStore/Model  /private/var/preferences/FeatureFlags/{Global,Settings}.plist
    -> al_exploit_read_file    AirTraffic moves target into Media, AFC reads it, moves it back
    -> al_exploit_write_dir    StreamingZip + Books sync + ATAirlock move into target directory
    -> read-back byte compare  rollback via write_dir on mismatch
```

The Rust core (`AirliftFFI`) implements the AirLift chain: `streaming_zip_conduit` unpacks a ZIP containing a relative symlink; the Books sync client passes the asset identifier to `ATAirlock`, which moves a payload through that symlink to the destination outside `/var/mobile/Media`. `com.apple.atc` runs as `mobile`, so target files and directories must be writable by `mobile` (`Global.plist` is documented as `501:501`; verify the actual mode with `Canary test`). Existing-file overwrite depends on the target build's ATAirlock behavior; FlagLift verifies writes by reading them back when the read channel works, and reports a write as submitted/unverified when the read channel is unavailable rather than claiming verification.

The `al_exploit_read_file` / `al_exploit_write_dir` exports come from the pinned vendored `AirliftFFI` build in M7C10 (`de592e4e9abbcc66ec8ea4d8221f90bc24565774`). `scripts/fetch_airlift.sh` downloads `libairlift_ffi.a` (arm64 device, 64 MB) and `airlift.h`, and checks both SHA-256 digests.

### Pairing file and privacy

The pairing file is a device credential. FlagLift keeps it inside the app's Documents container at `flaglift_pairing.plist`, never leaves the sandbox, and the Pairing tab has a Delete button that removes the file and the stored host identity. `flaglift_pairing.plist` is included in the app's Documents and therefore in iTunes/Finder file sharing and device backups unless you delete it.

## Repository layout

```text
Sources/
  FlagLiftApp.swift            @main, installs Rust log callback
  PairingController.swift      on-device RPPairing host (SideInstaller pattern), import/delete pairing file
  Utilities.swift              LocalNetwork permission probe, background audio keep-alive
  AirliftClient.swift          C bridge: read_file, write_dir, canary, respring, host config
  NetworkStatus.swift          utun / en0 detection and RSD host candidates
  FlagLiftModel.swift          read -> parse -> edit -> write -> verify -> rollback state
  FlagDocument.swift           plist parse, flatten flags, toggle, add, serialize XML/binary
  BackupStore.swift            Documents/FlagLiftBackups
  FlagsView.swift, PairingView.swift, LogView.swift, RawXMLView.swift, AddFlagView.swift, BackupsView.swift
  GrappaHelper.{h,m}           ALGetGrappaToken provider for AirTraffic auth
  Info.plist, FlagLift-Bridging-Header.h
scripts/
  fetch_airlift.sh             pinned download + SHA-256 check
  build_ipa.sh                 XcodeGen + xcodebuild + IPA packaging
.github/workflows/build.yml    CI unsigned IPA
project.yml                    XcodeGen project
```

## Limits / notes

- The FeatureFlags directory is `/private/var/preferences/FeatureFlags` (`/var/preferences/...` on the device). Public tooling disagrees on the filename: Nugget/GoldenNugget/M7C10 target `Global.plist`; `FeatureFlags.framework` disassembly names `Settings.plist`. v1.1.0 defaults to `Settings.plist`, probes both, and lets you type any plist name.
- If `al_exploit_read_file` fails, the file may not exist, may be root-owned, or the tunnel/pairing may be bad; check the Log tab.
- `hotd0g`/`worse_query` are not used here: both are confined to other roots (`/private/var/mobile` or container paths) and do not reach `/private/var/preferences`.
- Apple's AirTraffic path is patched in iOS 27.2 beta 3. This app targets 27.0.

## Credits and license

GPL-3.0-or-later. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- **AirLift** — 0xjohnnydev, `https://github.com/0xjohnnydev/airlift`.
- **`al_exploit_read_file` patch design** — jiutinglifeng / AirBeep (`airlift-read-file.patch`), including the read-channel failure notes used above.
- **AirliftFFI / on-device implementation** — Mak5er/AirCard-iOS (MIT) and iOSVNNews/M7C10 (GPL-3.0-or-later), which also supplied the vendored arm64 static library and `al_exploit_read_file` extension.
- **On-device pairing host pattern** — SideInstaller / AirCard-iOS pairing implementation (`ALPairReadyCb`, `ALPairPinCb`, Bonjour `NetService` advertising).
- **GrappaHelper.{h,m}** — Mak5er/AirCard-iOS (MIT).
- **hotd0g / WQHotdog implementation** — Simon Münch (`lostfnm/hotd0g`) and kolbicz/WQFiles (`WQFiles`), GPL-3.0-or-later, vendored here as `Sources/WQHotdog.{h,m}`, `WQAccessSafety.h`, `WQLocalization.{h,m}`.
- **worse_query fallback** — Taj C (`forcequitOS/worse_query`), GPL-3.0-or-later; App Group selection and LiveContainer stand-in handling follow WQFiles 0.9.17 (`Sources/FLWorseQuery.{h,m}`).
- **Liquid Glass keys** — Nugget, lara (`rooootdev/lara`), WorkPlot (`gievano/WorkPlot`), M7C10/Samae (`com.apple.SwiftUI.DisableSolarium`, `SolariumForceFallback` in `.GlobalPreferences.plist`; `UISolariumFloatingContentViewUnfocusedBorderWidth` and the UIKit defaults catalog), Facet (`huami1314/Facet` — per-surface specular/border keys, opacity keys, and the `_CFPreferencesFlushCachesForIdentifier` + re-assert write synchronization pattern for direct plist edits), GoldenNugget (`GoldensHQ/GoldenNugget` — `SolariumDisableOuterRefraction`, `SolariumAllowHDR`, `SBExcludeDockShadow`, `SBExcludeSearchShadow`), and Nugget/EnsWilde feature-flag history.
