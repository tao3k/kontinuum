// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Component-Scoped Quint Spec for In-RAM Zero-Copy 1-CB Strided MoE (`IR-1..IR-4`)
// & Real Multi-Tap DFlash Speculative Roofline (`DF-1..DF-4`).
//
// Bound 1-to-1 with:
//   - `runtime/wavefront/features/elastic-wavefront-moe/specs/inram-strided-roofline-default.json`
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/specs/dflash-drafter-default.json`
//   - `dev/proofs/lean/Wavefront/InRamStridedAndDflashRooflineSafety.lean`

module wavefront_inram_strided_and_dflash_roofline_spec {

  // Default JSON Prototype parameters
  pure val MAX_FILE_RAM_PCT = 70
  pure val MIN_VERIFY_GG_B  = 8
  pure val MOE_TMP_MIB      = 64
  pure val HIGH_MEM_MIB     = 24576
  pure val DFLASH_CAP_HI    = 512
  pure val DFLASH_CAP_LO    = 128
  pure val MIN_GAIN_BPS     = 10300
  pure val MAX_OBS_BPS      = 3500

  pure def inramAdmissible(fileMib: int, ramMib: int, hasRec: bool, ggOk: bool, indOk: bool): bool =
    fileMib > 0 and ramMib > 0 and not(hasRec) and ggOk and indOk and
    (fileMib * 100 <= ramMib * MAX_FILE_RAM_PCT)

  pure def moeTmpSufficient(allocMib: int, batch: int, topK: int, hiddenDim: int): bool =
    batch * topK * hiddenDim * 4 <= allocMib * 1048576

  pure def dflashRamAdmissible(ramMb: int, hostRamMib: int): bool =
    val cap = if (hostRamMib >= HIGH_MEM_MIB) DFLASH_CAP_HI else DFLASH_CAP_LO
    ramMb > 0 and ramMb <= cap

  pure def dflashNetGainOk(elBps: int, tauBps: int, obsBps: int): bool =
    tauBps > 0 and obsBps >= 0 and obsBps <= MAX_OBS_BPS and
    (elBps * 10000 > MIN_GAIN_BPS * (tauBps + obsBps))

  var fileMib: int
  var ramMib: int
  var inramActive: bool
  var ooppHookActive: bool
  var stagingCopies: int
  var cpuLayerSyncs: int
  var warmCalibRuns: int
  var quiescentPromotes: int
  var dflashLoaded: bool
  var dflashRamMb: int
  var dflashStorageMode: int
  var dflashFcCols: int
  var dflashKTaps: int
  var dflashHiddenDim: int
  var dflashWavesAdmitted: int
  var lastElBps: int
  var lastTauBps: int
  var lastObsBps: int

  action init = all {
    fileMib' = 16800,
    ramMib' = 32768,
    inramActive' = false,
    ooppHookActive' = false,
    stagingCopies' = 0,
    cpuLayerSyncs' = 0,
    warmCalibRuns' = 0,
    quiescentPromotes' = 0,
    dflashLoaded' = false,
    dflashRamMb' = 0,
    dflashStorageMode' = 0,
    dflashFcCols' = 0,
    dflashKTaps' = 0,
    dflashHiddenDim' = 2816,
    dflashWavesAdmitted' = 0,
    lastElBps' = 10000,
    lastTauBps' = 10000,
    lastObsBps' = 0,
  }

  action loadModel = {
    nondet fm = oneOf(Set(2400, 16800, 34816))
    nondet rm = oneOf(Set(16384, 32768))
    nondet hr = oneOf(Set(false, true))
    val adm = inramAdmissible(fm, rm, hr, true, true)
    all {
      fileMib' = fm,
      ramMib' = rm,
      inramActive' = adm,
      ooppHookActive' = adm,
      stagingCopies' = 0,
      cpuLayerSyncs' = 0,
      warmCalibRuns' = 0,
      quiescentPromotes' = 0,
      dflashLoaded' = false,
      dflashRamMb' = 0,
      dflashStorageMode' = 0,
      dflashFcCols' = 0,
      dflashKTaps' = 0,
      dflashHiddenDim' = 2816,
      dflashWavesAdmitted' = 0,
      lastElBps' = 10000,
      lastTauBps' = 10000,
      lastObsBps' = 0,
    }
  }

  action runPrefillOrVerifyWave = {
    nondet b = oneOf(Set(1, 4, 8, 16, 128, 512))
    val tmpOk = moeTmpSufficient(MOE_TMP_MIB, b, 8, 2816)
    all {
      fileMib' = fileMib,
      ramMib' = ramMib,
      inramActive' = inramActive,
      ooppHookActive' = ooppHookActive,
      stagingCopies' = if (inramActive) stagingCopies else stagingCopies + 1,
      cpuLayerSyncs' = if (inramActive and ooppHookActive and tmpOk) cpuLayerSyncs else cpuLayerSyncs + 1,
      warmCalibRuns' = warmCalibRuns,
      quiescentPromotes' = quiescentPromotes,
      dflashLoaded' = dflashLoaded,
      dflashRamMb' = dflashRamMb,
      dflashStorageMode' = dflashStorageMode,
      dflashFcCols' = dflashFcCols,
      dflashKTaps' = dflashKTaps,
      dflashHiddenDim' = dflashHiddenDim,
      dflashWavesAdmitted' = dflashWavesAdmitted,
      lastElBps' = lastElBps,
      lastTauBps' = lastTauBps,
      lastObsBps' = lastObsBps,
    }
  }

  action runWarmOrQuiescent = all {
    fileMib' = fileMib,
    ramMib' = ramMib,
    inramActive' = inramActive,
    ooppHookActive' = ooppHookActive,
    stagingCopies' = stagingCopies,
    cpuLayerSyncs' = cpuLayerSyncs,
    warmCalibRuns' = if (inramActive) warmCalibRuns else warmCalibRuns + 1,
    quiescentPromotes' = if (inramActive) quiescentPromotes else quiescentPromotes + 1,
    dflashLoaded' = dflashLoaded,
    dflashRamMb' = dflashRamMb,
    dflashStorageMode' = dflashStorageMode,
    dflashFcCols' = dflashFcCols,
    dflashKTaps' = dflashKTaps,
    dflashHiddenDim' = dflashHiddenDim,
    dflashWavesAdmitted' = dflashWavesAdmitted,
    lastElBps' = lastElBps,
    lastTauBps' = lastTauBps,
    lastObsBps' = lastObsBps,
  }

  action loadDFlash = {
    nondet dr = oneOf(Set(96, 290, 340, 700))
    nondet kt = oneOf(Set(6, 8))
    nondet h  = oneOf(Set(2560, 2816))
    nondet sm = oneOf(Set(0, 1))
    val adm = dflashRamAdmissible(dr, ramMib) and sm == 0
    all {
      fileMib' = fileMib,
      ramMib' = ramMib,
      inramActive' = inramActive,
      ooppHookActive' = ooppHookActive,
      stagingCopies' = stagingCopies,
      cpuLayerSyncs' = cpuLayerSyncs,
      warmCalibRuns' = warmCalibRuns,
      quiescentPromotes' = quiescentPromotes,
      dflashLoaded' = adm,
      dflashRamMb' = if (adm) dr else 0,
      dflashStorageMode' = if (adm) sm else 0,
      dflashFcCols' = if (adm) kt * h else 0,
      dflashKTaps' = if (adm) kt else 0,
      dflashHiddenDim' = h,
      dflashWavesAdmitted' = 0,
      lastElBps' = lastElBps,
      lastTauBps' = lastTauBps,
      lastObsBps' = lastObsBps,
    }
  }

  action proposeDFlashWave = {
    nondet el  = oneOf(Set(11000, 22000, 45000, 65000))
    nondet tau = oneOf(Set(11500, 13500, 15000))
    nondet obs = oneOf(Set(1200, 2500, 4200))
    val ok = dflashLoaded and dflashNetGainOk(el, tau, obs)
    all {
      fileMib' = fileMib,
      ramMib' = ramMib,
      inramActive' = inramActive,
      ooppHookActive' = ooppHookActive,
      stagingCopies' = stagingCopies,
      cpuLayerSyncs' = cpuLayerSyncs,
      warmCalibRuns' = warmCalibRuns,
      quiescentPromotes' = quiescentPromotes,
      dflashLoaded' = dflashLoaded,
      dflashRamMb' = dflashRamMb,
      dflashStorageMode' = dflashStorageMode,
      dflashFcCols' = dflashFcCols,
      dflashKTaps' = dflashKTaps,
      dflashHiddenDim' = dflashHiddenDim,
      dflashWavesAdmitted' = if (ok) dflashWavesAdmitted + 1 else dflashWavesAdmitted,
      lastElBps' = if (ok) el else lastElBps,
      lastTauBps' = if (ok) tau else lastTauBps,
      lastObsBps' = if (ok) obs else lastObsBps,
    }
  }

  action step = any {
    loadModel,
    runPrefillOrVerifyWave,
    runWarmOrQuiescent,
    loadDFlash,
    proposeDFlashWave,
  }

  // IR-1: Over-RAM models (>70% RAM) NEVER activate In-RAM strided mode
  val invOverRamExclusion =
    (fileMib * 100 > ramMib * MAX_FILE_RAM_PCT) implies not(inramActive)

  // IR-3 + IR-4: Active In-RAM strided mode has 0 staging copies, 0 CPU layer syncs, 0 warm/quiescent churn
  val invInRamZeroChurn =
    inramActive implies (
      ooppHookActive and stagingCopies == 0 and cpuLayerSyncs == 0 and
      warmCalibRuns == 0 and quiescentPromotes == 0
    )

  // DF-1 + DF-2 + DF-3: Loaded DFlash always obeys RAM budget, Shared staging (0), and exact fc linearity
  val invDFlashLoadSound =
    dflashLoaded implies (
      dflashRamAdmissible(dflashRamMb, ramMib) and
      dflashStorageMode == 0 and
      dflashKTaps > 0 and
      dflashFcCols == dflashKTaps * dflashHiddenDim
    )

  // DF-4: Any admitted DFlash wave strictly beats 1.03x speedup and respects max observation overhead
  val invDFlashNetGain =
    (dflashWavesAdmitted > 0) implies dflashNetGainOk(lastElBps, lastTauBps, lastObsBps)

  val invAll = invOverRamExclusion and invInRamZeroChurn and invDFlashLoadSound and invDFlashNetGain
}
