// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BankedGdnPoolSafeQuotientSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module banked_gdn_pool_and_safe_quotient_base {
  pure val MAX_UMA_BYTES = 536870912
  pure val LANE_BYTES = 53477376
  pure val MAX_LANES = 8
  pure val ALL_TOKS = Set(0, 1, 2, 3, 4, 5, 6, 7)

  var hasBank: bool
  var ownerProgId: int
  var capK: int
  var activeBytes: int
  var blittedLanes: int
  var allocCount: int
  var reuseCount: int
  var freeCount: int
  var peakBytes: int
  var waveZeroRuns: int
  var lastWaveProg: int
  var lastWaveK: int
  var lastWaveClean: bool
  var lastRejectedRed: bool
  var quotientMode: bool
  var lastFedWinner: str
  var lastStagedTok: int

  pure def compId(t: int): int =
    (if (((t == 0) or (t == 1))) 0 else (if (((t == 2) or (t == 3))) 2 else t))

  pure def minIdNorm(t: int): int =
    (if ((t == 1)) 0 else (if ((t == 3)) 2 else t))

  pure def buggyNonTransitiveNorm(t: int): int =
    (if ((t == 2)) 1 else (if ((t == 1)) 0 else t))

  pure def arbitrateFed(sxLen: int, sxBranches: int, tjLen: int, tjTier: str): str =
    (if ((sxLen <= 1)) (if (((tjLen > 1) and (tjTier != "miss"))) "trace-jit" else "none") else (if ((tjTier == "hi6")) (if ((sxBranches == 0)) (if ((tjLen > sxLen)) "trace-jit" else "suffix") else (if ((tjLen >= (2 * sxLen))) "trace-jit" else "suffix")) else (if ((tjTier == "lo4")) (if (((sxBranches == 0) and (tjLen >= (2 * sxLen)))) "trace-jit" else "suffix") else "suffix")))

  action init = all {
    hasBank' = false,
    ownerProgId' = 0,
    capK' = 0,
    activeBytes' = 0,
    blittedLanes' = 0,
    allocCount' = 0,
    reuseCount' = 0,
    freeCount' = 0,
    peakBytes' = 0,
    waveZeroRuns' = 0,
    lastWaveProg' = 0,
    lastWaveK' = 0,
    lastWaveClean' = true,
    lastRejectedRed' = false,
    quotientMode' = true,
    lastFedWinner' = "none",
    lastStagedTok' = 0,
  }

  action acquirePool(reqProg: int, reqK: int): bool = {
    val needBytes = (reqK * LANE_BYTES)
    val validReq = and {
    (reqProg >= 1),
    (reqK >= 1),
    (reqK <= MAX_LANES),
    (needBytes <= MAX_UMA_BYTES)
  }
    val isHit = and {
    hasBank,
    (ownerProgId == reqProg),
    (reqK <= capK),
    (activeBytes <= MAX_UMA_BYTES)
  }
    all {
      validReq,
      hasBank' = true,
      ownerProgId' = (if (isHit) ownerProgId else reqProg),
      capK' = (if (isHit) capK else reqK),
      activeBytes' = (if (isHit) activeBytes else needBytes),
      blittedLanes' = 0,
      allocCount' = (if (isHit) allocCount else (allocCount + 1)),
      reuseCount' = (if (isHit) (reuseCount + 1) else reuseCount),
      freeCount' = (if (isHit) freeCount else (freeCount + (if (hasBank) 1 else 0))),
      peakBytes' = (if (isHit) peakBytes else (if ((needBytes > peakBytes)) needBytes else peakBytes)),
      lastRejectedRed' = false,
      waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK, lastWaveClean' = lastWaveClean, quotientMode' = quotientMode, lastFedWinner' = lastFedWinner,
      lastStagedTok' = lastStagedTok,
    }
  }

  action blitPrefixLanes(reqProg: int, reqK: int): bool = all {
    hasBank,
    (ownerProgId == reqProg),
    (reqK >= 1),
    (reqK <= capK),
    blittedLanes' = reqK,
    lastRejectedRed' = false,
    hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, allocCount' = allocCount, reuseCount' = reuseCount,
    freeCount' = freeCount, peakBytes' = peakBytes, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK, lastWaveClean' = lastWaveClean,
    quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
  }

  action runWaveZero(reqProg: int, reqK: int): bool = all {
    hasBank,
    (ownerProgId == reqProg),
    (reqK >= 1),
    (reqK <= capK),
    (blittedLanes >= reqK),
    (activeBytes <= MAX_UMA_BYTES),
    waveZeroRuns' = (waveZeroRuns + 1),
    lastWaveProg' = reqProg,
    lastWaveK' = reqK,
    lastWaveClean' = true,
    blittedLanes' = 0,
    lastRejectedRed' = false,
    hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, allocCount' = allocCount, reuseCount' = reuseCount,
    freeCount' = freeCount, peakBytes' = peakBytes, quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
  }

  action releasePool: bool = all {
    hasBank,
    hasBank' = false,
    ownerProgId' = 0,
    capK' = 0,
    activeBytes' = 0,
    blittedLanes' = 0,
    freeCount' = (freeCount + 1),
    lastRejectedRed' = false,
    allocCount' = allocCount, reuseCount' = reuseCount, peakBytes' = peakBytes, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK,
    lastWaveClean' = lastWaveClean, quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
  }

  action redRejectUnblittedWave(reqProg: int, reqK: int): bool = all {
    hasBank,
    (blittedLanes < reqK),
    lastRejectedRed' = true,
    hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, blittedLanes' = blittedLanes, allocCount' = allocCount,
    reuseCount' = reuseCount, freeCount' = freeCount, peakBytes' = peakBytes, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK,
    lastWaveClean' = lastWaveClean, quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
  }

  action federateWave(sxLen: int, sxBranches: int, tjLen: int, tjTier: str, rawTok: int): bool = {
    val w = arbitrateFed(sxLen, sxBranches, tjLen, tjTier)
    val staged = (if ((w == "none")) 0 else (if (quotientMode) minIdNorm(rawTok) else rawTok))
    all {
      ALL_TOKS.contains(rawTok),
      lastFedWinner' = w,
      lastStagedTok' = staged,
      lastRejectedRed' = false,
      hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, blittedLanes' = blittedLanes, allocCount' = allocCount,
      reuseCount' = reuseCount, freeCount' = freeCount, peakBytes' = peakBytes, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK,
      lastWaveClean' = lastWaveClean, quotientMode' = quotientMode,
    }
  }

  action baseStep = any {
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      acquirePool(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      blitPrefixLanes(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      runWaveZero(reqProg, reqK)
    },
    releasePool,
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      redRejectUnblittedWave(reqProg, reqK)
    },
    {
      nondet sxLen = oneOf(Set(1, 3, 5))
      nondet sxBranches = oneOf(Set(0, 1))
      nondet tjLen = oneOf(Set(1, 6, 10))
      nondet tjTier = oneOf(Set("miss", "lo4", "hi6"))
      nondet rawTok = oneOf(ALL_TOKS)
      federateWave(sxLen, sxBranches, tjLen, tjTier, rawTok)
    },
  }

  val invUmaBounded = ((peakBytes <= MAX_UMA_BYTES) and (activeBytes <= MAX_UMA_BYTES))
  val invNoUnfreedBankLeak = (if (hasBank) (allocCount == (freeCount + 1)) else (allocCount == freeCount))
  val invCleanWaveExecution = (lastWaveClean and (blittedLanes <= capK))
  val invMinIdQuotientIdempotentAndExact = ALL_TOKS.forall(t => and {
    (minIdNorm(minIdNorm(t)) == minIdNorm(t)),
    (minIdNorm(t) <= t),
    (compId(minIdNorm(t)) == compId(t)),
    ((t >= 4) implies (minIdNorm(t) == t))
  })
  val invStagedInCanonicalSubAlphabet = (quotientMode implies (minIdNorm(lastStagedTok) == lastStagedTok))

  val invAll = all {
    invUmaBounded,
    invNoUnfreedBankLeak,
    invCleanWaveExecution,
    invMinIdQuotientIdempotentAndExact,
    invStagedInCanonicalSubAlphabet,
  }
}

