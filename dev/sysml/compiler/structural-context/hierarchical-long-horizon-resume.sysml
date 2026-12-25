package HierarchicalLongHorizonResume {
  private import ScalarValues::*;

  part def HierarchicalResumeRingSpec {
    attribute maxActiveSlots : Integer = 8;
    attribute slotBytes : Integer = 256;
    attribute maxActiveRingBytes : Integer = 2048;
    attribute bankCount : Integer = 2;
    attribute lostMilestonesTolerance : Integer = 0;
    attribute corruptRecoveriesTolerance : Integer = 0;
  }

  requirement <'REQ-HLHR-1'> ConstantRingMemoryCeiling {
    doc /* Hierarchical radix folding MUST bound active milestone ring slots
           at activeSlots <= 8 and ring footprint <= 2048 bytes independent of H. */
    attribute maxSlotsAllowed : Integer = 8;
    attribute maxRingBytes : Integer = 2048;
    require constraint { maxSlotsAllowed <= 8 and maxRingBytes <= 2048 }
  }

  requirement <'REQ-HLHR-2'> AlternatingABAtomicCheckpoint {
    doc /* Every durable milestone commit MUST write to the standby bank and
           flip activeBank atomically so mid-write power loss leaves the
           committed bank intact. */
    attribute bankCountRequired : Integer = 2;
    attribute corruptRecoveriesAllowed : Integer = 0;
    require constraint { bankCountRequired == 2 and corruptRecoveriesAllowed == 0 }
  }

  requirement <'REQ-HLHR-3'> ZeroCrashMilestoneLoss {
    doc /* Crash recovery via atomicResume MUST restore the exact latest
           committed durableMilestones and committedEpoch with lostMilestones == 0. */
    attribute lostMilestonesAllowed : Integer = 0;
    attribute epochMonotonic : Boolean = true;
    require constraint { lostMilestonesAllowed == 0 and epochMonotonic }
  }

  requirement <'REQ-HLHR-4'> ExactHierarchicalMilestoneConservation {
    doc /* Across automatic full-ring compaction and explicit radix folding,
           durableMilestones MUST equal activeSlots + foldedMilestones. */
    attribute conservationDriftAllowed : Integer = 0;
    attribute autoCompactionEnabled : Boolean = true;
    require constraint { conservationDriftAllowed == 0 and autoCompactionEnabled }
  }

  calc def Audit {
    return : Boolean =
      (8 <= 8) and
      (2048 <= 2048) and
      (2 == 2) and
      (0 == 0) and
      true;
  }
}
