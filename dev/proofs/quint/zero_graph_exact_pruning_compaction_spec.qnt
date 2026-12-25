// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State-Machine Specification + 8 Adversarial Mutants for:
//   1. Zero-Graph Pure-Scheme Blind Device/Tape (`blind-device-tape-actuator`)
//   2. Pillar 1: 128B-Coalesced Q6_K MSB-3 Cauchy-Schwarz + Coupled Gumbel-Max
//      Exact LM-Head Pruning (`exact-bitplane-gumbel-lmhead`)
//   3. Pillar 2: Mid-Layer Dead-Branch Compaction (`mid-layer-dead-branch-compaction`)
//   4. Pillars 3 & 4: Embedding-Free P-Core L2 RLS Propagator + SRFI-226 Overlap
//      (`l2-latent-micro-propagator`)

module zero_graph_exact_pruning_compaction_spec {
  pure val TAG_DEVICE = 0
  pure val TAG_WEIGHT = 268435456   // 0x10000000
  pure val TAG_DUMMY  = 268435455   // 0x0FFFFFFF
  pure val MAX_SURV   = 4
  pure val VOCAB_V    = 8
  pure val CORE_L2_B  = 33554432    // 32 MiB P-Core private L2

  pure def l2FootprintBytes(d: int, cap: int, eng: int): int =
    d * d * 16 + cap * d * 8 + cap * 8 + eng * 14

  pure def validBlindCmd(k: int): bool = k >= 0 and k <= 4

  // Exact branch-and-bound pruning step with fail-closed overflow fallback
  pure def prunedArgmaxMatchesExact(scores: int -> int, ubs: int -> int, seedTok: int, maxSurv: int): bool = {
    val gamma = scores.get(seedTok)
    val survs = 0.to(VOCAB_V - 1).filter(v => ubs.get(v) >= gamma)
    val effSet = if (survs.size() > maxSurv) 0.to(VOCAB_V - 1) else survs.union(Set(seedTok))
    val trueMax = 0.to(VOCAB_V - 1).fold(-1000000, (m, v) => if (scores.get(v) > m) scores.get(v) else m)
    val prnMax  = effSet.fold(-1000000, (m, v) => if (scores.get(v) > m) scores.get(v) else m)
    trueMax == prnMax
  }

  // Strictly increasing, root-preserving, prefix-closed (or contiguous if recurrent) survival validator
  pure def isContiguousPrefix(surv: List[int]): bool =
    surv.indices().forall(j => surv[j] == j)

  pure def isAdmissibleSurvival(parents: List[int], W: int, surv: List[int], hasRecurrent: bool): bool = {
    val m = surv.length()
    m >= 1 and m <= W and surv[0] == 0 and
    surv.indices().forall(j => surv[j] >= 0 and surv[j] < W and (j == 0 or surv[j] > surv[j - 1])) and
    (if (hasRecurrent)
       isContiguousPrefix(surv)
     else
       surv.indices().forall(j => j == 0 or surv.indices().exists(k => k < j and surv[k] == parents[surv[j]])))
  }

  var stepNum: int
  var zeroGraphOk: bool
  var pillar1Exact0Ulp: bool
  var pillar2Exact0Ulp: bool
  var rlsPdOk: bool
  var l2ResidentOk: bool
  var overlapWaveActive: bool
  var overlapDraftReady: bool
  var lastAccepted: int
  var lastBatchW: int

  action init = all {
    stepNum' = 0,
    zeroGraphOk' = true,
    pillar1Exact0Ulp' = true,
    pillar2Exact0Ulp' = true,
    rlsPdOk' = true,
    l2ResidentOk' = l2FootprintBytes(64, 2048, 65536) < CORE_L2_B,
    overlapWaveActive' = false,
    overlapDraftReady' = false,
    lastAccepted' = 1,
    lastBatchW' = 4,
  }

