// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PrewarmEgraphAutoLockSpec.lean`.
// Homomorphic `BoundedQuintProjection` (`LeanPoo.Proof.Protocol` + `LeanPoo.Quint`)
// for Live-Silicon Prewarm In-Process E-Graph Top-3 PSO Auto-Locking.

module prewarm_egraph_autolock_base {
  pure val COMPUTE_UNITS = 19
  pure val MAX_RESIDENT_TGS = 95
  pure val MAX_REGS = 56
  pure val MAX_SRAM = 32768
  pure val MAX_K = 3
  pure val BUDGET_MS = 3000

  var weightDigest: int
  var initWeightDigest: int
  var progPos: int
  var initProgPos: int
  var rewriterInstalled: bool
  var locked: bool
  var lockedKRes: int
  var lockedUs: int
  var lockedZeroUlp: bool
  var baseUs: int
  var testedCount: int
  var elapsedMs: int
  var prewarmActive: bool

  pure def hwAdmissible(kRes: int, regs: int, sram: int): bool =
    and {
    (kRes > 0),
    ((kRes * COMPUTE_UNITS) <= MAX_RESIDENT_TGS),
    (regs <= MAX_REGS),
    (sram <= MAX_SRAM)
  }

  action init = all {
    weightDigest' = 987654321,
    initWeightDigest' = 987654321,
    progPos' = 42,
    initProgPos' = 42,
    rewriterInstalled' = false,
    locked' = false,
    lockedKRes' = 0,
    lockedUs' = 0,
    lockedZeroUlp' = true,
    baseUs' = 1600,
    testedCount' = 0,
    elapsedMs' = 0,
    prewarmActive' = false,
  }

  action beginPrewarm: bool = all {
    not(prewarmActive),
    prewarmActive' = true,
    testedCount' = 0,
    elapsedMs' = 0,
    locked' = false,
    lockedKRes' = 0,
    lockedUs' = 0,
    lockedZeroUlp' = true,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, rewriterInstalled' = rewriterInstalled, baseUs' = baseUs,
  }

  action probeCandidate(kRes: int, regs: int, sram: int, zeroUlp: bool, candUs: int, probeMs: int): bool = all {
    prewarmActive,
    (testedCount < MAX_K),
    (probeMs > 0),
    ((elapsedMs + probeMs) <= BUDGET_MS),
    val admit = and {
    hwAdmissible(kRes, regs, sram),
    zeroUlp,
    (candUs > 0),
    (candUs < baseUs)
  }
    val better = and {
    admit,
    or {
    not(locked),
    (candUs < lockedUs)
  }
  }
    all {
      testedCount' = (testedCount + 1),
      elapsedMs' = (elapsedMs + probeMs),
      locked' = (if (better) true else locked),
      lockedKRes' = (if (better) kRes else lockedKRes),
      lockedUs' = (if (better) candUs else lockedUs),
      lockedZeroUlp' = (if (better) zeroUlp else lockedZeroUlp),
      rewriterInstalled' = (if (better) true else rewriterInstalled),
      weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
    },
  }

  action finishPrewarm: bool = all {
    prewarmActive,
    prewarmActive' = false,
    rewriterInstalled' = locked,
    progPos' = initProgPos,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, initProgPos' = initProgPos, locked' = locked, lockedKRes' = lockedKRes, lockedUs' = lockedUs,
    lockedZeroUlp' = lockedZeroUlp, baseUs' = baseUs, testedCount' = testedCount, elapsedMs' = elapsedMs,
  }

  action hardwareInvalidate: bool = all {
    not(prewarmActive),
    locked' = false,
    lockedKRes' = 0,
    lockedUs' = 0,
    lockedZeroUlp' = true,
    rewriterInstalled' = false,
    testedCount' = 0,
    elapsedMs' = 0,
    prewarmActive' = false,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs,
  }

