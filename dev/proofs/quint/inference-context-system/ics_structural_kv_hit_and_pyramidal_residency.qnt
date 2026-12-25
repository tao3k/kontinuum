// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStructuralKvPyramidalSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_structural_kv_pyramidal_base {
  pure val BUDGET_TIER1_BYTES = 1073741824
  pure val SWA_CONST_BYTES = 104857600
  pure val PAGE_BYTES = 131072
  pure val MAX_HOT_PAGES = 5120
  pure val FOLD_THRESH = 20
  pure val PROMOTE_THRESH = 70
  pure val KL_BUDGET_MILLI = 50
  pure val REGIONS = Set(1, 2, 3, 4)

  var activeAnchorHash: int
  var logicalContextToks: int
  var hotPages: int
  var warmPages: int
  var coldPackPages: int
  var regionTier: int -> str
  var regionAnchor: int -> int
  var regionOrthogonal: int -> bool
  var regionOrigPos: int -> int
  var regionLogicalPos: int -> int
  var verifyTrack: str
  var prefixHitToks: int
  var structuralHitToks: int
  var lastHitMode: str
  var lastRejectedRed: bool
  var agentLeakCount: int

  pure def dirAffine(q: int, lo: int, hi: int): int =
    (if ((q >= 0)) (q * hi) else (q * lo))

  pure def maxInt(a: int, b: int): int =
    (if ((a >= b)) a else b)

  pure def minInt(a: int, b: int): int =
    (if ((a <= b)) a else b)

  action init = all {
    activeAnchorHash' = 1001,
    logicalContextToks' = 500000,
    hotPages' = 1024,
    warmPages' = 2048,
    coldPackPages' = 8192,
    regionTier' = Map(1 -> "tier1", 2 -> "tier2", 3 -> "tier3", 4 -> "tier3"),
    regionAnchor' = Map(1 -> 1001, 2 -> 1001, 3 -> 1001, 4 -> 9999),
    regionOrthogonal' = Map(1 -> true, 2 -> true, 3 -> false, 4 -> true),
    regionOrigPos' = Map(1 -> 4096, 2 -> 50000, 3 -> 150000, 4 -> 250000),
    regionLogicalPos' = Map(1 -> 4096, 2 -> 50000, 3 -> 150000, 4 -> 250000),
    verifyTrack' = "strict-zero-ulp",
    prefixHitToks' = 4096,
    structuralHitToks' = 4096,
    lastHitMode' = "c4-prefix",
    lastRejectedRed' = false,
    agentLeakCount' = 0,
  }

  val pyramidIdxBytes: int = ((logicalContextToks + 31) / 32) * 2048
  val tier1TotalBytes: int = SWA_CONST_BYTES + hotPages * PAGE_BYTES + pyramidIdxBytes

  action mountContextScale(newLen: int): bool = all {
    ((newLen >= 500000) and (newLen <= 3000000)),
    logicalContextToks' = newLen,
    coldPackPages' = (coldPackPages + 1024),
    lastRejectedRed' = false,
    activeAnchorHash' = activeAnchorHash, hotPages' = hotPages, warmPages' = warmPages, regionTier' = regionTier, regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal,
    regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks, structuralHitToks' = structuralHitToks, lastHitMode' = lastHitMode,
    agentLeakCount' = agentLeakCount,
  }

  action hitOrthogonalDeltaRope(rid: int, newPos: int, tokGain: int): bool = all {
    REGIONS.contains(rid),
    (newPos >= 4096),
    (tokGain > 0),
    (regionAnchor.get(rid) == activeAnchorHash),
    regionOrthogonal.get(rid),
    ((hotPages + 16) <= MAX_HOT_PAGES),
    regionLogicalPos' = regionLogicalPos.set(rid, newPos),
    regionTier' = regionTier.set(rid, "tier1"),
    hotPages' = (if ((regionTier.get(rid) == "tier1")) hotPages else (hotPages + 16)),
    structuralHitToks' = (structuralHitToks + tokGain),
    lastHitMode' = "orthogonal-delta-rope",
    lastRejectedRed' = false,
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, warmPages' = warmPages, coldPackPages' = coldPackPages, regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal,
    regionOrigPos' = regionOrigPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks, agentLeakCount' = agentLeakCount,
  }

  action hitOptInCausalSplice(rid: int, newPos: int, tokGain: int, klMilli: int): bool = all {
    REGIONS.contains(rid),
    (verifyTrack == "measure-conserving-splice"),
    (regionAnchor.get(rid) == activeAnchorHash),
    not(regionOrthogonal.get(rid)),
    (klMilli <= KL_BUDGET_MILLI),
    (tokGain > 0),
    ((hotPages + 16) <= MAX_HOT_PAGES),
    regionLogicalPos' = regionLogicalPos.set(rid, newPos),
    regionTier' = regionTier.set(rid, "tier1"),
    hotPages' = (if ((regionTier.get(rid) == "tier1")) hotPages else (hotPages + 16)),
    structuralHitToks' = (structuralHitToks + tokGain),
    lastHitMode' = "opt-in-causal-splice",
    lastRejectedRed' = false,
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, warmPages' = warmPages, coldPackPages' = coldPackPages, regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal,
    regionOrigPos' = regionOrigPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks, agentLeakCount' = agentLeakCount,
  }

  action hitCausalDiffSplice(preservedToks: int): bool = all {
    (preservedToks > 0),
    structuralHitToks' = (structuralHitToks + preservedToks),
    lastHitMode' = "causal-diff-splice",
    lastRejectedRed' = false,
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, hotPages' = hotPages, warmPages' = warmPages, coldPackPages' = coldPackPages, regionTier' = regionTier,
    regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks,
    agentLeakCount' = agentLeakCount,
  }

  action decodeResonanceFeedback(rid: int, heatScore: int): bool = all {
    REGIONS.contains(rid),
    ((heatScore >= 0) and (heatScore <= 100)),
    val curTier = regionTier.get(rid)
    val nextTier = (if (((heatScore >= PROMOTE_THRESH) and ((hotPages + 16) <= MAX_HOT_PAGES))) "tier1" else (if ((heatScore <= FOLD_THRESH)) "tier3" else curTier))
    val deltaHot = (if (((curTier != "tier1") and (nextTier == "tier1"))) 16 else (if ((((curTier == "tier1") and (nextTier == "tier3")) and (hotPages >= 16))) -16 else 0))
    all {
      regionTier' = regionTier.set(rid, nextTier),
      hotPages' = (hotPages + deltaHot),
      coldPackPages' = (if (((nextTier == "tier3") and (curTier != "tier3"))) (coldPackPages + 16) else coldPackPages),
      lastRejectedRed' = false,
      activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, warmPages' = warmPages, regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos,
      regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks, structuralHitToks' = structuralHitToks, lastHitMode' = lastHitMode, agentLeakCount' = agentLeakCount,
    },
  }

  action switchTrack(nextTrack: str): bool = all {
    ((nextTrack == "strict-zero-ulp") or (nextTrack == "measure-conserving-splice")),
    verifyTrack' = nextTrack,
    lastRejectedRed' = false,
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, hotPages' = hotPages, warmPages' = warmPages, coldPackPages' = coldPackPages, regionTier' = regionTier,
    regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, prefixHitToks' = prefixHitToks, structuralHitToks' = structuralHitToks,
    lastHitMode' = lastHitMode, agentLeakCount' = agentLeakCount,
  }

  action redRejectInvalidRelocation(rid: int): bool = all {
    REGIONS.contains(rid),
    val badAnchor = (regionAnchor.get(rid) != activeAnchorHash)
    val badStrict = ((verifyTrack == "strict-zero-ulp") and not(regionOrthogonal.get(rid)))
    all {
      lastRejectedRed' = (if ((badAnchor or badStrict)) true else lastRejectedRed),
      activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, hotPages' = hotPages, warmPages' = warmPages, coldPackPages' = coldPackPages, regionTier' = regionTier,
      regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks,
      structuralHitToks' = structuralHitToks, lastHitMode' = lastHitMode, agentLeakCount' = agentLeakCount,
    },
  }

  action baseStep = any {
    {
      nondet newLen = oneOf(Set(500000, 2000000, 3000000))
      mountContextScale(newLen)
    },
    {
      nondet rid = oneOf(REGIONS)
      nondet newPos = oneOf(Set(8192, 220000, 1500000))
      hitOrthogonalDeltaRope(rid, newPos, 50000)
    },
    {
      nondet rid = oneOf(REGIONS)
      nondet newPos = oneOf(Set(8192, 220000, 1500000))
      nondet klMilli = oneOf(Set(10, 40, 90))
      hitOptInCausalSplice(rid, newPos, 50000, klMilli)
    },
    hitCausalDiffSplice(490000),
    {
      nondet rid = oneOf(REGIONS)
      nondet heatScore = oneOf(Set(5, 45, 85))
      decodeResonanceFeedback(rid, heatScore)
    },
    {
      nondet nextTrack = oneOf(Set("strict-zero-ulp", "measure-conserving-splice"))
      switchTrack(nextTrack)
    },
    {
      nondet rid = oneOf(REGIONS)
      redRejectInvalidRelocation(rid)
    },
  }

  val invTier1Bounded = (((hotPages >= 0) and (hotPages <= MAX_HOT_PAGES)) and (tier1TotalBytes <= BUDGET_TIER1_BYTES))
  val invPyramidalEnvelopeExact = Set(-4, 4).forall(q => ((dirAffine(q, -10, 10) >= dirAffine(q, 2, 10)) and (dirAffine(q, -10, 10) >= dirAffine(q, -10, -2))))
  val invStructuralDominatesPrefix = (structuralHitToks >= prefixHitToks)
  val invStrictHysteresis = (PROMOTE_THRESH > FOLD_THRESH)
  val invZeroAgentLeak = (agentLeakCount == 0)

  val invAll = all {
    invTier1Bounded,
    invPyramidalEnvelopeExact,
    invStructuralDominatesPrefix,
    invStrictHysteresis,
    invZeroAgentLeak,
  }
}

