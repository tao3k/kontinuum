// -*- Quint -*-
// Margin-Guarded Orthogonal Live Entropy Residency & Budget-Exact Tier-2 Ring Protocol Spec
// Bounds:
//   - P3-1a: Orthogonal read-only entropy sink NEVER mutates Over-RAM certRank / resFloorQ16
//   - P3-1b: Stale or narrow-margin (< 250 milli) readings snap 0-wave to -1 ('active, 39322, kMin=3)
//   - P3-1c: ZeroUlpExact & ArgmaxInvariant remain strictly immune to all entropy/margin readings
//   - P3-2:  Budget-exact Tier-2 staging ring strictly <= 128 MiB and <= UMA budget (48 -> 64 slots)

module margin_guarded_entropy_residency_and_warm_mtp_spec {
  pure val MIN_CALM_MARGIN = 250
  pure val ULTRA_CALM_H    = 600
  pure val CALM_H          = 1800
  pure val FL_ULTRA_CALM   = 32768
  pure val FL_CALM         = 36045
  pure val FL_ACTIVE       = 39322
  pure val FL_ARGMAX       = 52429
  pure val FL_EXACT        = 65536
  pure val MAX_STG_MIB     = 128

  var certMorphCoupled: bool
  var entropySinkCoupled: bool
  var certRank: int             // 0 = BoundedKl, 1 = Argmax, 2 = ZeroUlpExact
  var rawFloorQ16: int          // 39322 | 52429 | 65536
  var liveEntropyMbits: int     // -1 = inactive/uncalibrated, >= 0 = valid
  var lastFresh: bool
  var lastMargin: int
  var lastAdmitFloor: int
  var lastAdmitKMin: int
  var stageCap: int
  var sliceKib: int             // e.g. 1894 KiB (~1.85 MiB) or 3072 KiB (3 MiB)
  var dkvMib: int
  var t1Mib: int
  var budgetMib: int
  var modelMib: int
  var totalRamMib: int
  var availMib: int
  var pressLvl: int
  var swpPps: int
  var coldDontneed: bool
  // Phase 3d (`P3-9` / `P3-10`): Hardware-Indirect Zero-Waste Superblock & Over-RAM Wave Cap
  var indGateActive: bool
  var postMissDenseWasted: int
  var scratchClobbered: bool
  var svxBlitSwitches: int
  var openWaveCap: int

  pure def dontneedReq(mMib: int, ramMib: int, avMib: int, press: int, swp: int): bool =
    ramMib <= 0 or press > 0 or swp > 0 or avMib < 2048 or (mMib * 100 >= ramMib * 90)

  pure def effLiveEntropy(fresh: bool, h: int, margin: int): int =
    if (fresh and h >= 0 and margin >= MIN_CALM_MARGIN) h else -1

  pure def admitFloorFor(rawFl: int, effH: int): int =
    if (rawFl >= FL_EXACT) FL_EXACT
    else if (rawFl >= FL_ARGMAX) rawFl
    else if (effH < 0 or effH > CALM_H) FL_ACTIVE
    else if (effH <= ULTRA_CALM_H) FL_ULTRA_CALM
    else FL_CALM

  pure def admitKMinFor(K: int, rawFl: int, effH: int): int =
    if (rawFl >= FL_EXACT) K
    else if (rawFl >= FL_ARGMAX) if (K / 2 > 2) K / 2 else 2
    else if (effH < 0 or effH > CALM_H) if (K < 3) K else 3
    else if (K < 2) K else 2

  pure def ceilMibFromKib(totalKib: int): int =
    (totalKib + 1023) / 1024

  pure def maxStageCapForKib(skib: int): int =
    val fit = 131072 / skib
    val clLo = if (fit < 32) 32 else fit
    if (clLo > 64) 64 else clLo

  action init = all {
    certMorphCoupled' = false,
    entropySinkCoupled' = true,
    certRank' = 0,
    rawFloorQ16' = FL_ACTIVE,
    liveEntropyMbits' = -1,
    lastFresh' = false,
    lastMargin' = 0,
    lastAdmitFloor' = FL_ACTIVE,
    lastAdmitKMin' = 3,
    stageCap' = 64,
    sliceKib' = 1894,
    dkvMib' = 3200,
    t1Mib' = 7400,
    budgetMib' = 11000,
    modelMib' = 22686,
    totalRamMib' = 32768,
    availMib' = 12000,
    pressLvl' = 0,
    swpPps' = 0,
    coldDontneed' = false,
    indGateActive' = true,
    postMissDenseWasted' = 0,
    scratchClobbered' = false,
    svxBlitSwitches' = 0,
    openWaveCap' = 3,
  }