  action baseStep = any {
    beginPrewarm,
    finishPrewarm,
    hardwareInvalidate,
    probeCandidate(2, 44, 16384, true, 1380, 420),
    probeCandidate(3, 44, 16384, true, 1210, 410),
    probeCandidate(4, 44, 16384, true, 1290, 400),
    probeCandidate(3, 44, 16384, false, 900, 350),
    probeCandidate(3, 44, 16384, true, 1950, 350),
    probeCandidate(8, 44, 16384, true, 1050, 350),
    probeCandidate(3, 64, 16384, true, 1050, 350),
  }

  val invZeroWeightMutation = (weightDigest == initWeightDigest)
  val invProgPosPreserved = (progPos == initProgPos)
  val invBoundedBudgetAndK = and {
    (testedCount <= MAX_K),
    (elapsedMs <= BUDGET_MS)
  }
  val invLockedStrictZeroUlpAndFaster = or {
    not(locked),
    and {
    lockedZeroUlp,
    (lockedKRes > 0),
    ((lockedKRes * COMPUTE_UNITS) <= MAX_RESIDENT_TGS),
    (lockedUs > 0),
    (lockedUs < baseUs)
  }
  }
  val invNoLeakedRewriterOnFailClose = or {
    prewarmActive,
    (rewriterInstalled == locked)
  }

  val invAll = all {
    invZeroWeightMutation,
    invProgPosPreserved,
    invBoundedBudgetAndK,
    invLockedStrictZeroUlpAndFaster,
    invNoLeakedRewriterOnFailClose,
  }
}

module prewarm_egraph_autolock {
  import prewarm_egraph_autolock_base.*
  export prewarm_egraph_autolock_base.*

  action step = baseStep
}

module neg_prewarm_admits_one_ulp {
  import prewarm_egraph_autolock_base.*

  action probeCandidate__mut(kRes: int, regs: int, sram: int, zeroUlp: bool, candUs: int, probeMs: int): bool = all {
    prewarmActive,
    (testedCount < MAX_K),
    (probeMs > 0),
    ((elapsedMs + probeMs) <= BUDGET_MS),
    val admit = and {
    hwAdmissible(kRes, regs, sram),
    (candUs > 0),
    (candUs < baseUs)
  }
    val better = and {
    admit,
    or {
    not(locked),
    (candUs < lockedUs)
  }
  }
    all {
      testedCount' = (testedCount + 1),
      elapsedMs' = (elapsedMs + probeMs),
      locked' = (if (better) true else locked),
      lockedKRes' = (if (better) kRes else lockedKRes),
      lockedUs' = (if (better) candUs else lockedUs),
      lockedZeroUlp' = (if (better) zeroUlp else lockedZeroUlp),
      rewriterInstalled' = (if (better) true else rewriterInstalled),
      weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
    },
  }

  action step = any {
    beginPrewarm,
    finishPrewarm,
    hardwareInvalidate,
    probeCandidate__mut(2, 44, 16384, true, 1380, 420),
    probeCandidate__mut(3, 44, 16384, true, 1210, 410),
    probeCandidate__mut(4, 44, 16384, true, 1290, 400),
    probeCandidate__mut(3, 44, 16384, false, 900, 350),
    probeCandidate__mut(3, 44, 16384, true, 1950, 350),
    probeCandidate__mut(8, 44, 16384, true, 1050, 350),
    probeCandidate__mut(3, 64, 16384, true, 1050, 350),
  }
}

module neg_prewarm_admits_slower {
  import prewarm_egraph_autolock_base.*

  action probeCandidate__mut(kRes: int, regs: int, sram: int, zeroUlp: bool, candUs: int, probeMs: int): bool = all {
    prewarmActive,
    (testedCount < MAX_K),
    (probeMs > 0),
    ((elapsedMs + probeMs) <= BUDGET_MS),
    val admit = and {
    hwAdmissible(kRes, regs, sram),
    zeroUlp,
    (candUs > 0)
  }
    val better = and {
    admit,
    or {
    not(locked),
    (candUs < lockedUs)
  }
  }
    all {
      testedCount' = (testedCount + 1),
      elapsedMs' = (elapsedMs + probeMs),
      locked' = (if (better) true else locked),
      lockedKRes' = (if (better) kRes else lockedKRes),
      lockedUs' = (if (better) candUs else lockedUs),
      lockedZeroUlp' = (if (better) zeroUlp else lockedZeroUlp),
      rewriterInstalled' = (if (better) true else rewriterInstalled),
      weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
    },
  }