module banked_gdn_pool_and_safe_quotient_spec {
  import banked_gdn_pool_and_safe_quotient_base.*
  export banked_gdn_pool_and_safe_quotient_base.*

  action step = baseStep

  run poolReuseZeroAllocTest =
    init
      .then(acquirePool(1, 4))
      .then(blitPrefixLanes(1, 4))
      .then(runWaveZero(1, 4))
      .then(acquirePool(1, 4))
      .expect(and {
    (allocCount == 1),
    (reuseCount == 1),
    (blittedLanes == 0),
    invAll
  })
      .then(blitPrefixLanes(1, 4))
      .then(runWaveZero(1, 4))
      .then(acquirePool(1, 2))
      .expect(and {
    (allocCount == 1),
    (reuseCount == 2),
    (peakBytes == (4 * LANE_BYTES)),
    invAll
  })
      .then(releasePool)
      .expect(and {
    not(hasBank),
    (allocCount == freeCount),
    invAll
  })

  run poolFreeBeforeGrowTest =
    init
      .then(acquirePool(1, 4))
      .then(acquirePool(1, 8))
      .expect(and {
    (allocCount == 2),
    (freeCount == 1),
    (peakBytes == (8 * LANE_BYTES)),
    invAll
  })
      .then(releasePool)
      .expect(and {
    (freeCount == 2),
    invAll
  })

