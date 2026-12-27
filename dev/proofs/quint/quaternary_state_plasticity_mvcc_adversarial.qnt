// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Falsification Suite (8/8 Mutants Killed) for RFC-0008 (01.08):
// Quaternary Right-Affine State Manifold & Transactional ACID Test-Time Plasticity.

module quaternary_state_plasticity_mvcc_adversarial {
  import quaternary_state_plasticity_mvcc_spec.* from "./quaternary_state_plasticity_mvcc_spec"

  // Mutant 1: In-place mutation of shared multi-tenant backbone weight slab
  action faultMutateSharedBackboneWeight: bool = all {
    baseWeightCorrupted' = true,
    baseWeightEpoch' = baseWeightEpoch + 1,
    fastSummaryEpoch' = fastSummaryEpoch, convMhcSeamClean' = convMhcSeamClean,
    emuuAnchorCount' = emuuAnchorCount, uncommittedDeltaQ' = uncommittedDeltaQ,
    uncommittedNormSq' = uncommittedNormSq, g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = certMask,
  }

  // Mutant 2: Omitting 3-token Short-Conv1D + mHC seam restitch on surgical splice
  action faultUnrestitchedConv1dMhcSeam: bool = all {
    convMhcSeamClean' = false,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    emuuAnchorCount' = emuuAnchorCount, uncommittedDeltaQ' = uncommittedDeltaQ,
    uncommittedNormSq' = uncommittedNormSq, g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 3: Non-chronological excision when G2 read G1's uncommitted TTT delta
  action faultCoupledPlasticityExcision: bool = all {
    (g1MutatedPlasticity and g2ReadsUncommittedPlasticity),
    lastExcisionCoupledViolation' = true,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = uncommittedDeltaQ, uncommittedNormSq' = uncommittedNormSq,
    g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 4: Bypassing spectral trust-region projection across multi-turn TTT updates
  action faultBypassSpectralTrustRegion: bool = all {
    uncommittedDeltaQ' = 32,
    uncommittedNormSq' = 1024,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, emuuAnchorCount' = emuuAnchorCount,
    g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 5: Committing TTT delta into SkillCartridge when ASCENT is inconsistent
  action faultCommitUnverifiedAscentPlasticity: bool = all {
    committedCartridgeCount' = committedCartridgeCount + 1,
    lastCommitAscentOk' = false,
    lastCommitRiskMnats' = 80,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = uncommittedDeltaQ, uncommittedNormSq' = uncommittedNormSq,
    g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 6: Committing TTT delta when 60-bit conformal risk exceeds 105 mnats
  action faultCommitHighRiskPlasticity: bool = all {
    committedCartridgeCount' = committedCartridgeCount + 1,
    lastCommitAscentOk' = true,
    lastCommitRiskMnats' = 145,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = uncommittedDeltaQ, uncommittedNormSq' = uncommittedNormSq,
    g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 7: Undischarged `.lowRankPlasticity` pending obligation bit (`0x7 != 0xF`)
  action faultUndischargedClosePendingBit: bool = all {
    certMask' = 7,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, emuuAnchorCount' = emuuAnchorCount,
    uncommittedDeltaQ' = uncommittedDeltaQ, uncommittedNormSq' = uncommittedNormSq,
    g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    baseWeightCorrupted' = baseWeightCorrupted,
  }

  // Mutant 8: Negative holographic anchor underflow on malformed surgical rollback
  action faultEmuuAnchorUnderflow: bool = all {
    emuuAnchorCount' = -1,
    baseWeightEpoch' = baseWeightEpoch, fastSummaryEpoch' = fastSummaryEpoch,
    convMhcSeamClean' = convMhcSeamClean, uncommittedDeltaQ' = uncommittedDeltaQ,
    uncommittedNormSq' = uncommittedNormSq, g1MutatedPlasticity' = g1MutatedPlasticity,
    g2ReadsUncommittedPlasticity' = g2ReadsUncommittedPlasticity,
    g2EmuuConeDisjoint' = g2EmuuConeDisjoint,
    lastExcisionCoupledViolation' = lastExcisionCoupledViolation,
    committedCartridgeCount' = committedCartridgeCount,
    lastCommitAscentOk' = lastCommitAscentOk, lastCommitRiskMnats' = lastCommitRiskMnats,
    certMask' = certMask, baseWeightCorrupted' = baseWeightCorrupted,
  }

  run quaternaryCleanSurgeryAndCommitTest =
    init
      .then(exploreSubgoalsWithTrustProjection(12, false, true))
      .then(surgicalExciseSubgoalG1)
      .then(exploreSubgoalsWithTrustProjection(18, false, true))
      .then(exploreSubgoalsWithTrustProjection(18, false, true))
      .then(quiescentCommitSkillCartridge(true, 92))
      .then(exploreSubgoalsWithTrustProjection(-10, true, false))
      .then(abortContinuationPlasticityO1)
      .expect(and {
        invAll,
        (committedCartridgeCount == 1),
        (uncommittedDeltaQ == 0),
        (certMask == FULL_CERT_MASK)
      })

  run faultMutateSharedBackboneWeightRefutedTest =
    init.then(faultMutateSharedBackboneWeight).expect(not(invAll))

  run faultUnrestitchedConv1dMhcSeamRefutedTest =
    init.then(faultUnrestitchedConv1dMhcSeam).expect(not(invAll))

  run faultCoupledPlasticityExcisionRefutedTest =
    init
      .then(exploreSubgoalsWithTrustProjection(12, true, true))
      .then(faultCoupledPlasticityExcision)
      .expect(not(invAll))

  run faultBypassSpectralTrustRegionRefutedTest =
    init.then(faultBypassSpectralTrustRegion).expect(not(invAll))

  run faultCommitUnverifiedAscentPlasticityRefutedTest =
    init.then(faultCommitUnverifiedAscentPlasticity).expect(not(invAll))

  run faultCommitHighRiskPlasticityRefutedTest =
    init.then(faultCommitHighRiskPlasticity).expect(not(invAll))

  run faultUndischargedClosePendingBitRefutedTest =
    init.then(faultUndischargedClosePendingBit).expect(not(invAll))

  run faultEmuuAnchorUnderflowRefutedTest =
    init.then(faultEmuuAnchorUnderflow).expect(not(invAll))
}
