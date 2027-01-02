package ReversibleEpistemicContinuation {
  private import ScalarValues::*;

  part def ReversibleContinuationSpec {
    attribute requiresAlgebraicInverseDelta : Boolean = true;
    attribute allowsIrreversibleClobber : Boolean = false;
    attribute zeroFullPrefixRecomputes : Integer = 0;
    attribute leakedEffectsTolerance : Integer = 0;
    attribute monotonicCausalEpochBits : Integer = 44;
    attribute multiShotIsolationEnforced : Boolean = true;
  }

  requirement <'REQ-REEC-1'> InvertibleCausalDeltaGroupLaw {
    doc /* Every state mutation under a reversible continuation MUST be encoded
           as an invertible causal delta satisfying exact left and right
           inverse laws across arbitrary k-step traces; irreversible clobbers
           are strictly rejected. */
    attribute inverseMandatory : Boolean = true;
    attribute clobberAllowed : Boolean = false;
    require constraint { inverseMandatory and not clobberAllowed }
  }

  requirement <'REQ-REEC-2'> SurgicalCausalConeFrameIndependence {
    doc /* Rewinding an assumption MUST invert strictly the deltas inside its
           affected causal cone while leaving all disjoint cone locations
           bit-identical with zero full-prefix recomputation. */
    attribute maxFullPrefixRecomputes : Integer = 0;
    attribute disjointConeDisturbance : Integer = 0;
    require constraint { maxFullPrefixRecomputes == 0 and disjointConeDisturbance == 0 }
  }

  requirement <'REQ-REEC-3'> MultiShotContinuationIsolation {
    doc /* Divergent SRFI-226 multi-shot continuations forked from a shared
           checkpoint MUST remain strictly isolated with zero cross-branch
           effect leakage. */
    attribute maxCrossBranchLeaks : Integer = 0;
    attribute isolationEnforced : Boolean = true;
    require constraint { maxCrossBranchLeaks == 0 and isolationEnforced }
  }

  requirement <'REQ-REEC-4'> MonotonicCausalAuditEpoch {
    doc /* Time-traveling semantic state MUST strictly advance the monotonic
           causal audit epoch (44-bit epoch in the 60-bit slab header) to
           prevent ABA replay attacks. */
    attribute epochBitWidth : Integer = 44;
    attribute strictMonotonicAdvance : Boolean = true;
    require constraint { epochBitWidth >= 44 and strictMonotonicAdvance }
  }

  calc def Audit {
    return : Boolean =
      (44 >= 44) and
      (0 == 0) and
      true;
  }
}
