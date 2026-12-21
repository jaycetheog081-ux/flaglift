# FlagLift

iOS app that uses **AirLift** (the AirTraffic/ATAirlock Books-sync sandbox escape) to read and write the system FeatureFlags plists at `/private/var/preferences/FeatureFlags/`, with **on-device pairing** modeled on SideInstaller — no Mac and no app on a host required.

- Pair the iPhone with itself over the local RemotePairing service (Bonjour `_remotepairing-pairable-host._tcp`, PIN confirmed in Settings → Privacy & Security → Developer Mode), or import an existing pairing file.
- Connect over the loopback tunnel (LocalDevVPN / SideStore WireGuard style) to RSD port 49152.
- Read `Global.plist` or `Settings.plist` from `/private/var/preferences/FeatureFlags/` through AirLift's `al_exploit_read_file`.
- Browse flags by domain, toggle `Bool` and `{"Enabled": <bool>}` entries, edit raw XML, add new flags.
- Write back through `al_exploit_write_dir`, read the plist back, and compare bytes. Mismatch triggers rollback to the previous remote contents.
- Local backups under `Documents/FlagLiftBackups/` (visible in Files), a canary test for the target directory, and AirTraffic respring.

## Target / requirements

- **Device:** arm64 iPhone on **iOS 27.0** (24A435 RC / 24A437 final tested by AirLift upstream). AirLift's path was fixed in iOS 27.2 beta 3; on later builds the exploit step fails.
- **Books:** install and open the official Apple Books app once so the `com.apple.atc` sync path is ready.
- **Pairing:** in-app pairing needs Developer Mode, the Local Network permission prompt, and background audio while the PIN is approved. Requires iOS 27+.
- **Tunnel:** a loopback VPN such as LocalDevVPN or SideStore's WireGuard tunnel must be running so the app can reach the device's own RSD port (`10.7.0.1:49152` by default; `127.0.0.1` is rejected by `remotepairingdeviced`).
- **Build:** macOS with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The app links an arm64 device-only Rust static library; there is no simulator slice.

## Download / build

Prebuilt unsigned IPA: [FlagLift v1.0.0](https://github.com/jaycetheog081-ux/flaglift/releases/tag/v1.0.0) (`FlagLift.ipa`). Sign it with ESign, AltStore, SideStore, or Xcode before installing.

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
4. **Flags tab:** pick `Global.plist` or `Settings.plist` (typed filename allowed), then **Read**.
5. Toggle flags, edit raw XML from the ⋯ menu, or add a flag. Edits stay in memory until **Write**.
6. **Write** stages the plist, sends it via AirTraffic, then reads the file back and compares bytes. On mismatch the app attempts a rollback to the previously read contents.
7. **Respring** to reload SpringBoard or reboot for flags read at boot. Some flags apply only after a reboot.

Tap **Canary test** to have AirLift create and recover a random file inside `/private/var/preferences/FeatureFlags`; this is the quickest way to verify that the current build and tunnel allow writes there.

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

The Rust core (`AirliftFFI`) implements the AirLift chain: `streaming_zip_conduit` unpacks a ZIP containing a relative symlink; the Books sync client passes the asset identifier to `ATAirlock`, which moves a payload through that symlink to the destination outside `/var/mobile/Media`. `com.apple.atc` runs as `mobile`, so target files and directories must be writable by `mobile` (`Global.plist` is documented as `501:501`; verify the actual mode with `Canary test`). Existing-file overwrite depends on the target build's ATAirlock behavior; FlagLift verifies every write by reading it back and surfaces any failure instead of assuming success.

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

- The FeatureFlags directory is `/private/var/preferences/FeatureFlags` (`/var/preferences/...` on the device). Public tooling disagrees on the filename: Nugget/GoldenNugget/M7C10 target `Global.plist`; `FeatureFlags.framework` disassembly names `Settings.plist`. FlagLift lets you read either and shows what actually exists.
- If `al_exploit_read_file` fails, the file may not exist, may be root-owned, or the tunnel/pairing may be bad; check the Log tab.
- `hotd0g`/`worse_query` are not used here: both are confined to other roots (`/private/var/mobile` or container paths) and do not reach `/private/var/preferences`.
- Apple's AirTraffic path is patched in iOS 27.2 beta 3. This app targets 27.0.

## Credits and license

GPL-3.0-or-later. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- **AirLift** — 0xjohnnydev, `https://github.com/0xjohnnydev/airlift`.
- **AirliftFFI / on-device implementation** — Mak5er/AirCard-iOS (MIT) and iOSVNNews/M7C10 (GPL-3.0-or-later), which also supplied the vendored arm64 static library and `al_exploit_read_file` extension.
- **On-device pairing host pattern** — SideInstaller / AirCard-iOS pairing implementation (`ALPairReadyCb`, `ALPairPinCb`, Bonjour `NetService` advertising).
- **GrappaHelper.{h,m}** — Mak5er/AirCard-iOS (MIT).
