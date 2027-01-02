// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for REQ-EMMU-62..63:
//   Epistemic Shared-Only Bypass (K_eff = 0), Protected-Spine-Immune Wave-Local
//   Hot-Set ExFold-2 Consolidation & Entropy-Adaptive OOPP-2 Survival Controller.

module epistemic_mmu_epistemic_bypass_exfold {
  val N_EXPERTS = 256
  val COLD_MAX = 2
  val MIN_HOT = 8
  val MAX_FANIN = 4
  val HARD_FLOOR_BPS = 1500

  var bypassTauBps: int
  var tauFoldBps: int
  var waveSurprisalBps: int
  var survivalBps: int
  var rawUniqueExperts: int
  var foldedUniqueExperts: int
  var protBypassViolations: int
  var protFoldViolations: int
  var maxObservedFanin: int
  var selfCycleViolations: int

  pure def clampSurvival(surp: int, minS: int, maxS: int): int = {
    val lo = if (minS < HARD_FLOOR_BPS) HARD_FLOOR_BPS else if (minS > 10000) 10000 else minS
    val hi = if (maxS > 10000) 10000 else if (maxS < lo) lo else maxS
    val oct = if (surp >= 10000) 8 else if (surp >= 8750) 7 else if (surp >= 7500) 6
              else if (surp >= 6250) 5 else if (surp >= 5000) 4 else if (surp >= 3750) 3
              else if (surp >= 2500) 2 else if (surp >= 1250) 1 else 0
    lo + ((hi - lo) * oct) / 8
  }

  action init = all {
    bypassTauBps' = 0,
    tauFoldBps' = 0,
    waveSurprisalBps' = 5000,
    survivalBps' = clampSurvival(5000, 2500, 10000),
    rawUniqueExperts' = 200,
    foldedUniqueExperts' = 200,
    protBypassViolations' = 0,
    protFoldViolations' = 0,
    maxObservedFanin' = 0,
    selfCycleViolations' = 0,
  }

  action stepConfigureAuditZeroUlp = all {
    bypassTauBps' = 0,
    tauFoldBps' = 0,
    waveSurprisalBps' = 9500,
    survivalBps' = clampSurvival(9500, 2500, 10000),
    rawUniqueExperts' = rawUniqueExperts,
    foldedUniqueExperts' = rawUniqueExperts,
    protBypassViolations' = protBypassViolations,
    protFoldViolations' = protFoldViolations,
    maxObservedFanin' = 0,
    selfCycleViolations' = selfCycleViolations,
  }

  action stepEpistemicBypassWave = {
    nondet surp = oneOf(Set(500, 1500, 3500, 6500, 9000))
    nondet btau = oneOf(Set(0, 1500, 3000))
    nondet isProt = oneOf(Set(true, false))
    val kEff = if (isProt) 2 else if (btau > 0 and surp < btau) 0 else 2
    val badProt = if (isProt and kEff == 0) 1 else 0
    val nextRaw = if (kEff == 0 and rawUniqueExperts > 64) rawUniqueExperts - 4 else rawUniqueExperts
    all {
      bypassTauBps' = btau,
      tauFoldBps' = tauFoldBps,
      waveSurprisalBps' = surp,
      survivalBps' = clampSurvival(surp, 2500, 10000),
      rawUniqueExperts' = nextRaw,
      foldedUniqueExperts' = if (foldedUniqueExperts > nextRaw) nextRaw else foldedUniqueExperts,
      protBypassViolations' = protBypassViolations + badProt,
      protFoldViolations' = protFoldViolations,
      maxObservedFanin' = maxObservedFanin,
      selfCycleViolations' = selfCycleViolations,
    }
  }

  action stepHotTailExfold = {
    nondet src = oneOf(Set(1, 5, 17, 42))
    nondet dst = oneOf(Set(1, 5, 100, 200))
    nondet srcCnt = oneOf(Set(1, 2, 5))
    nondet srcProt = oneOf(Set(0, 1))
    nondet dstCnt = oneOf(Set(2, 8, 24))
    nondet loss = oneOf(Set(200, 800, 2000))
    nondet tfold = oneOf(Set(0, 1000, 1500))
    nondet fanUsed = oneOf(Set(0, 1, 3, 4))
    val admitted = (src != dst) and (tfold > 0) and (loss < tfold) and
                   (srcProt == 0) and (srcCnt > 0) and (srcCnt <= COLD_MAX) and
                   (dstCnt >= MIN_HOT) and (fanUsed < MAX_FANIN)
    val nextFolded = if (admitted and foldedUniqueExperts > 32) foldedUniqueExperts - 1 else foldedUniqueExperts
    val nextFan = if (admitted and fanUsed + 1 > maxObservedFanin) fanUsed + 1 else maxObservedFanin
    all {
      bypassTauBps' = bypassTauBps,
      tauFoldBps' = tfold,
      waveSurprisalBps' = waveSurprisalBps,
      survivalBps' = survivalBps,
      rawUniqueExperts' = rawUniqueExperts,
      foldedUniqueExperts' = nextFolded,
      protBypassViolations' = protBypassViolations,
      protFoldViolations' = protFoldViolations + (if (admitted and srcProt > 0) 1 else 0),
      maxObservedFanin' = nextFan,
      selfCycleViolations' = selfCycleViolations + (if (admitted and src == dst) 1 else 0),
    }
  }

  action step = any {
    stepConfigureAuditZeroUlp,
    stepEpistemicBypassWave,
    stepHotTailExfold,
  }

  val inv = and {
    protBypassViolations == 0,
    protFoldViolations == 0,
    selfCycleViolations == 0,
    maxObservedFanin <= MAX_FANIN,
    foldedUniqueExperts <= rawUniqueExperts,
    rawUniqueExperts <= N_EXPERTS,
    survivalBps >= HARD_FLOOR_BPS,
    survivalBps <= 10000,
    (tauFoldBps == 0) implies (maxObservedFanin <= MAX_FANIN),
  }
}
