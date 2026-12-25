// Over-RAM Fused Spine-At-Tail nw=1 Collapse, Zero-Coverage Priority Budgeting &
// Prefill-Handoff ROI Isolation (SMH-3)
module overram_fused_spine_collapse_and_handoff_roi_spec {
  var overRam: bool
  var fused: bool
  var batch: int
  var spRow: int
  var floorQ16: int
  var stageCap: int
  var coldCap: int
  var evictColdMmap: bool
  var spUsed: int
  var zcNeed: int
  var defNeed: int
  var lastAdmitted: bool
  var lastZcAdmit: int
  var lastDefAdmit: int
  var prefillPending: bool
  var handoffExemptThisPrefill: int
  var lastRoiCold: bool
  var lastHandoffIo: bool
  var lastSplit1cbHit: bool
  var lastColdTape: bool

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def fusedSpineAdmissible(
      oR: bool, fz: bool, b: int, sp: int, fl: int, sc: int, ev: bool
  ): bool =
    oR and fz and b >= 2 and sp == b - 1 and fl >= 39322 and fl < 65536 and sc > 0 and ev

  pure def zcAlloc(cCap: int, sUsed: int, zNeed: int): int =
    minInt(maxInt(0, cCap - sUsed), zNeed)

  pure def defAlloc(cCap: int, sUsed: int, zNeed: int, dNeed: int): int =
    minInt(maxInt(0, maxInt(0, cCap - sUsed) - zcAlloc(cCap, sUsed, zNeed)), dNeed)

  pure def waveRoiCold(cTape: bool, hasMoe: bool, hasRec: bool, s1cb: bool, hoIo: bool): bool =
    hoIo or (cTape and ((not (hasMoe and hasRec)) or s1cb))

  action init = all {
    overRam' = true,
    fused' = true,
    batch' = 16,
    spRow' = 15,
    floorQ16' = 39322,
    stageCap' = 16,
    coldCap' = 8,
    evictColdMmap' = true,
    spUsed' = 5,
    zcNeed' = 1,
    defNeed' = 6,
    lastAdmitted' = true,
    lastZcAdmit' = 1,
    lastDefAdmit' = 2,
    prefillPending' = false,
    handoffExemptThisPrefill' = 0,
    lastRoiCold' = false,
    lastHandoffIo' = false,
    lastSplit1cbHit' = false,
    lastColdTape' = false,
  }

  action runFusedOrShortlistWave = {
    nondet oR = Set(false, true).oneOf()
    nondet fz = Set(false, true).oneOf()
    nondet b = Set(1, 2, 4, 8, 12, 16, 39).oneOf()
    nondet sp = Set(0, b - 2, b - 1).oneOf()
    nondet fl = Set(39322, 45430, 52429, 65536).oneOf()
    nondet sc = Set(8, 16).oneOf()
    nondet ev = Set(false, true).oneOf()
    nondet sU = Set(0, 3, 5, 8).oneOf()
    nondet zN = Set(0, 1, 2, 4).oneOf()
    nondet dN = Set(0, 4, 10, 16).oneOf()
    val cCap = minInt(sc, maxInt(8, (b + 1) / 2))
    val sClamped = minInt(sU, cCap)
    val adm = fusedSpineAdmissible(oR, fz, b, sp, fl, sc, ev)
    all {
      overRam' = oR,
      fused' = fz,
      batch' = b,
      spRow' = sp,
      floorQ16' = fl,
      stageCap' = sc,
      coldCap' = cCap,
      evictColdMmap' = ev,
      spUsed' = sClamped,
      zcNeed' = zN,
      defNeed' = dN,
      lastAdmitted' = adm,
      lastZcAdmit' = if (adm) zcAlloc(cCap, sClamped, zN) else 0,
      lastDefAdmit' = if (adm) defAlloc(cCap, sClamped, zN, dN) else 0,
      prefillPending' = prefillPending,
      handoffExemptThisPrefill' = handoffExemptThisPrefill,
      lastRoiCold' = lastRoiCold,
      lastHandoffIo' = lastHandoffIo,
      lastSplit1cbHit' = lastSplit1cbHit,
      lastColdTape' = lastColdTape,
    }
  }

  action runLongPrefill = all {
    overRam' = overRam,
    fused' = fused,
    batch' = batch,
    spRow' = spRow,
    floorQ16' = floorQ16,
    stageCap' = stageCap,
    coldCap' = coldCap,
    evictColdMmap' = evictColdMmap,
    spUsed' = spUsed,
    zcNeed' = zcNeed,
    defNeed' = defNeed,
    lastAdmitted' = lastAdmitted,
    lastZcAdmit' = lastZcAdmit,
    lastDefAdmit' = lastDefAdmit,
    prefillPending' = true,
    handoffExemptThisPrefill' = 0,
    lastRoiCold' = false,
    lastHandoffIo' = false,
    lastSplit1cbHit' = false,
    lastColdTape' = false,
  }

  action runDecodeWave = {
    nondet cTape = Set(false, true).oneOf()
    nondet s1cb = Set(false, true).oneOf()
    nondet didIo = Set(false, true).oneOf()
    val hoIo = prefillPending and didIo
    all {
      overRam' = overRam,
      fused' = fused,
      batch' = batch,
      spRow' = spRow,
      floorQ16' = floorQ16,
      stageCap' = stageCap,
      coldCap' = coldCap,
      evictColdMmap' = evictColdMmap,
      spUsed' = spUsed,
      zcNeed' = zcNeed,
      defNeed' = defNeed,
      lastAdmitted' = lastAdmitted,
      lastZcAdmit' = lastZcAdmit,
      lastDefAdmit' = lastDefAdmit,
      prefillPending' = false,
      handoffExemptThisPrefill' = handoffExemptThisPrefill + (if (hoIo) 1 else 0),
      lastRoiCold' = waveRoiCold(cTape, true, true, s1cb, hoIo),
      lastHandoffIo' = hoIo,
      lastSplit1cbHit' = s1cb,
      lastColdTape' = cTape,
    }
  }

  action step = any {
    runFusedOrShortlistWave,
    runLongPrefill,
    runDecodeWave,
  }

  val invInramUntouched: bool =
    (not(overRam)) implies (not(lastAdmitted))

  val invZeroUlpFailClosed: bool =
    (floorQ16 >= 65536) implies (not(lastAdmitted))

  val invVerifySuffixProtected: bool =
    (spRow != batch - 1) implies (not(lastAdmitted))

  val invSingleMwBudget: bool =
    lastAdmitted implies (spUsed + lastZcAdmit + lastDefAdmit <= coldCap and coldCap <= stageCap)

  val invZeroCovPriority: bool =
    (lastAdmitted and lastDefAdmit > 0) implies (lastZcAdmit == zcNeed)

  val invHandoffAtMostOnce: bool =
    handoffExemptThisPrefill <= 1

  val invSteadyStateFallbackCharged: bool =
    ((not(lastHandoffIo)) and (not(lastSplit1cbHit))) implies (not(lastRoiCold))

  val invAll: bool = and {
    invInramUntouched,
    invZeroUlpFailClosed,
    invVerifySuffixProtected,
    invSingleMwBudget,
    invZeroCovPriority,
    invHandoffAtMostOnce,
    invSteadyStateFallbackCharged,
  }
}
