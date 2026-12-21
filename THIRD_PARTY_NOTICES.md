# Third-party notices

HotSlop is released under the GNU General Public License v3.0 or later (see `LICENSE`).

## hotd0g / WQ Files (GPL-3.0-or-later)

`Sources/WQHotdog.h`, `Sources/WQHotdog.m`, `Sources/WQAccessSafety.h`, and
`Sources/WQLocalization.{h,m}` are taken from WQ Files / M7C10
(`https://github.com/kolbicz/WQFiles`, `https://github.com/iOSVNNews/M7C10`),
licensed GPL-3.0-or-later. `Sources/WQSupport.m` and `Sources/WQAccess.h` are
small shims that route `wq_log` into HotSlop's Log tab.

hotd0g is by Simon Münch (`lostfnm`, `https://github.com/lostfnm/hotd0g`).

## worse_query (GPL-3.0-or-later)

`Sources/FLWorseQuery.{h,m}` adapt the LiveContainer-aware App Group selection
from `forcequitOS/worse_query` (Taj C) and `kolbicz/WQFiles` (0.9.17), used as
the no-carrier grant fallback under LiveContainer / AltStore / SideStore.

## Liquid Glass preference keys and write synchronization

The Solarium / Liquid Glass preference keys and the direct-plist write pattern
(flushing `cfprefsd` with `_CFPreferencesFlushCachesForIdentifier` and
re-asserting changed files over multiple rounds) are adapted from public
GPL-3.0 sources:

- `leminlimez/Nugget` — original Liquid Glass tweak keys.
- `Mikasa-san/Samae` and `iOSVNNews/M7C10` — `.GlobalPreferences` Solarium keys
  and the UIKit defaults catalog (`UISolariumFloatingContentView*`).
- `huami1314/Facet` — per-surface specular/border keys, opacity keys, and the
  `cfprefsd` flush + multi-round re-assert write synchronization.
- `rooootdev/lara` — Liquid Glass key set in `.GlobalPreferences.plist`.
- `GoldensHQ/GoldenNugget` — `SolariumDisableOuterRefraction`,
  `SolariumAllowHDR`, `SBExcludeDockShadow`, `SBExcludeSearchShadow`, and key
  channel/domain research.
