// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Component-Scoped Quint Model for Fail-Closed Fast-Path Integrity (`FI-1..FI-4`)
// and Over-RAM SSD-I/O Roofline Governor (`OR-1..OR-4`).
// Bound 1-to-1 with `Wavefront/FastPathIntegrityAndOverRamRooflineSafety.lean` and
// `runtime/wavefront/features/elastic-wavefront-moe/specs/fastpath-and-overram-roofline-default.json`.

module wavefront_fastpath_integrity_and_overram_roofline_spec {

  val TOTAL_DEPS: int = 60
  val HOST_RAM_MIB: int = 32768
  val TRIGGER_PCT: int = 95
  val WARM_COLD_CAP: int = 32
  val COLD_BOOT_CAP: int = 48
  val STAGE_CAP: int = 48
  val N_EXPERTS: int = 256
  val LIVE_BOOT_PCT: int = 25

  var trackedDeps: int
  var srcDigestMatch: bool
  var missingSymbols: int
  var kmslAdmitted: bool

  var strictFastPath: bool
  var indOk: bool
  var ggOk: bool
  var gatedRecOk: bool
  var verdict: str // "certified" | "degraded-warn" | "rejected-fail-closed"

  var modelFileMib: int
  var liveHot: int
  var floorQ16: int
  var evictColdMmap: bool
  var spineExact: bool
  var coldStaged: int
  var microWaves: int
  var swapouts: int

  pure def kmslOk(td: int, dm: bool, ms: int): bool =
    td == TOTAL_DEPS and dm and ms == 0

  pure def isOverRam(fmib: int): bool =
    fmib * 100 >= HOST_RAM_MIB * TRIGGER_PCT

  pure def selectColdCap(overRam: bool, lh: int): int =
    if (not(overRam)) 0
    else if (lh * 100 < N_EXPERTS * LIVE_BOOT_PCT) COLD_BOOT_CAP
    else WARM_COLD_CAP

  pure def computeMicroWaves(cs: int, sc: int): int =
    if (cs <= 0) 1 else (cs + sc - 1) / sc

  action init = all {
    trackedDeps' = TOTAL_DEPS,
    srcDigestMatch' = true,
    missingSymbols' = 0,
    kmslAdmitted' = true,
    strictFastPath' = true,
    indOk' = true,
    ggOk' = true,
    gatedRecOk' = true,
    verdict' = "certified",
    modelFileMib' = 33778,
    liveHot' = 0,
    floorQ16' = 39322,
    evictColdMmap' = true,
    spineExact' = true,
    coldStaged' = COLD_BOOT_CAP,
    microWaves' = 1,
    swapouts' = 0,
  }

  // Simulate `.kmsl` cache check under arbitrary dependency-tracking / symbol drift.
  action checkKmslCache = {
    nondet td = oneOf(Set(33, 59, 60))
    nondet dm = oneOf(Set(true, false))
    nondet ms = oneOf(Set(0, 1, 4))
    val ok = kmslOk(td, dm, ms)
    all {
      trackedDeps' = td,
      srcDigestMatch' = dm,
      missingSymbols' = ms,
      kmslAdmitted' = ok,
      strictFastPath' = strictFastPath,
      indOk' = indOk,
      ggOk' = ggOk,
      gatedRecOk' = gatedRecOk,
      verdict' = verdict,
      modelFileMib' = modelFileMib,
      liveHot' = liveHot,
      floorQ16' = floorQ16,
      evictColdMmap' = evictColdMmap,
      spineExact' = spineExact,
      coldStaged' = coldStaged,
      microWaves' = microWaves,
      swapouts' = swapouts,
    }
  }

  // Simulate finalize fast-path contract evaluation under arbitrary PSO availability.
  action evalFastPathContract = {
    nondet strict = oneOf(Set(true, false))
    nondet iOk = oneOf(Set(true, false))
    nondet gOk = oneOf(Set(true, false))
    nondet rOk = oneOf(Set(true, false))
    val allOk = iOk and gOk and rOk
    val v = if (allOk) "certified" else if (strict) "rejected-fail-closed" else "degraded-warn"
    all {
      trackedDeps' = trackedDeps,
      srcDigestMatch' = srcDigestMatch,
      missingSymbols' = missingSymbols,
      kmslAdmitted' = kmslAdmitted,
      strictFastPath' = strict,
      indOk' = iOk,
      ggOk' = gOk,
      gatedRecOk' = rOk,
      verdict' = v,
      modelFileMib' = modelFileMib,
      liveHot' = liveHot,
      floorQ16' = floorQ16,
      evictColdMmap' = evictColdMmap,
      spineExact' = spineExact,
      coldStaged' = coldStaged,
      microWaves' = microWaves,
      swapouts' = swapouts,
    }
  }

  // Simulate Over-RAM vs In-RAM prefill wave compaction.
  action runPrefillWave = {
    nondet fmib = oneOf(Set(15100, 22000, 33778))
    nondet lh = oneOf(Set(0, 32, 80, 99))
    nondet fl = oneOf(Set(39322, 45430, 65536))
    val over = isOverRam(fmib)
    val cap = selectColdCap(over, lh)
    val evict = if (over) true else false
    val compact = over and fl < 65536 and cap > 0 and cap <= STAGE_CAP and evict
    val staged = if (compact) cap else if (over) 48 else 24
    all {
      trackedDeps' = trackedDeps,
      srcDigestMatch' = srcDigestMatch,
      missingSymbols' = missingSymbols,
      kmslAdmitted' = kmslAdmitted,
      strictFastPath' = strictFastPath,
      indOk' = indOk,
      ggOk' = ggOk,
      gatedRecOk' = gatedRecOk,
      verdict' = verdict,
      modelFileMib' = fmib,
      liveHot' = lh,
      floorQ16' = fl,
      evictColdMmap' = evict,
      spineExact' = true,
      coldStaged' = staged,
      microWaves' = computeMicroWaves(staged, STAGE_CAP),
      swapouts' = if (over and not(evict)) swapouts + 1 else swapouts,
    }
  }

  action step = any { checkKmslCache, evalFastPathContract, runPrefillWave }

  // FI-1 & FI-2: No stale or incomplete `.kmsl` entry is ever admitted.
  val invKmslClosure =
    kmslAdmitted implies (trackedDeps == TOTAL_DEPS and srcDigestMatch and missingSymbols == 0)

  // FI-3 & FI-4: Strict mode never silently degrades; certified implies all fast-path planes ready.
  val invFastPathStrict =
    (strictFastPath and not(indOk and ggOk and gatedRecOk)) implies (verdict == "rejected-fail-closed")

  val invCertifiedComplete =
    (verdict == "certified") implies (indOk and ggOk and gatedRecOk)

  // OR-1..OR-4: Over-RAM regime always enforces MADV_DONTNEED, nw = 1, spine exactness, zero swapouts.
  val invOverRamRoofline =
    (isOverRam(modelFileMib) implies (evictColdMmap and coldStaged <= STAGE_CAP and microWaves == 1)) and
    spineExact and swapouts == 0

  val invAll = invKmslClosure and invFastPathStrict and invCertifiedComplete and invOverRamRoofline
}