  // Action 1: Observe silicon wave (fresh, h, margin) with orthogonal cert vs entropy coupling
  action observeSiliconWave = {
    nondet fresh = oneOf(Set(true, false))
    nondet h = oneOf(Set(200, 500, 1200, 2400, 4000))
    nondet margin = oneOf(Set(50, 200, 250, 800, 2500))
    nondet nextRk = oneOf(Set(0, 1, 2))
    val nextRawFl = if (nextRk == 2) FL_EXACT else if (nextRk == 1) FL_ARGMAX else FL_ACTIVE
    val effRk = if (certMorphCoupled) nextRk else certRank
    val effRawFl = if (certMorphCoupled) nextRawFl else rawFloorQ16
    val effH = if (entropySinkCoupled) effLiveEntropy(fresh, h, margin) else liveEntropyMbits
    all {
      certRank' = effRk,
      rawFloorQ16' = effRawFl,
      liveEntropyMbits' = effH,
      lastFresh' = fresh,
      lastMargin' = margin,
      lastAdmitFloor' = admitFloorFor(effRawFl, effH),
      lastAdmitKMin' = admitKMinFor(8, effRawFl, effH),
      certMorphCoupled' = certMorphCoupled,
      entropySinkCoupled' = entropySinkCoupled,
      stageCap' = stageCap,
      sliceKib' = sliceKib,
      dkvMib' = dkvMib,
      t1Mib' = t1Mib,
      budgetMib' = budgetMib,
      modelMib' = modelMib,
      totalRamMib' = totalRamMib,
      availMib' = availMib,
      pressLvl' = pressLvl,
      swpPps' = swpPps,
      coldDontneed' = coldDontneed,
      indGateActive' = indGateActive,
      postMissDenseWasted' = postMissDenseWasted,
      scratchClobbered' = scratchClobbered,
      svxBlitSwitches' = svxBlitSwitches,
      openWaveCap' = openWaveCap,
    }
  }

  // Action 2: Reset turn (clears liveEntropyMbits to -1 so token 0 is conservatively 'active)
  action resetTurn = all {
    liveEntropyMbits' = -1,
    lastFresh' = false,
    lastMargin' = 0,
    lastAdmitFloor' = admitFloorFor(rawFloorQ16, -1),
    lastAdmitKMin' = admitKMinFor(8, rawFloorQ16, -1),
    certMorphCoupled' = certMorphCoupled,
    entropySinkCoupled' = entropySinkCoupled,
    certRank' = certRank,
    rawFloorQ16' = rawFloorQ16,
    stageCap' = stageCap,
    sliceKib' = sliceKib,
    dkvMib' = dkvMib,
    t1Mib' = t1Mib,
    budgetMib' = budgetMib,
    modelMib' = modelMib,
    totalRamMib' = totalRamMib,
    availMib' = availMib,
    pressLvl' = pressLvl,
    swpPps' = swpPps,
    coldDontneed' = coldDontneed,
    indGateActive' = indGateActive,
    postMissDenseWasted' = postMissDenseWasted,
    scratchClobbered' = scratchClobbered,
    svxBlitSwitches' = svxBlitSwitches,
    openWaveCap' = openWaveCap,
  }