module ics_structural_kv_hit_and_pyramidal_residency {
  import ics_structural_kv_pyramidal_base.*
  export ics_structural_kv_pyramidal_base.*

  action step = baseStep

  run orthogonalDeltaRopeZeroPrefixHitTest =
    init
      .then(hitOrthogonalDeltaRope(2, 220000, 200000))
      .expect(and {
    (lastHitMode == "orthogonal-delta-rope"),
    (regionLogicalPos.get(2) == 220000),
    (structuralHitToks == 204096),
    (structuralHitToks > prefixHitToks),
    invAll
  })

  run scaleToThreeMillionBoundedTier1Test =
    init
      .then(mountContextScale(2000000))
      .then(mountContextScale(3000000))
      .then(hitCausalDiffSplice(2990000))
      .expect(and {
    (logicalContextToks == 3000000),
    (tier1TotalBytes <= BUDGET_TIER1_BYTES),
    invAll
  })

  run resonanceDeadbandZeroThrashTest =
    init
      .then(decodeResonanceFeedback(2, 45))
      .expect(((regionTier.get(2) == "tier2") and invAll))
      .then(decodeResonanceFeedback(2, 85))
      .expect(((regionTier.get(2) == "tier1") and invAll))
      .then(decodeResonanceFeedback(2, 5))
      .expect(((regionTier.get(2) == "tier3") and invAll))