  // Action 1: Blind tape submission check (strictly 5 commands, disjoint handles)
  action stepBlindTape = {
    nondet cmd = oneOf(Set(0, 1, 2, 3, 4))
    nondet did = oneOf(Set(0, 1, 7, 1024))
    nondet wid = oneOf(Set(0, 1, 16, 256))
    all {
      stepNum' = stepNum + 1,
      zeroGraphOk' = (zeroGraphOk and validBlindCmd(cmd) and
                      ((TAG_DEVICE + did) != (TAG_WEIGHT + wid)) and
                      ((TAG_DEVICE + did) != TAG_DUMMY)),
      pillar1Exact0Ulp' = pillar1Exact0Ulp,
      pillar2Exact0Ulp' = pillar2Exact0Ulp,
      rlsPdOk' = rlsPdOk,
      l2ResidentOk' = l2ResidentOk,
      overlapWaveActive' = overlapWaveActive,
      overlapDraftReady' = overlapDraftReady,
      lastAccepted' = lastAccepted,
      lastBatchW' = lastBatchW,
    }
  }

  // Action 2: Pillar 1 exact Q6_K MSB-3 pruning step (with both tight & overflow cases!)
  action stepPillar1Prune = {
    nondet winTok = oneOf(0.to(VOCAB_V - 1))
    nondet seedTok = oneOf(0.to(VOCAB_V - 1))
    nondet errMargin = oneOf(Set(1, 5, 20, 60))
    val scores = 0.to(VOCAB_V - 1).mapBy(v => if (v == winTok) 50 else (v * 3 - 5))
    val ubs    = 0.to(VOCAB_V - 1).mapBy(v => scores.get(v) + errMargin)
    all {
      stepNum' = stepNum + 1,
      zeroGraphOk' = zeroGraphOk,
      pillar1Exact0Ulp' = (pillar1Exact0Ulp and prunedArgmaxMatchesExact(scores, ubs, seedTok, MAX_SURV)),
      pillar2Exact0Ulp' = pillar2Exact0Ulp,
      rlsPdOk' = rlsPdOk,
      l2ResidentOk' = l2ResidentOk,
      overlapWaveActive' = overlapWaveActive,
      overlapDraftReady' = overlapDraftReady,
      lastAccepted' = lastAccepted,
      lastBatchW' = lastBatchW,
    }
  }

  // Action 3: Pillar 2 mid-layer dead-branch compaction (non-contiguous tree for GQA/MoE, contiguous for GDN)
  action stepPillar2Compact = {
    nondet hasRec = oneOf(Set(true, false))
    // Tree W=6: 0 -> {1, 2}, 1 -> {3}, 2 -> {4}, 4 -> {5}
    val parents = [-1, 0, 0, 1, 2, 4]
    val surv = if (hasRec) [0, 1, 2, 3] else [0, 2, 4, 5]
    val ok = isAdmissibleSurvival(parents, 6, surv, hasRec)
    all {
      stepNum' = stepNum + 1,
      zeroGraphOk' = zeroGraphOk,
      pillar1Exact0Ulp' = pillar1Exact0Ulp,
      pillar2Exact0Ulp' = (pillar2Exact0Ulp and ok),
      rlsPdOk' = rlsPdOk,
      l2ResidentOk' = l2ResidentOk,
      overlapWaveActive' = true,
      overlapDraftReady' = false,
      lastAccepted' = lastAccepted,
      lastBatchW' = 6,
    }
  }

  // Action 4: Pillars 3 & 4 — P-Core L2 RLS update + SRFI-226 overlap completion
  action stepL2OverlapAndCommit = {
    nondet lam = oneOf(Set(950, 985, 1000))
    nondet quad = oneOf(Set(0, 12, 240, 1500))
    nondet acc = oneOf(Set(1, 2, 3, 4))
    all {
      stepNum' = stepNum + 1,
      zeroGraphOk' = zeroGraphOk,
      pillar1Exact0Ulp' = pillar1Exact0Ulp,
      pillar2Exact0Ulp' = pillar2Exact0Ulp,
      rlsPdOk' = (rlsPdOk and (lam + quad > 0)),
      l2ResidentOk' = (l2ResidentOk and (l2FootprintBytes(64, 2048, 65536) < CORE_L2_B)),
      overlapWaveActive' = false,
      overlapDraftReady' = true,
      lastAccepted' = acc,
      lastBatchW' = 4,
    }
  }

  action step = any {
    stepBlindTape,
    stepPillar1Prune,
    stepPillar2Compact,
    stepL2OverlapAndCommit,
  }

  // Core Safety Invariants
  val invZeroGraphBlind = zeroGraphOk
  val invPillar1Exact0Ulp = pillar1Exact0Ulp
  val invPillar2Exact0Ulp = pillar2Exact0Ulp
  val invRlsPdAndL2Resident = rlsPdOk and l2ResidentOk
  val invForwardProgress = lastAccepted >= 1 and lastAccepted <= lastBatchW

  val allInvariants =
    invZeroGraphBlind and invPillar1Exact0Ulp and invPillar2Exact0Ulp and
    invRlsPdAndL2Resident and invForwardProgress

  // -------------------------------------------------------------------------
  // 8 Adversarial Mutant Unit Tests (Fail-Closed Safety Verification)
  // -------------------------------------------------------------------------

  // Mutant 1: Unsound upper bound (under-estimates true argmax without overflow) MUST break exactness!
  run mutantUnsoundUpperBoundFailsTest = {
    val scores = 0.to(VOCAB_V - 1).mapBy(v => if (v == 5) 50 else 10)
    val badUb  = 0.to(VOCAB_V - 1).mapBy(v => if (v == 5) 5 else 12)
    assert(not(prunedArgmaxMatchesExact(scores, badUb, 0, VOCAB_V)))
  }

  // Mutant 2: Overflow without fallback would drop true winner; fail-closed fallback MUST preserve 0-ULP!
  run mutantOverflowFallbackExactTest = {
    val scores = 0.to(VOCAB_V - 1).mapBy(v => if (v == 7) 50 else 45)
    val ubs    = 0.to(VOCAB_V - 1).mapBy(v => scores.get(v) + 10)
    assert(prunedArgmaxMatchesExact(scores, ubs, 0, 2))
  }

  // Mutant 3: Non-contiguous survival on recurrent GDN model MUST be rejected fail-closed!
  run mutantRecurrentNonContiguousRejectedTest = {
    val parents = [-1, 0, 0, 1, 2, 4]
    assert(not(isAdmissibleSurvival(parents, 6, [0, 2, 4, 5], true)))
  }

  // Mutant 4: Non-prefix-closed subtree (orphan child whose parent was dropped) MUST be rejected!
  run mutantOrphanChildRejectedTest = {
    val parents = [-1, 0, 0, 1, 2, 4]
    assert(not(isAdmissibleSurvival(parents, 6, [0, 2, 5], false)))
  }

  // Mutant 5: Dropping root slot 0 MUST be rejected!
  run mutantDroppedRootRejectedTest = {
    val parents = [-1, 0, 0, 1, 2, 4]
    assert(not(isAdmissibleSurvival(parents, 6, [1, 3], false)))
  }

  // Mutant 6: Non-monotonic survival indices MUST be rejected!
  run mutantNonMonotonicRejectedTest = {
    val parents = [-1, 0, 0, 1, 2, 4]
    assert(not(isAdmissibleSurvival(parents, 6, [0, 4, 2], false)))
  }

  // Mutant 7: Legacy C graph opcode (e.g. kind = 5) MUST be rejected by blind command space!
  run mutantLegacyGraphOpcodeRejectedTest = {
    assert(not(validBlindCmd(5)))
  }

  // Mutant 8: Oversized L2 table (> 32 MiB) MUST fail L2 residency check!
  run mutantOversizedL2RejectedTest = {
    assert(not(l2FootprintBytes(64, 65536, 65536) < CORE_L2_B))
  }
}
