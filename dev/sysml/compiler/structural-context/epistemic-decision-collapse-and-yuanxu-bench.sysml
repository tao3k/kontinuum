// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXIV SysML v2 Structural Contract:
// 3-Tier Epistemic Decision-Collapse (L0 Bi-Temporal Cone Slab -> L1 Metal
// DecisionHead -> L2 Zero-Reset Escalation) & Yuanxu Benchmark Governance.

package EpistemicDecisionCollapseAndYuanxuBench {

  part def EpistemicDecisionCollapseEngine;
  part def LiveDecisionHeadHttpAdapter;
  part def YuanxuBenchmarkRegistry;
  part def TopLevelProductionBuilder;

  requirement <'REQ-EDCYB-1'> ZeroStaleL0DecisionServe {
    doc /* Tier-0 epistemic decision short-circuit MUST NEVER serve an entry whose
           fact-cone intersects the active dirty mask, whose policy epoch differs
           from the live serving policy epoch, or whose confidence falls below
           the requested min_confidence threshold (stale_serves == 0). */
  }

  requirement <'REQ-EDCYB-2'> SurgicalDisjointConePreservation {
    doc /* Retracting a causal fact bit MUST surgically invalidate only L0
           decision entries whose cone mask intersects that bit while preserving
           100% of disjoint-cone L0 entries at zero GPU dispatch cost. */
  }

  requirement <'REQ-EDCYB-3'> ConfidenceGatedToctouSafeAutoSeal {
    doc /* High-confidence L1 Metal DecisionHead verdicts (prob >= seal_threshold)
           MUST auto-seal into the L0 slab ONLY when non-contaminated, clean-cone,
           and matching the live world and policy epochs (zero TOCTOU dirty seals). */
  }

  requirement <'REQ-EDCYB-4'> YuanxuTopLevelBuilderBenchmarkExclusion {
    doc /* Top-level production build.ss MUST exclude the Benchmarks mount via
           Yuanxu .make-spec-without while supporting on-demand benchmark builds
           via .make-spec-for mounts: '(Benchmarks). */
  }

  requirement <'REQ-EDCYB-5'> StdTestingMicroBenchmarkConvergence {
    doc /* Pure component/algorithm micro-benchmarks MUST live under hygienic
           Std.Testing define-algorithm-spec suites while LLM/hardware/E2E
           benchmarks remain governed by Yuanxu Benchmarks owners. */
  }

  part collapseEngine : EpistemicDecisionCollapseEngine;
  part httpAdapter : LiveDecisionHeadHttpAdapter;
  part benchRegistry : YuanxuBenchmarkRegistry;
  part prodBuilder : TopLevelProductionBuilder;

  satisfy ZeroStaleL0DecisionServe by collapseEngine;
  satisfy SurgicalDisjointConePreservation by collapseEngine;
  satisfy ConfidenceGatedToctouSafeAutoSeal by httpAdapter;
  satisfy YuanxuTopLevelBuilderBenchmarkExclusion by prodBuilder;
  satisfy StdTestingMicroBenchmarkConvergence by benchRegistry;
}