  run redNeg48aProgSwitchNoReuseTest =
    init
      .then(acquirePool(1, 4))
      .then(acquirePool(2, 4))
      .expect(and {
    (ownerProgId == 2),
    (reuseCount == 0),
    (allocCount == 2),
    (freeCount == 1),
    invAll
  })

  run redNeg48bSkipBlitRejectedTest =
    init
      .then(acquirePool(1, 4))
      .then(blitPrefixLanes(1, 4))
      .then(runWaveZero(1, 4))
      .then(acquirePool(1, 4))
      .then(redRejectUnblittedWave(1, 4))
      .expect(and {
    lastRejectedRed,
    (waveZeroRuns == 1),
    invAll
  })

  run redNeg48cUnfreedGrowExceedsUmaTest =
    init
      .expect(((((4 + 8) * LANE_BYTES) > MAX_UMA_BYTES) and ((8 * LANE_BYTES) <= MAX_UMA_BYTES)))

  run redNeg49NonTransitiveBreaksIdempotenceTest =
    init
      .expect(and {
    (buggyNonTransitiveNorm(buggyNonTransitiveNorm(2)) != buggyNonTransitiveNorm(2)),
    (minIdNorm(5) == 5),
    (minIdNorm(7) == 7),
    (minIdNorm(1) == 0),
    (minIdNorm(3) == 2),
    invMinIdQuotientIdempotentAndExact
  })

  run redNeg50FederationAntiShadowingTest =
    init
      .then(federateWave(3, 0, 10, "hi6", 1))
      .expect(and {
    (lastFedWinner == "trace-jit"),
    (lastStagedTok == 0),
    invAll
  })
      .then(federateWave(3, 0, 6, "lo4", 3))
      .expect(and {
    (lastFedWinner == "trace-jit"),
    (lastStagedTok == 2),
    invAll
  })

  run suffixWinnerCanonicalProjectionTest =
    init
      .then(federateWave(5, 1, 6, "hi6", 1))
      .expect(and {
    (lastFedWinner == "suffix"),
    (lastStagedTok == 0),
    invAll
  })
}

module neg1_unfreed_grow_exceeds_uma {
  import banked_gdn_pool_and_safe_quotient_base.*

  action acquirePool__mut(reqProg: int, reqK: int): bool = {
    val needBytes = (reqK * LANE_BYTES)
    val validReq = and {
    (reqProg >= 1),
    (reqK >= 1),
    (reqK <= MAX_LANES),
    (needBytes <= MAX_UMA_BYTES)
  }
    val isHit = and {
    hasBank,
    (ownerProgId == reqProg),
    (reqK <= capK),
    (activeBytes <= MAX_UMA_BYTES)
  }
    all {
      validReq,
      hasBank' = true,
      ownerProgId' = reqProg,
      capK' = reqK,
      activeBytes' = (activeBytes + needBytes),
      blittedLanes' = 0,
      allocCount' = (allocCount + 1),
      peakBytes' = (peakBytes + needBytes),
      lastRejectedRed' = false,
      reuseCount' = reuseCount, freeCount' = freeCount, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK, lastWaveClean' = lastWaveClean,
      quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
    }
  }

