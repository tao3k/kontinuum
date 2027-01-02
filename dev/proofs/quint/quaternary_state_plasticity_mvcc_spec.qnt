// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// RFC-0008 (01.08): Quint Bounded State-Machine Specification for the
// Quaternary Right-Affine State Manifold `Sigma_c^(4)` & Transactional ACID
// Test-Time Plasticity (`GDN/KDA` x `Short-Conv1D+mHC` x `EMUU` x `DeltaTheta^TTT`).

module quaternary_state_plasticity_mvcc_spec {
  pure val TAU_CERT_MNATS: int = 105
  pure val TRUST_RADIUS_SQ: int = 625
  pure val FULL_CERT_MASK: int = 15

  var baseWeightEpoch: int
  var fastSummaryEpoch: int
  var convMhcSeamClean: bool
  var emuuAnchorCount: int
  var uncommittedDeltaQ: int
  var uncommittedNormSq: int
  var g1MutatedPlasticity: bool
  var g2ReadsUncommittedPlasticity: bool
  var g2EmuuConeDisjoint: bool
  var lastExcisionCoupledViolation: bool
  var committedCartridgeCount: int
  var lastCommitAscentOk: bool
  var lastCommitRiskMnats: int
  var certMask: int
  var baseWeightCorrupted: bool

  val invAll: bool = and {
    (baseWeightEpoch == 1),
    not(baseWeightCorrupted),
    convMhcSeamClean,
    not(lastExcisionCoupledViolation),
    (uncommittedNormSq <= TRUST_RADIUS_SQ),
    (uncommittedDeltaQ >= -25 and uncommittedDeltaQ <= 25),
    (committedCartridgeCount == 0 or (lastCommitAscentOk and lastCommitRiskMnats <= TAU_CERT_MNATS)),
    (certMask == FULL_CERT_MASK),
    (emuuAnchorCount >= 0)
  }

  action init: bool = all {
    baseWeightEpoch' = 1,
    fastSummaryEpoch' = 0,
    convMhcSeamClean' = true,
    emuuAnchorCount' = 8,
    uncommittedDeltaQ' = 0,
    uncommittedNormSq' = 0,
    g1MutatedPlasticity' = false,
    g2ReadsUncommittedPlasticity' = false,
    g2EmuuConeDisjoint' = true,
    lastExcisionCoupledViolation' = false,
    committedCartridgeCount' = 0,
    lastCommitAscentOk' = true,
    lastCommitRiskMnats' = 0,
    certMask' = FULL_CERT_MASK,
    baseWeightCorrupted' = false,
  }

  action exploreSubgoalsWithTrustProjection(stepQ: int, g2Reads: bool, coneDisjoint: bool): bool = {
    val rawCand = uncommittedDeltaQ + stepQ
    val projQ = if (rawCand > 25) 25 else if (rawCand < -25) -25 else rawCand
    val nsq = projQ * projQ
    all {
      baseWeightEpoch' = baseWeightEpoch,
      fastSummaryEpoch' = fastSummaryEpoch + 2,
      convMhcSeamClean' = true,
      emuuAnchorCount' = emuuAnchorCount + 2,
      uncommittedDeltaQ' = projQ,
      uncommittedNormSq' = nsq,
      g1MutatedPlasticity' = (stepQ != 0),
      g2ReadsUncommittedPlasticity' = g2Reads,
      g2EmuuConeDisjoint' = coneDisjoint,
      lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
      committedCartridgeCount' = committedCartridgeCount,
      lastCommitAscentOk' = lastCommitAscentOk,
      lastCommitRiskMnats' = lastCommitRiskMnats,
      certMask' = FULL_CERT_MASK,
      baseWeightCorrupted' = baseWeightCorrupted,
    }
  }

  action surgicalExciseSubgoalG1: bool = {
    val admissible = g2EmuuConeDisjoint and not(g1MutatedPlasticity and g2ReadsUncommittedPlasticity)
    all {
      admissible,
      baseWeightEpoch' = baseWeightEpoch,
      fastSummaryEpoch' = if (fastSummaryEpoch > 0) fastSummaryEpoch - 1 else 0,
      convMhcSeamClean' = true,
      emuuAnchorCount' = if (emuuAnchorCount > 0) emuuAnchorCount - 1 else 0,
      uncommittedDeltaQ' = if (g1MutatedPlasticity) 0 else uncommittedDeltaQ,
      uncommittedNormSq' = if (g1MutatedPlasticity) 0 else uncommittedNormSq,
      g1MutatedPlasticity' = false,
      g2ReadsUncommittedPlasticity' = false,
      g2EmuuConeDisjoint' = true,
      lastExcisionCoupledViolation' = false,
      committedCartridgeCount' = committedCartridgeCount,
      lastCommitAscentOk' = lastCommitAscentOk,
      lastCommitRiskMnats' = lastCommitRiskMnats,
      certMask' = FULL_CERT_MASK,
      baseWeightCorrupted' = baseWeightCorrupted,
    }
  }

  action abortContinuationPlasticityO1: bool = all {
    baseWeightEpoch' = baseWeightEpoch,
    fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = true,
    emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = 0,
    uncommittedNormSq' = 0,
    g1MutatedPlasticity' = false,
    g2ReadsUncommittedPlasticity' = false,
    g2EmuuConeDisjoint' = true,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk,
    lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = FULL_CERT_MASK,
    baseWeightCorrupted' = baseWeightCorrupted,
  }

  action quiescentCommitSkillCartridge(ascentOk: bool, riskMnats: int): bool = all {
    ascentOk,
    (riskMnats <= TAU_CERT_MNATS),
    (uncommittedNormSq <= TRUST_RADIUS_SQ),
    baseWeightEpoch' = baseWeightEpoch,
    fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean,
    emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = 0,
    uncommittedNormSq' = 0,
    g1MutatedPlasticity' = false,
    g2ReadsUncommittedPlasticity' = false,
    g2EmuuConeDisjoint' = true,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount + 1,
    lastCommitAscentOk' = ascentOk,
    lastCommitRiskMnats' = riskMnats,
    certMask' = FULL_CERT_MASK,
    baseWeightCorrupted' = baseWeightCorrupted,
  }

  action step: bool = {
    nondet dq = oneOf(Set(-12, -6, 0, 6, 12, 18))
    nondet g2r = oneOf(Set(false, true))
    nondet disj = oneOf(Set(false, true))
    nondet aok = oneOf(Set(false, true))
    nondet rsk = oneOf(Set(35, 95, 105, 160))
    any {
      exploreSubgoalsWithTrustProjection(dq, g2r, disj),
      surgicalExciseSubgoalG1,
      abortContinuationPlasticityO1,
      quiescentCommitSkillCartridge(aok, rsk),
    }
  }
}
