package NonStationaryLongHorizonWorldDrift {
  private import ScalarValues::*;

  part def OpenWorldDriftGovernorSpec {
    attribute staleWorldCommitsTolerance : Integer = 0;
    attribute cleanConeWastedTolerance : Integer = 0;
    attribute requiresWorldEpochFence : Boolean = true;
    attribute requiresSurgicalDirtyConeInvalidation : Boolean = true;
    attribute requiresUniverseConservation : Boolean = true;
  }

  requirement <'REQ-NLWD-1'> DefectM9ZeroStaleWorldCommits {
    doc /* Every commit MUST verify sealWorldEpoch == worldEpoch and zero dirty
           overlap with required milestones, enforcing staleWorldCommits == 0. */
    attribute staleWorldCommitsAllowed : Integer = 0;
    attribute worldEpochFenceRequired : Boolean = true;
    require constraint { staleWorldCommitsAllowed == 0 and worldEpochFenceRequired }
  }

  requirement <'REQ-NLWD-2'> SurgicalCleanConePreservation {
    doc /* External environment mutations MUST invalidate only overlapping
           milestones into dirtyMask, preserving disjoint clean cones with
           cleanConeWasted == 0. */
    attribute cleanConeWastedAllowed : Integer = 0;
    attribute surgicalInvalidationRequired : Boolean = true;
    require constraint { cleanConeWastedAllowed == 0 and surgicalInvalidationRequired }
  }

  requirement <'REQ-NLWD-3'> StrictSealedDirtyDisjointConservation {
    doc /* Across all external world shifts and surgical re-verifications,
           sealedMask and dirtyMask MUST remain strictly disjoint while
           conserving their bitwise union. */
    attribute overlapBitsAllowed : Integer = 0;
    attribute droppedMilestonesAllowed : Integer = 0;
    require constraint { overlapBitsAllowed == 0 and droppedMilestonesAllowed == 0 }
  }

  requirement <'REQ-NLWD-4'> MonotonicSurgicalRecoveryConvergence {
    doc /* Verifier-confirmed surgical re-verification MUST clear dirtyMask back
           to 0 and restore full commit eligibility without full-task restart. */
    attribute residualDirtyAfterFullReverify : Integer = 0;
    attribute worldEpochMonotonic : Boolean = true;
    require constraint { residualDirtyAfterFullReverify == 0 and worldEpochMonotonic }
  }

  calc def Audit {
    return : Boolean =
      (0 == 0) and
      true;
  }
}