  action step = any {
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      acquirePool__mut(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      blitPrefixLanes(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      runWaveZero(reqProg, reqK)
    },
    releasePool,
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      redRejectUnblittedWave(reqProg, reqK)
    },
    {
      nondet sxLen = oneOf(Set(1, 3, 5))
      nondet sxBranches = oneOf(Set(0, 1))
      nondet tjLen = oneOf(Set(1, 6, 10))
      nondet tjTier = oneOf(Set("miss", "lo4", "hi6"))
      nondet rawTok = oneOf(ALL_TOKS)
      federateWave(sxLen, sxBranches, tjLen, tjTier, rawTok)
    },
  }
}

module neg2_skip_blit_wave_zero {
  import banked_gdn_pool_and_safe_quotient_base.*

  action runWaveZero__mut(reqProg: int, reqK: int): bool = all {
    hasBank,
    (ownerProgId == reqProg),
    (reqK >= 1),
    (reqK <= capK),
    waveZeroRuns' = (waveZeroRuns + 1),
    lastWaveProg' = reqProg,
    lastWaveK' = reqK,
    lastWaveClean' = (blittedLanes >= reqK),
    blittedLanes' = 0,
    lastRejectedRed' = false,
    hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, allocCount' = allocCount, reuseCount' = reuseCount,
    freeCount' = freeCount, peakBytes' = peakBytes, quotientMode' = quotientMode, lastFedWinner' = lastFedWinner, lastStagedTok' = lastStagedTok,
  }

  action step = any {
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      acquirePool(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      blitPrefixLanes(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      runWaveZero__mut(reqProg, reqK)
    },
    releasePool,
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      redRejectUnblittedWave(reqProg, reqK)
    },
    {
      nondet sxLen = oneOf(Set(1, 3, 5))
      nondet sxBranches = oneOf(Set(0, 1))
      nondet tjLen = oneOf(Set(1, 6, 10))
      nondet tjTier = oneOf(Set("miss", "lo4", "hi6"))
      nondet rawTok = oneOf(ALL_TOKS)
      federateWave(sxLen, sxBranches, tjLen, tjTier, rawTok)
    },
  }
}

module neg3_non_canonical_staging_leak {
  import banked_gdn_pool_and_safe_quotient_base.*

  action federateWave__mut(sxLen: int, sxBranches: int, tjLen: int, tjTier: str, rawTok: int): bool = {
    val w = arbitrateFed(sxLen, sxBranches, tjLen, tjTier)
    val staged = (if ((w == "none")) 0 else (if (quotientMode) minIdNorm(rawTok) else rawTok))
    all {
      ALL_TOKS.contains(rawTok),
      lastFedWinner' = "trace-jit",
      lastStagedTok' = rawTok,
      lastRejectedRed' = false,
      hasBank' = hasBank, ownerProgId' = ownerProgId, capK' = capK, activeBytes' = activeBytes, blittedLanes' = blittedLanes, allocCount' = allocCount,
      reuseCount' = reuseCount, freeCount' = freeCount, peakBytes' = peakBytes, waveZeroRuns' = waveZeroRuns, lastWaveProg' = lastWaveProg, lastWaveK' = lastWaveK,
      lastWaveClean' = lastWaveClean, quotientMode' = quotientMode,
    }
  }

  action step = any {
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      acquirePool(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      blitPrefixLanes(reqProg, reqK)
    },
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      runWaveZero(reqProg, reqK)
    },
    releasePool,
    {
      nondet reqProg = oneOf(Set(1, 2))
      nondet reqK = oneOf(Set(2, 4, 8))
      redRejectUnblittedWave(reqProg, reqK)
    },
    {
      nondet sxLen = oneOf(Set(1, 3, 5))
      nondet sxBranches = oneOf(Set(0, 1))
      nondet tjLen = oneOf(Set(1, 6, 10))
      nondet tjTier = oneOf(Set("miss", "lo4", "hi6"))
      nondet rawTok = oneOf(ALL_TOKS)
      federateWave__mut(sxLen, sxBranches, tjLen, tjTier, rawTok)
    },
  }
}
