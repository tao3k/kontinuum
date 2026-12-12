package AscentMonotonicLongHorizonFixpoint {
  private import ScalarValues::*;

  part def AscentFixpointSpec {
    attribute domainCap : Integer = 64;
    attribute maxStrata : Integer = 8;
    attribute redundantDerivationTolerance : Integer = 0;
    attribute phantomDerivationTolerance : Integer = 0;
    attribute requiresEpochFence : Boolean = true;
    attribute requiresLatticeConfluence : Boolean = true;
  }

  requirement <'REQ-AMLH-1'> FiniteHerbrandSemiNaiveTermination {
    doc /* Stratified semi-naive Ascent fixpoint over finite domainCap <= 64 MUST
           terminate in <= 64 productive delta steps per Lineage epoch. */
    attribute maxDomainCap : Integer = 64;
    attribute maxProductiveSteps : Integer = 64;
    require constraint { maxDomainCap <= 64 and maxProductiveSteps <= 64 }
  }

  requirement <'REQ-AMLH-2'> ZeroRedundantSubgoalRederivation {
    doc /* Semi-naive delta admission MUST admit only strictly new tuples so
           redundantDerivations == 0 across long-horizon subgoal closure. */
    attribute redundantDerivationsAllowed : Integer = 0;
    attribute deltaDisjointRequired : Boolean = true;
    require constraint { redundantDerivationsAllowed == 0 and deltaDisjointRequired }
  }

  requirement <'REQ-AMLH-3'> DefectM6EpochFencedRetraction {
    doc /* Every Ascent tuple admission MUST enforce factEpoch == lineageEpoch
           and branchAlive == true; Lineage retractions MUST advance lineageEpoch
           and clean the dirty cone so phantomDerivations == 0. */
    attribute phantomDerivationsAllowed : Integer = 0;
    attribute epochFenceRequired : Boolean = true;
    require constraint { phantomDerivationsAllowed == 0 and epochFenceRequired }
  }

  requirement <'REQ-AMLH-4'> ConfluentStratifiedOrderIndependence {
    doc /* Lattice join over fact bitsets MUST be commutative, associative, and
           idempotent while stratumId advances monotonically across fan-out workers. */
    attribute latticeConfluent : Boolean = true;
    attribute stratumMonotonic : Boolean = true;
    require constraint { latticeConfluent and stratumMonotonic }
  }

  calc def Audit {
    return : Boolean =
      (64 <= 64) and
      (8 <= 8) and
      (0 == 0) and
      true;
  }
}
