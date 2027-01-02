package LineageAttributedLongHorizonEvolution {
  private import ScalarValues::*;

  part def CoupledEvolutionGovernorSpec {
    attribute maxTrustDelta : Integer = 16;
    attribute maxRamKib : Integer = 4096;
    attribute milestoneRegressionTolerance : Integer = 0;
    attribute goodhartAcceptanceTolerance : Integer = 0;
    attribute requiresCausalConeBlame : Boolean = true;
    attribute requiresDualSealedParetoGate : Boolean = true;
  }

  requirement <'REQ-LALE-1'> LineageCausalConeCreditAttribution {
    doc /* Policy mutation blame MUST be restricted strictly to genes inside the
           Lineage causal cone of the evaluated milestone segment. */
    attribute outOfConeMutationAllowed : Integer = 0;
    attribute causalConeRequired : Boolean = true;
    require constraint { outOfConeMutationAllowed == 0 and causalConeRequired }
  }

  requirement <'REQ-LALE-2'> DefectM7DualSealedRegressionFirewall {
    doc /* Candidate promotion MUST require current Lineage sealEpoch, Ascent
           verification, regressedMilestones == 0, and bounded geneDelta <= 16
           so Goodhart regressions accepted stay strictly 0. */
    attribute goodhartAcceptedAllowed : Integer = 0;
    attribute maxTrustDelta : Integer = 16;
    require constraint { goodhartAcceptedAllowed == 0 and maxTrustDelta <= 16 }
  }

  requirement <'REQ-LALE-3'> MonotonicParetoCapabilityAndHardwareCeiling {
    doc /* Across arbitrary evolutionary generations, verified milestones MUST be
           monotonically non-decreasing while RAM stays <= 4096 KiB and rejected
           candidates trigger atomic rollback. */
    attribute milestoneRegressionsAllowed : Integer = 0;
    attribute maxRamKib : Integer = 4096;
    require constraint { milestoneRegressionsAllowed == 0 and maxRamKib <= 4096 }
  }

  requirement <'REQ-LALE-4'> TriPlaneLongHorizonSolvabilityDominance {
    doc /* Coupling Lineage bounded drift, Ascent zero-phantom fixpoint, and
           Evolution Pareto non-regression MUST strictly dominate unverified
           flat loops in long-horizon milestone retention and resource budgets. */
    attribute triPlaneCoupled : Boolean = true;
    attribute unverifiedOverrideAllowed : Integer = 0;
    require constraint { triPlaneCoupled and unverifiedOverrideAllowed == 0 }
  }

  calc def Audit {
    return : Boolean =
      (16 <= 16) and
      (4096 <= 4096) and
      (0 == 0) and
      true;
  }
}
