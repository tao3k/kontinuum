// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for Live HTTP Governance Convergence (Stage 1):
//   - Pillar S1: Isolated Pure B=1 GPU Latency (t1-ms-ewma non-pollution)
//   - Pillar S2: Hardware-Aligned Monotone Stepped tau(B) Buckets
//   - Pillar S3: Two-Stage Shannon Pre-Draft Gate (prefetch-preserving + canary-live)
//   - Pillar S4: Single Certificate Authority (tri-parity across think/answer/finalize)
//   - Pillar S5: 1-Wave Full-Vocab Overflow Fast-Lockout for ExactBitplaneLmHeadPruner

module live_governance_sunk_cost_tri_parity_and_tau_step_spec {
  pure val H_GATE_MBITS = 2400
  pure val CANARY_INT   = 4
  pure val VOCAB_SIZE   = 262144

  pure def clampRank(r: int): int = if (r >= 2) 2 else if (r <= 0) 0 else r
  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def hwTauBucket(B: int): int =
    if (B <= 1) 0
    else if (B == 2) 2
    else if (B <= 4) 4
    else if (B <= 8) 8
    else 16

  pure def monoQuad(t2: int, t4: int, t8: int, t16: int): (int, int, int, int) = {
    val e16 = max2(1000, t16)
    val e8  = min2(e16, max2(1000, t8))
    val e4  = min2(e8,  max2(1000, t4))
    val e2  = min2(e4,  max2(1000, t2))
    (e2, e4, e8, e16)
  }

  pure def steppedTau(B: int, t2: int, t4: int, t8: int, t16: int): int = {
    val q = monoQuad(t2, t4, t8, t16)
    val bk = hwTauBucket(B)
    if (bk == 0) 1000
    else if (bk == 2) q._1
    else if (bk == 4) q._2
    else if (bk == 8) q._3
    else q._4
  }

  pure def preDraftAdmissible(pfHit: bool, hValid: bool, hMbits: int, skips: int): bool =
    pfHit or (not(hValid)) or (skips >= CANARY_INT) or (hMbits <= H_GATE_MBITS)

  pure def fullVocabOvf(ovf: bool, surv: int): bool =
    ovf or (surv >= VOCAB_SIZE)

  var t1EwmaUs: int
  var tauB2: int
  var tauB4: int
  var tauB8: int
  var tauB16: int
  var preDraftSkips: int
  var prefetchHit: bool
  var callerFloor: int
  var bridgeEff: int
  var cs32Rank: int
  var holoRank: int
  var slabRank: int
  var prunerState: int
  var prunerRoiOk: bool
  var prunerOvfProbes: int
  var lastTauObsB: int
  var lastTauObsBucket: int
  var lastIsolatedB1Us: int
  var lastPreDraftBlocked: bool

  action init = all {
    t1EwmaUs' = 23100,
    tauB2' = 1500,
    tauB4' = 1980,
    tauB8' = 2460,
    tauB16' = 2900,
    preDraftSkips' = 0,
    prefetchHit' = false,
    callerFloor' = 0,
    bridgeEff' = 0,
    cs32Rank' = 0,
    holoRank' = 0,
    slabRank' = 0,
    prunerState' = 0,
    prunerRoiOk' = false,
    prunerOvfProbes' = 0,
    lastTauObsB' = 2,
    lastTauObsBucket' = 2,
    lastIsolatedB1Us' = 23100,
    lastPreDraftBlocked' = false,
  }

  // Action 1: Pure B=1 or eblk wave observes ONLY isolated GPU B=1 latency (immune to draftWaitUs)
  action stepB1Wave = {
    nondet gpuB1 = oneOf(Set(22000, 23100, 24500))
    nondet draftWait = oneOf(Set(0, 4500, 14000))
    val isoUs = max2(1000, (draftWait + gpuB1) - draftWait)
    all {
      t1EwmaUs' = (t1EwmaUs * 3 + isoUs) / 4,
      lastIsolatedB1Us' = isoUs,
      prefetchHit' = false,
      tauB2' = tauB2, tauB4' = tauB4, tauB8' = tauB8, tauB16' = tauB16,
      preDraftSkips' = preDraftSkips,
      callerFloor' = callerFloor, bridgeEff' = bridgeEff,
      cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
      prunerState' = prunerState, prunerRoiOk' = prunerRoiOk, prunerOvfProbes' = prunerOvfProbes,
      lastTauObsB' = lastTauObsB, lastTauObsBucket' = lastTauObsBucket,
      lastPreDraftBlocked' = false,
    }
  }

  // Action 2: Speculative verify wave updates exact hardware tau bucket (never off-by-one)
  action stepSpecTauObserve = {
    nondet B = oneOf(Set(2, 3, 4, 5, 6, 8, 9, 12))
    val trueRatio =
      if (B == 2) 1510
      else if (B <= 4) 1980
      else if (B <= 8) 2460
      else 2900
    val bk = hwTauBucket(B)
    val n2  = if (bk == 2)  (tauB2 * 3 + trueRatio) / 4 else tauB2
    val n4  = if (bk == 4)  (tauB4 * 3 + trueRatio) / 4 else tauB4
    val n8  = if (bk == 8)  (tauB8 * 3 + trueRatio) / 4 else tauB8
    val n16 = if (bk == 16) (tauB16 * 3 + trueRatio) / 4 else tauB16
    val q = monoQuad(n2, n4, n8, n16)
    all {
      tauB2' = q._1, tauB4' = q._2, tauB8' = q._3, tauB16' = q._4,
      lastTauObsB' = B,
      lastTauObsBucket' = bk,
      prefetchHit' = true,
      preDraftSkips' = 0,
      t1EwmaUs' = t1EwmaUs,
      callerFloor' = callerFloor, bridgeEff' = bridgeEff,
      cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
      prunerState' = prunerState, prunerRoiOk' = prunerRoiOk, prunerOvfProbes' = prunerOvfProbes,
      lastIsolatedB1Us' = lastIsolatedB1Us,
      lastPreDraftBlocked' = false,
    }
  }