  run redNegIcs1MeanEnvelopeFalsifiedTest =
    init
      .expect((((4 * ((10 + -10) / 2)) < (4 * 10)) and invPyramidalEnvelopeExact))

  run redNegIcs2NonOrthogonalStrictRejectedTest =
    init
      .then(redRejectInvalidRelocation(3))
      .expect(and {
    lastRejectedRed,
    (structuralHitToks == prefixHitToks),
    invAll
  })

  run redNegIcs3AnchorMismatchRejectedTest =
    init
      .then(redRejectInvalidRelocation(4))
      .expect(and {
    lastRejectedRed,
    (structuralHitToks == prefixHitToks),
    invAll
  })

  run redNegIcs4NaiveFlat500kOverflowsTest =
    init
      .expect(((((30 * 500000) * 4096) > BUDGET_TIER1_BYTES) and (tier1TotalBytes <= BUDGET_TIER1_BYTES)))

  run optInMeasureConservingSpliceBoundedKlTest =
    init
      .then(switchTrack("measure-conserving-splice"))
      .then(hitOptInCausalSplice(3, 180000, 120000, 35))
      .expect(and {
    (lastHitMode == "opt-in-causal-splice"),
    (structuralHitToks == 124096),
    invAll
  })
}

module neg1_naive_flat_tier1_overflow {
  import ics_structural_kv_pyramidal_base.*

  action buggyNaiveFlatMount: bool = all {
    hotPages' = (MAX_HOT_PAGES + 256),
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, warmPages' = warmPages, coldPackPages' = coldPackPages, regionTier' = regionTier, regionAnchor' = regionAnchor,
    regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks, structuralHitToks' = structuralHitToks,
    lastHitMode' = lastHitMode, lastRejectedRed' = lastRejectedRed, agentLeakCount' = agentLeakCount,
  }

  action step = any {
    baseStep,
    buggyNaiveFlatMount,
  }
}

module neg2_agent_boundary_leak {
  import ics_structural_kv_pyramidal_base.*

  action buggyAgentInternalLeak: bool = all {
    agentLeakCount' = (agentLeakCount + 1),
    activeAnchorHash' = activeAnchorHash, logicalContextToks' = logicalContextToks, hotPages' = hotPages, warmPages' = warmPages, coldPackPages' = coldPackPages, regionTier' = regionTier,
    regionAnchor' = regionAnchor, regionOrthogonal' = regionOrthogonal, regionOrigPos' = regionOrigPos, regionLogicalPos' = regionLogicalPos, verifyTrack' = verifyTrack, prefixHitToks' = prefixHitToks,
    structuralHitToks' = structuralHitToks, lastHitMode' = lastHitMode, lastRejectedRed' = lastRejectedRed,
  }

  action step = any {
    baseStep,
    buggyAgentInternalLeak,
  }
}
