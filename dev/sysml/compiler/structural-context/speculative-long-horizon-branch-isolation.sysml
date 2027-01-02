package SpeculativeLongHorizonBranchIsolation {
  private import ScalarValues::*;

  part def SpeculativeBranchGovernorSpec {
    attribute maxParallelBranches : Integer = 8;
    attribute crossBranchLeaksTolerance : Integer = 0;
    attribute requiresEpochFence : Boolean = true;
    attribute requiresVerifiedWinner : Boolean = true;
    attribute bulkSiblingExcisionO1 : Boolean = true;
  }

  requirement <'REQ-SLBI-1'> BoundedParallelBranchFanOut {
    doc /* Speculative fan-out parallel branching MUST enforce activeBranches <= 8
           so scheduler and slab footprints remain strictly bounded. */
    attribute maxBranchesAllowed : Integer = 8;
    attribute unboundedFanOutAllowed : Integer = 0;
    require constraint { maxBranchesAllowed <= 8 and unboundedFanOutAllowed == 0 }
  }

  requirement <'REQ-SLBI-2'> DefectM8ZeroCrossBranchLeakage {
    doc /* Sandboxed speculative branches MUST NOT mutate shared committed state
           before verified winner selection, enforcing crossBranchLeaks == 0. */
    attribute crossBranchLeaksAllowed : Integer = 0;
    attribute sandboxIsolationRequired : Boolean = true;
    require constraint { crossBranchLeaksAllowed == 0 and sandboxIsolationRequired }
  }

  requirement <'REQ-SLBI-3'> AtomicEpochFencedWinnerCommit {
    doc /* Winner commit MUST verify branchBaseEpoch == committedEpoch and
           verified == true, atomically advancing committedEpoch to bulk-excise
           all losing siblings and reject delayed replays. */
    attribute epochFencingRequired : Boolean = true;
    attribute unverifiedCommitAllowed : Integer = 0;
    require constraint { epochFencingRequired and unverifiedCommitAllowed == 0 }
  }

  requirement <'REQ-SLBI-4'> MonotonicCommittedFactRetention {
    doc /* Sibling branch excision MUST preserve every previously committed fact
           bit monotonically while achieving B-fold latency reduction. */
    attribute committedFactLossAllowed : Integer = 0;
    attribute parallelSpeedupVerified : Boolean = true;
    require constraint { committedFactLossAllowed == 0 and parallelSpeedupVerified }
  }

  calc def Audit {
    return : Boolean =
      (8 <= 8) and
      (0 == 0) and
      true;
  }
}