  // Action 3: Two-stage pre-draft gate decision (preserves prefetchHit, skips unprefetched high-H, canary-live)
  action stepPreDraftGate = {
    nondet hValid = oneOf(Set(true, false))
    nondet hMbits = oneOf(Set(800, 1800, 2400, 2900, 4200))
    val adm = preDraftAdmissible(prefetchHit, hValid, hMbits, preDraftSkips)
    all {
      preDraftSkips' = if (adm) 0 else preDraftSkips + 1,
      lastPreDraftBlocked' = not(adm),
      prefetchHit' = if (adm) false else prefetchHit,
      t1EwmaUs' = t1EwmaUs,
      tauB2' = tauB2, tauB4' = tauB4, tauB8' = tauB8, tauB16' = tauB16,
      callerFloor' = callerFloor, bridgeEff' = bridgeEff,
      cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
      prunerState' = prunerState, prunerRoiOk' = prunerRoiOk, prunerOvfProbes' = prunerOvfProbes,
      lastTauObsB' = lastTauObsB, lastTauObsBucket' = lastTauObsBucket,
      lastIsolatedB1Us' = lastIsolatedB1Us,
    }
  }

  // Action 4: Single-authority certificate transition (think close / margin snap / turn finalize)
  action stepCertPhaseSync = {
    nondet reqRank = oneOf(Set(0, 1, 2))
    val eff = max2(clampRank(callerFloor), clampRank(reqRank))
    all {
      bridgeEff' = eff,
      cs32Rank' = eff,
      holoRank' = eff,
      slabRank' = eff,
      callerFloor' = callerFloor,
      t1EwmaUs' = t1EwmaUs,
      tauB2' = tauB2, tauB4' = tauB4, tauB8' = tauB8, tauB16' = tauB16,
      preDraftSkips' = preDraftSkips,
      prefetchHit' = prefetchHit,
      prunerState' = prunerState, prunerRoiOk' = prunerRoiOk, prunerOvfProbes' = prunerOvfProbes,
      lastTauObsB' = lastTauObsB, lastTauObsBucket' = lastTauObsBucket,
      lastIsolatedB1Us' = lastIsolatedB1Us,
      lastPreDraftBlocked' = false,
    }
  }

  // Action 5: Pruner warm-probe with 1-wave full-vocab overflow fast lockout
  action stepPrunerProbe = {
    nondet ovf = oneOf(Set(true, false))
    nondet surv = oneOf(Set(64, 512, 262144))
    nondet prnUs = oneOf(Set(21000, 27190))
    val isFullOvf = fullVocabOvf(ovf, surv)
    all {
      prunerState' =
        if (prunerState == 0) 1
        else if (prunerState == 1) (if (isFullOvf) 3 else 2)
        else if (prunerState == 2) 3
        else 3,
      prunerRoiOk' =
        if (prunerState == 0) false
        else if (prunerState == 1) false
        else if (prunerState == 2) (not(isFullOvf) and prnUs * 100 <= 23100 * 98)
        else prunerRoiOk,
      prunerOvfProbes' =
        if ((prunerState == 1 or prunerState == 2) and isFullOvf) prunerOvfProbes + 1
        else prunerOvfProbes,
      t1EwmaUs' = t1EwmaUs,
      tauB2' = tauB2, tauB4' = tauB4, tauB8' = tauB8, tauB16' = tauB16,
      preDraftSkips' = preDraftSkips,
      prefetchHit' = prefetchHit,
      callerFloor' = callerFloor, bridgeEff' = bridgeEff,
      cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
      lastTauObsB' = lastTauObsB, lastTauObsBucket' = lastTauObsBucket,
      lastIsolatedB1Us' = lastIsolatedB1Us,
      lastPreDraftBlocked' = false,
    }
  }

  action step = any {
    stepB1Wave,
    stepSpecTauObserve,
    stepPreDraftGate,
    stepCertPhaseSync,
    stepPrunerProbe,
  }

  // Invariants across all 5 Stage 1 pillars
  val invIsolatedB1 = t1EwmaUs >= 21000 and t1EwmaUs <= 26000 and lastIsolatedB1Us <= 25000
  val invTauBucketExact =
    lastTauObsBucket == hwTauBucket(lastTauObsB) and
    tauB2 <= 1600 and tauB4 <= 2050
  val invSteppedTauMonotone =
    1000 <= tauB2 and tauB2 <= tauB4 and tauB4 <= tauB8 and tauB8 <= tauB16 and
    steppedTau(6, tauB2, tauB4, tauB8, tauB16) == tauB8
  val invPreDraftBounded =
    preDraftSkips <= CANARY_INT and
    (not(prefetchHit and lastPreDraftBlocked))
  val invTriParity =
    cs32Rank == bridgeEff and holoRank == bridgeEff and slabRank == bridgeEff and
    bridgeEff >= callerFloor
  val invPrunerFastLockout =
    prunerOvfProbes <= 1 and
    (prunerOvfProbes == 0 or (prunerState == 3 and not(prunerRoiOk)))

  val invAll =
    invIsolatedB1 and
    invTauBucketExact and
    invSteppedTauMonotone and
    invPreDraftBounded and
    invTriParity and
    invPrunerFastLockout
}
