// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgSexprLateralMvccMconeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_sexpr_lateral_mvcc_mcone_base {
  pure val MAX_REFINEMENT_HOPS = 4

  var lateralWitnessMode: int
  var foreignSiblingsFolded: int
  var committedEpoch: int
  var activeBranch: int
  var liftedWitnesses: int
  var super32Pinned: int
  var whatIfZeroCopySkip: int
  var committedStoreDigest: int
  var plane0Digest: int
  var refinementDepth: int
  var lateralMissErr: int
  var retractedLeakErr: int
  var whatifPolluteErr: int
  var siblingBloatErr: int
  var antichainOrAuthErr: int

  action init = all {
    lateralWitnessMode' = 0,
    foreignSiblingsFolded' = 1,
    committedEpoch' = 1,
    activeBranch' = 0,
    liftedWitnesses' = 0,
    super32Pinned' = 0,
    whatIfZeroCopySkip' = 0,
    committedStoreDigest' = 101,
    plane0Digest' = 101,
    refinementDepth' = 0,
    lateralMissErr' = 0,
    retractedLeakErr' = 0,
    whatifPolluteErr' = 0,
    siblingBloatErr' = 0,
    antichainOrAuthErr' = 0,
  }

  action actSurgicalLateralSearchCommitted: bool = all {
    (lateralWitnessMode == 0),
    activeBranch' = 0,
    liftedWitnesses' = 1,
    super32Pinned' = 1,
    foreignSiblingsFolded' = 1,
    lateralWitnessMode' = lateralWitnessMode, committedEpoch' = committedEpoch, whatIfZeroCopySkip' = whatIfZeroCopySkip, committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth,
    lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action actSurgicalLateralSearchAfterRetract: bool = all {
    (lateralWitnessMode == 2),
    activeBranch' = 0,
    liftedWitnesses' = 0,
    super32Pinned' = 0,
    foreignSiblingsFolded' = 1,
    lateralWitnessMode' = lateralWitnessMode, committedEpoch' = committedEpoch, whatIfZeroCopySkip' = whatIfZeroCopySkip, committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth,
    lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action actWhatIfBranchRun: bool = all {
    (whatifPolluteErr == 0),
    activeBranch' = 2,
    whatIfZeroCopySkip' = 1,
    foreignSiblingsFolded' = 1,
    lateralWitnessMode' = lateralWitnessMode, committedEpoch' = committedEpoch, liftedWitnesses' = liftedWitnesses, super32Pinned' = super32Pinned, committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest,
    refinementDepth' = refinementDepth, lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action actRetractOrSupersedeWitness: bool = all {
    (lateralWitnessMode < 2),
    (committedEpoch < 8),
    lateralWitnessMode' = 2,
    committedEpoch' = (committedEpoch + 1),
    liftedWitnesses' = 0,
    super32Pinned' = 0,
    foreignSiblingsFolded' = foreignSiblingsFolded, activeBranch' = activeBranch, whatIfZeroCopySkip' = whatIfZeroCopySkip, committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth,
    lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action actAdaptiveMconeRefine: bool = all {
    (refinementDepth < MAX_REFINEMENT_HOPS),
    refinementDepth' = (refinementDepth + 1),
    foreignSiblingsFolded' = 1,
    lateralWitnessMode' = lateralWitnessMode, committedEpoch' = committedEpoch, activeBranch' = activeBranch, liftedWitnesses' = liftedWitnesses, super32Pinned' = super32Pinned, whatIfZeroCopySkip' = whatIfZeroCopySkip,
    committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr,
    antichainOrAuthErr' = antichainOrAuthErr,
  }

  action actCommitFreshEpoch: bool = all {
    (committedEpoch < 8),
    activeBranch' = 0,
    lateralWitnessMode' = 0,
    committedEpoch' = (committedEpoch + 1),
    committedStoreDigest' = (committedStoreDigest + 7),
    plane0Digest' = (plane0Digest + 7),
    liftedWitnesses' = 0,
    super32Pinned' = 0,
    whatIfZeroCopySkip' = 0,
    refinementDepth' = 0,
    foreignSiblingsFolded' = 1,
    lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action baseStep = any {
    actSurgicalLateralSearchCommitted,
    actSurgicalLateralSearchAfterRetract,
    actWhatIfBranchRun,
    actRetractOrSupersedeWitness,
    actAdaptiveMconeRefine,
    actCommitFreshEpoch,
  }

  val invForeignSiblingsStayFolded = ((foreignSiblingsFolded == 1) and (siblingBloatErr == 0))
  val invZeroLateralWitnessMiss = (lateralMissErr == 0)
  val invZeroRetractedZombieLeak = (retractedLeakErr == 0)
  val invWhatIfZeroCommittedPollution = ((committedStoreDigest == plane0Digest) and (whatifPolluteErr == 0))
  val invMconeAntichainAndBoundedRefinement = ((refinementDepth <= MAX_REFINEMENT_HOPS) and (antichainOrAuthErr == 0))

  val invAll = all {
    invForeignSiblingsStayFolded,
    invZeroLateralWitnessMiss,
    invZeroRetractedZombieLeak,
    invWhatIfZeroCommittedPollution,
    invMconeAntichainAndBoundedRefinement,
  }
}

module ics_org_sexpr_lateral_mvcc_mcone_spec {
  import ics_org_sexpr_lateral_mvcc_mcone_base.*
  export ics_org_sexpr_lateral_mvcc_mcone_base.*

  action step = baseStep

  run orgSexprLateralMvccMconeLifecycleRun =
    init
      .then(actSurgicalLateralSearchCommitted)
      .expect(and {
    (liftedWitnesses == 1),
    (super32Pinned == 1),
    (foreignSiblingsFolded == 1),
    invAll
  })
      .then(actWhatIfBranchRun)
      .expect(and {
    (activeBranch == 2),
    (whatIfZeroCopySkip == 1),
    (committedStoreDigest == plane0Digest),
    invAll
  })
      .then(actAdaptiveMconeRefine)
      .expect(and {
    (refinementDepth == 1),
    (foreignSiblingsFolded == 1),
    invAll
  })
      .then(actRetractOrSupersedeWitness)
      .expect(and {
    (lateralWitnessMode == 2),
    (committedEpoch == 2),
    (liftedWitnesses == 0),
    invAll
  })
      .then(actSurgicalLateralSearchAfterRetract)
      .expect(and {
    (liftedWitnesses == 0),
    (retractedLeakErr == 0),
    invAll
  })
}

module neg1_naive_fold_drop_or_sibling_bloat {
  import ics_org_sexpr_lateral_mvcc_mcone_base.*

  action buggyNaiveFoldDropsLateralOrUnfoldsSiblings: bool = all {
    (lateralMissErr == 0),
    foreignSiblingsFolded' = 0,
    lateralMissErr' = (lateralMissErr + 1),
    siblingBloatErr' = (siblingBloatErr + 1),
    lateralWitnessMode' = lateralWitnessMode, committedEpoch' = committedEpoch, activeBranch' = activeBranch, liftedWitnesses' = liftedWitnesses, super32Pinned' = super32Pinned, whatIfZeroCopySkip' = whatIfZeroCopySkip,
    committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth, retractedLeakErr' = retractedLeakErr, whatifPolluteErr' = whatifPolluteErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action step = any {
    baseStep,
    buggyNaiveFoldDropsLateralOrUnfoldsSiblings,
  }
}

module neg2_retracted_zombie_lateral_leak {
  import ics_org_sexpr_lateral_mvcc_mcone_base.*

  action buggyLateralJumpResurrectsRetractedZombie: bool = all {
    (retractedLeakErr == 0),
    liftedWitnesses' = 1,
    retractedLeakErr' = (retractedLeakErr + 1),
    lateralWitnessMode' = lateralWitnessMode, foreignSiblingsFolded' = foreignSiblingsFolded, committedEpoch' = committedEpoch, activeBranch' = activeBranch, super32Pinned' = super32Pinned, whatIfZeroCopySkip' = whatIfZeroCopySkip,
    committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth, lateralMissErr' = lateralMissErr, whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr,
    antichainOrAuthErr' = antichainOrAuthErr,
  }

  action step = any {
    baseStep,
    buggyLateralJumpResurrectsRetractedZombie,
  }
}

module neg3_whatif_pollutes_committed_or_plane0 {
  import ics_org_sexpr_lateral_mvcc_mcone_base.*

  action buggyWhatIfWritesBackToPlane0: bool = all {
    (whatifPolluteErr == 0),
    activeBranch' = 2,
    plane0Digest' = (plane0Digest + 99),
    whatifPolluteErr' = (whatifPolluteErr + 1),
    lateralWitnessMode' = lateralWitnessMode, foreignSiblingsFolded' = foreignSiblingsFolded, committedEpoch' = committedEpoch, liftedWitnesses' = liftedWitnesses, super32Pinned' = super32Pinned, whatIfZeroCopySkip' = whatIfZeroCopySkip,
    committedStoreDigest' = committedStoreDigest, refinementDepth' = refinementDepth, lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr, siblingBloatErr' = siblingBloatErr, antichainOrAuthErr' = antichainOrAuthErr,
  }

  action step = any {
    baseStep,
    buggyWhatIfWritesBackToPlane0,
  }
}

module neg4_mcone_intrawave_cycle_or_auth_override {
  import ics_org_sexpr_lateral_mvcc_mcone_base.*

  action buggyMconeAdmitsCyclicOrLowAuthOverride: bool = all {
    (antichainOrAuthErr == 0),
    antichainOrAuthErr' = (antichainOrAuthErr + 1),
    lateralWitnessMode' = lateralWitnessMode, foreignSiblingsFolded' = foreignSiblingsFolded, committedEpoch' = committedEpoch, activeBranch' = activeBranch, liftedWitnesses' = liftedWitnesses, super32Pinned' = super32Pinned,
    whatIfZeroCopySkip' = whatIfZeroCopySkip, committedStoreDigest' = committedStoreDigest, plane0Digest' = plane0Digest, refinementDepth' = refinementDepth, lateralMissErr' = lateralMissErr, retractedLeakErr' = retractedLeakErr,
    whatifPolluteErr' = whatifPolluteErr, siblingBloatErr' = siblingBloatErr,
  }

  action step = any {
    baseStep,
    buggyMconeAdmitsCyclicOrLowAuthOverride,
  }
}
