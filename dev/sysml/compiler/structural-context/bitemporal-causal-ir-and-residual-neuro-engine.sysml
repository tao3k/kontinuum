// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXVII SysML v2 Structural & Adversarial Requirement Specification:
// First-Class Bi-Temporal Causal IR Kernel, DRed Interval-Split TMS,
// Bounded Action DAG Planner, Residual Neuro-Operator, and Proof-Carrying
// Rule Distillation.

package BiTemporalCausalIRArchitecture {

  requirement <'REQ-BCIR-1'> FirstClassBiTemporalCausalIR {
    doc /* World state MUST be represented in a single pure-Scheme Bi-Temporal
         * Causal IR (facts with [vt_start, vt_end] x kt intervals, immutable
         * safety-floor constraints, soft objectives, and typed action schemas)
         * deriving exact causal cones from the dependency graph with zero
         * external SMT/Z3 FFI and zero collision-prone hash bitmasks. */
  }

  requirement <'REQ-BCIR-2'> DredIntervalSplitAndCycleImmunity {
    doc /* Retroactive bi-temporal retractions MUST split overlapping valid-time
         * intervals cleanly (preserving unaffected disjoint sub-intervals) and
         * apply Delete-and-Rederive with well-founded derivation ranks so
         * cyclic derivations (A <-> B) cannot survive as phantom zombies. */
  }

  requirement <'REQ-BCIR-3'> FailClosedSemanticLiftingAndSafetyFloor {
    doc /* Natural-language Semantic Lifter patches MUST NOT delete, shadow, or
         * weaken any persistent safety-floor hard constraint. Ambiguous or
         * ungrounded clauses MUST materialize as explicit OpenAssumptions that
         * strictly block Tier-0 auto-certification. */
  }

  requirement <'REQ-BCIR-4'> HardConstraintSoundnessBarrier {
    doc /* Tier 0 deterministically filters candidate actions into the UNSAT-free
         * feasible quotient set F. Tier-1 Neural Residual Scoring operates
         * strictly within F so even a 100% adversarial neural scorer has zero
         * probability of emitting a hard-constraint violation. */
  }

  requirement <'REQ-BCIR-5'> ConflictFreeActionDagAndAtomicEpochCommit {
    doc /* Multi-step Action DAG plans MUST verify per-step invariants, joint
         * parallel wave footprint/quorum safety, and epoch-stamped atomic
         * commitment so mid-flight retroactive retractions invalidate and
         * replan strictly the affected causal cone. */
  }

  requirement <'REQ-BCIR-6'> BoundedFiniteHeightLatticeTermination {
    doc /* Interval and numeric constraint propagation MUST run over a bounded
         * finite-height lattice with a strictly decreasing fuel rank function,
         * guaranteeing termination and fail-closed UNSAT detection on negative
         * numeric cycles. */
  }

  requirement <'REQ-BCIR-7'> ProofCarryingRuleDistillationGate {
    doc /* Rules distilled from Tier-3 synthesis back into Tier 0 MUST carry
         * explicit validity premises, pass conservative-extension consistency
         * and safety-floor non-override checks, and remain bi-temporally
         * retractable upon regime change. */
  }

  part def BiTemporalCausalIRSystem {
    part causalIRStore;
    part dredIntervalTms;
    part boundedLatticePropagator;
    part causalConeDecomposer;
    part actionDagPlanner;
    part semanticLifterFrontend;
    part treeBatchedResidualOperator;
    part proofDrivenRenderer;
    part ruleDistillationGate;
  }

  part def AdversarialFormalVerificationSuite {
    part quintAdversarialModel;
    part apalacheBoundedChecker;
    part leanPooSoundnessProof;
    part schemeAdversarialTestSuite;
  }
}