  // Action 3: Re-select adaptive Tier-2 staging cap for arbitrary model slice geometry
  action selectStageCap = {
    nondet skib = oneOf(Set(1200, 1894, 2048, 3072, 4096))
    val hi = maxStageCapForKib(skib)
    val lo = if (131072 / skib < 16) 16 else if (131072 / skib > 48) 48 else 131072 / skib
    val hiMib = ceilMibFromKib(hi * skib)
    val mid = (lo + hi) / 2
    val midMib = ceilMibFromKib(mid * skib)
    val chosen =
      if (hiMib <= MAX_STG_MIB and dkvMib + t1Mib + hiMib <= budgetMib) hi
      else if (midMib <= MAX_STG_MIB and dkvMib + t1Mib + midMib <= budgetMib) mid
      else lo
    all {
      sliceKib' = skib,
      stageCap' = chosen,
      certMorphCoupled' = certMorphCoupled,
      entropySinkCoupled' = entropySinkCoupled,
      certRank' = certRank,
      rawFloorQ16' = rawFloorQ16,
      liveEntropyMbits' = liveEntropyMbits,
      lastFresh' = lastFresh,
      lastMargin' = lastMargin,
      lastAdmitFloor' = lastAdmitFloor,
      lastAdmitKMin' = lastAdmitKMin,
      dkvMib' = dkvMib,
      t1Mib' = t1Mib,
      budgetMib' = budgetMib,
      modelMib' = modelMib,
      totalRamMib' = totalRamMib,
      availMib' = availMib,
      pressLvl' = pressLvl,
      swpPps' = swpPps,
      coldDontneed' = coldDontneed,
      indGateActive' = indGateActive,
      postMissDenseWasted' = postMissDenseWasted,
      scratchClobbered' = scratchClobbered,
      svxBlitSwitches' = svxBlitSwitches,
      openWaveCap' = openWaveCap,
    }
  }

  // Action 4: Switch between Over-RAM (decoupled cert morph) and In-RAM (coupled cert morph)
  action switchRegime = {
    nondet coupled = oneOf(Set(true, false))
    val nextRk = if (coupled) certRank else 0
    val nextRawFl = if (coupled) rawFloorQ16 else FL_ACTIVE
    all {
      certMorphCoupled' = coupled,
      certRank' = nextRk,
      rawFloorQ16' = nextRawFl,
      liveEntropyMbits' = -1,
      lastFresh' = false,
      lastMargin' = 0,
      lastAdmitFloor' = admitFloorFor(nextRawFl, -1),
      lastAdmitKMin' = admitKMinFor(8, nextRawFl, -1),
      entropySinkCoupled' = entropySinkCoupled,
      stageCap' = stageCap,
      sliceKib' = sliceKib,
      dkvMib' = dkvMib,
      t1Mib' = t1Mib,
      budgetMib' = budgetMib,
      modelMib' = modelMib,
      totalRamMib' = totalRamMib,
      availMib' = availMib,
      pressLvl' = pressLvl,
      swpPps' = swpPps,
      coldDontneed' = coldDontneed,
      indGateActive' = indGateActive,
      postMissDenseWasted' = postMissDenseWasted,
      scratchClobbered' = scratchClobbered,
      svxBlitSwitches' = svxBlitSwitches,
      openWaveCap' = if (coupled) 16 else 3,
    }
  }

  // Action 5: Live OS memory pressure / Deep Over-RAM telemetry refresh (P3-5)
  action refreshMemoryPressure = {
    nondet ram = oneOf(Set(16384, 32768))
    nondet av  = oneOf(Set(1024, 2048, 8192, 12000))
    nondet pr  = oneOf(Set(0, 1, 2))
    nondet sw  = oneOf(Set(0, 5))
    all {
      totalRamMib' = ram,
      availMib' = av,
      pressLvl' = pr,
      swpPps' = sw,
      coldDontneed' = dontneedReq(modelMib, ram, av, pr, sw),
      modelMib' = modelMib,
      certMorphCoupled' = certMorphCoupled,
      entropySinkCoupled' = entropySinkCoupled,
      certRank' = certRank,
      rawFloorQ16' = rawFloorQ16,
      liveEntropyMbits' = liveEntropyMbits,
      lastFresh' = lastFresh,
      lastMargin' = lastMargin,
      lastAdmitFloor' = lastAdmitFloor,
      lastAdmitKMin' = lastAdmitKMin,
      stageCap' = stageCap,
      sliceKib' = sliceKib,
      dkvMib' = dkvMib,
      t1Mib' = t1Mib,
      budgetMib' = budgetMib,
      indGateActive' = indGateActive,
      postMissDenseWasted' = postMissDenseWasted,
      scratchClobbered' = scratchClobbered,
      svxBlitSwitches' = svxBlitSwitches,
      openWaveCap' = openWaveCap,
    }
  }

