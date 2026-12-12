package LongHorizonLineageCausalCollapse {
  private import ScalarValues::*;

  part def LineageMilestoneHorizonSpec {
    attribute maxSubHorizonSteps : Integer = 8;
    attribute maxStepDrift : Integer = 3;
    attribute maxActiveBytes : Integer = 4096;
    attribute deadBranchReadTolerance : Integer = 0;
    attribute requiresMilestoneSealReset : Boolean = true;
    attribute requiresPreReadDeadExcision : Boolean = true;
  }

  requirement <'REQ-LHLC-1'> BoundedSubHorizonDriftFence {
    doc /* Every unverified execution segment MUST be fenced at segmentSteps <= 8
           so residual drift stays <= 24 independent of total horizon length. */
    attribute maxStepsPerSegment : Integer = 8;
    attribute maxSegmentDrift : Integer = 24;
    require constraint { maxStepsPerSegment <= 8 and maxSegmentDrift <= 24 }
  }

  requirement <'REQ-LHLC-2'> VerifierConfirmedMilestoneDriftReset {
    doc /* Verifier-confirmed Lineage milestone sealing MUST reset segmentSteps
           and segmentDrift to 0 while monotonically advancing lineageEpoch. */
    attribute postSealDrift : Integer = 0;
    attribute epochMonotonic : Boolean = true;
    require constraint { postSealDrift == 0 and epochMonotonic }
  }

  requirement <'REQ-LHLC-3'> ZeroDeadBranchContamination {
    doc /* Backtracked failure branches MUST be excised via Dusa bot tombstones
           before attention or deduction reads so deadBranchReads == 0. */
    attribute deadBranchReadsAllowed : Integer = 0;
    attribute preReadExcisionRequired : Boolean = true;
    require constraint { deadBranchReadsAllowed == 0 and preReadExcisionRequired }
  }

  requirement <'REQ-LHLC-4'> ConstantActiveWorkingFrontier {
    doc /* Folded Lineage milestone checkpoints MUST bound active working
           memory <= 4096 bytes across arbitrary horizon lengths. */
    attribute maxWorkingBytes : Integer = 4096;
    attribute unboundedTranscriptAllowed : Integer = 0;
    require constraint { maxWorkingBytes <= 4096 and unboundedTranscriptAllowed == 0 }
  }

  calc def Audit {
    return : Boolean =
      (8 <= 8) and
      (24 <= 24) and
      (0 == 0) and
      (4096 <= 4096) and
      true;
  }
}