  action step = any {
    beginPrewarm,
    finishPrewarm,
    hardwareInvalidate,
    probeCandidate__mut(2, 44, 16384, true, 1380, 420),
    probeCandidate__mut(3, 44, 16384, true, 1210, 410),
    probeCandidate__mut(4, 44, 16384, true, 1290, 400),
    probeCandidate__mut(3, 44, 16384, false, 900, 350),
    probeCandidate__mut(3, 44, 16384, true, 1950, 350),
    probeCandidate__mut(8, 44, 16384, true, 1050, 350),
    probeCandidate__mut(3, 64, 16384, true, 1050, 350),
  }
}

module neg_prewarm_admits_occupancy_overflow {
  import prewarm_egraph_autolock_base.*

  action probeCandidate__mut(kRes: int, regs: int, sram: int, zeroUlp: bool, candUs: int, probeMs: int): bool = all {
    prewarmActive,
    (testedCount < MAX_K),
    (probeMs > 0),
    ((elapsedMs + probeMs) <= BUDGET_MS),
    val admit = and {
    zeroUlp,
    (candUs > 0),
    (candUs < baseUs)
  }
    val better = and {
    admit,
    or {
    not(locked),
    (candUs < lockedUs)
  }
  }
    all {
      testedCount' = (testedCount + 1),
      elapsedMs' = (elapsedMs + probeMs),
      locked' = (if (better) true else locked),
      lockedKRes' = (if (better) kRes else lockedKRes),
      lockedUs' = (if (better) candUs else lockedUs),
      lockedZeroUlp' = (if (better) zeroUlp else lockedZeroUlp),
      rewriterInstalled' = (if (better) true else rewriterInstalled),
      weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
    },
  }

  action step = any {
    beginPrewarm,
    finishPrewarm,
    hardwareInvalidate,
    probeCandidate__mut(2, 44, 16384, true, 1380, 420),
    probeCandidate__mut(3, 44, 16384, true, 1210, 410),
    probeCandidate__mut(4, 44, 16384, true, 1290, 400),
    probeCandidate__mut(3, 44, 16384, false, 900, 350),
    probeCandidate__mut(3, 44, 16384, true, 1950, 350),
    probeCandidate__mut(8, 44, 16384, true, 1050, 350),
    probeCandidate__mut(3, 64, 16384, true, 1050, 350),
  }
}

module neg_prewarm_leaks_prog_pos {
  import prewarm_egraph_autolock_base.*

  action finishPrewarm__mut: bool = all {
    prewarmActive,
    prewarmActive' = false,
    rewriterInstalled' = locked,
    progPos' = (initProgPos + 1),
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, initProgPos' = initProgPos, locked' = locked, lockedKRes' = lockedKRes, lockedUs' = lockedUs,
    lockedZeroUlp' = lockedZeroUlp, baseUs' = baseUs, testedCount' = testedCount, elapsedMs' = elapsedMs,
  }

  action step = any {
    beginPrewarm,
    finishPrewarm__mut,
    hardwareInvalidate,
    probeCandidate(2, 44, 16384, true, 1380, 420),
    probeCandidate(3, 44, 16384, true, 1210, 410),
    probeCandidate(4, 44, 16384, true, 1290, 400),
    probeCandidate(3, 44, 16384, false, 900, 350),
    probeCandidate(3, 44, 16384, true, 1950, 350),
    probeCandidate(8, 44, 16384, true, 1050, 350),
    probeCandidate(3, 64, 16384, true, 1050, 350),
  }
}