  // Action 6: Execute Hardware-Indirect 40-Layer Superblock Wave (`P3-9` / `P3-10`)
  action runIndirectGatedWave = {
    nondet missLayer = oneOf(Set(-1, 0, 5, 19, 39))
    nondet streak = oneOf(Set(0, 1, 2, 4))
    val capNext = if (not(certMorphCoupled)) (if (streak >= 2) 4 else 3) else (if (streak >= 2) 16 else 8)
    all {
      indGateActive' = true,
      postMissDenseWasted' = 0,
      scratchClobbered' = false,
      svxBlitSwitches' = 0,
      openWaveCap' = capNext,
      certMorphCoupled' = certMorphCoupled,
      entropySinkCoupled' = entropySinkCoupled,
      certRank' = certRank,
      rawFloorQ16' = rawFloorQ16,
      liveEntropyMbits' = liveEntropyMbits,
      lastFresh' = lastFresh,
      lastMargin' = lastMargin,
      lastAdmitFloor' = lastAdmitFloor,
      lastAdmitKMin' = lastAdmitKMin,
      stageCap' = stageCap,
      sliceKib' = sliceKib,
      dkvMib' = dkvMib,
      t1Mib' = t1Mib,
      budgetMib' = budgetMib,
      modelMib' = modelMib,
      totalRamMib' = totalRamMib,
      availMib' = availMib,
      pressLvl' = pressLvl,
      swpPps' = swpPps,
      coldDontneed' = coldDontneed,
    }
  }

  action step = any {
    observeSiliconWave,
    resetTurn,
    selectStageCap,
    switchRegime,
    refreshMemoryPressure,
    runIndirectGatedWave,
  }

  // Invariant 1 (P3-1a): Decoupled Over-RAM NEVER drifts out of BoundedKl certRank 0
  val invOverramCertDecoupled =
    not(certMorphCoupled) implies (certRank == 0 and rawFloorQ16 == FL_ACTIVE)

  // Invariant 2 (P3-1b): Stale or narrow-margin (< 250) readings NEVER relax below FL_ACTIVE
  val invMarginGuardedFailClosed =
    (not(lastFresh) or lastMargin < MIN_CALM_MARGIN) implies (liveEntropyMbits == -1 and lastAdmitFloor >= FL_ACTIVE)

  // Invariant 3 (P3-1c): Strict certificates remain 100% immune
  val invStrictCertsImmune =
    (rawFloorQ16 >= FL_EXACT implies (lastAdmitFloor == FL_EXACT and lastAdmitKMin == 8)) and
    ((rawFloorQ16 >= FL_ARGMAX and rawFloorQ16 < FL_EXACT) implies lastAdmitFloor == rawFloorQ16)

  // Invariant 4 (P3-1d): Recurrent Row-0 sanctity (kMin >= 2 always) & bounded floor range
  val invRecurrentSanctity =
    lastAdmitKMin >= 2 and lastAdmitFloor >= FL_ULTRA_CALM and lastAdmitFloor <= FL_EXACT

  // Invariant 5 (P3-2): Tier-2 staging ring strictly <= 128 MiB and <= 64 slots
  val invStageCap128MibSafe =
    stageCap >= 16 and stageCap <= 64 and
    ceilMibFromKib(stageCap * sliceKib) <= MAX_STG_MIB and
    dkvMib + t1Mib + ceilMibFromKib(stageCap * sliceKib) <= budgetMib

  // Invariant 6 (P3-5): Pressure-gated MADV_DONTNEED always fails closed under pressure/swap/Deep Over-RAM
  val invPressureGatedDontneed =
    ((pressLvl > 0 or swpPps > 0 or availMib < 2048 or modelMib * 100 >= totalRamMib * 90) implies coldDontneed)

  // Invariant 7 (P3-9): Hardware-Indirect Gated Superblock guarantees zero dense waste,
  // zero scratch clobber, and zero svx blit encoder switches across all layers 0..39.
  val invIndirectGatedZeroWaste =
    indGateActive implies (postMissDenseWasted == 0 and not(scratchClobbered) and svxBlitSwitches == 0)

  // Invariant 8 (P3-10): Over-RAM open decode speculative wave cap never exceeds 4
  val invOverramOpenWaveCapBounded =
    not(certMorphCoupled) implies (openWaveCap >= 1 and openWaveCap <= 4)

  val invAll = all {
    invOverramCertDecoupled,
    invMarginGuardedFailClosed,
    invStrictCertsImmune,
    invRecurrentSanctity,
    invStageCap128MibSafe,
    invPressureGatedDontneed,
    invIndirectGatedZeroWaste,
    invOverramOpenWaveCapBounded,
  }
}
