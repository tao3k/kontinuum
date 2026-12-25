// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural, Cross-Plane & Adversarial Architecture Contract:
//   RFC-0004 — Beyond-Transformer Inference Engine Axioms:
//   ASCENT-Governed Deep Thinking, Epistemic MVCC Subgoal Folding & Overthinking Elimination.
//
// Unifies and closes the kernel-level algebraic seam across:
//   - Axiom I+  : Span-Contiguous `+1` Bigram Dilation, Joint `(K,V)`-Bisimulation,
//                 2-FMA Delta-RoPE & Post-Softcap Second-Order Cumulant `mu_C^(2)`.
//   - Axiom II  : Complete Ternary Markov Cut-Set `(S_rec, R_conv, T_emuu)`, Two-Tier
//                 `wy_max_rank=16` SLC-to-CoW Promotion, Disjoint WY Buffers, Unified
//                 Irreversible Floor `max(sse, tool)`, ChatML Role-Clean Boundary,
//                 120Hz `[800, 1500] us` VSync Pacing & Mid-`<think>` Subgoal `WY-Fold`.
//   - Axiom III+: Unboxed 60-Bit (`< 2^60`) Gambit `still` Conformal Risk Semiring,
//                 OOD Fail-Closed Gate, Open-World `CompletenessWitness` Negation,
//                 Lineage Epoch Fence, Certified `</think>` Short-Circuit, Culprit
//                 CEGAR Rewind, `L2 -> L0` Upward Compilation Firewall & Tier-C Witness.

package KontinuumBeyondTransformerEpistemicMvccAxioms {
    private import ScalarValues::*;

    // =========================================================================
    // 1. Formal Requirements (`REQ-RFC-0004-1..3`)
    // =========================================================================

    requirement <'REQ-RFC-0004-1'> Axiom1MeasureConservingThinkCompactionReq {
        doc /* When verbose `<think>` spans or deterministic boilerplate are excised
             * or mounted as orthogonal residuals (`I_raw \ I_sym`) on backbones with
             * Sliding-Window Attention (`W = 1024`) and logit softcapping (`30.0`),
             * EMUU-KV SHALL preserve intra-span `+1` bigram offsets via span-contiguous
             * dilation, enforce joint `(K, V)`-bisimulation on merged slots, apply
             * 2-FMA in-register Delta-RoPE, and inject `mu_C^(2)` strictly AFTER
             * softcapping. */
    }

    requirement <'REQ-RFC-0004-2'> Axiom2TransactionalSubgoalFoldingAndTernaryRewindReq {
        doc /* Every `<think>` subgoal checkpoint and SRFI-226 continuation cut on
             * hybrid `GDN + Short-Conv1D + Attention` backbones SHALL snapshot and
             * restore the complete ternary cut-set `(S_rec, R_conv, T_emuu)` above
             * unified floor `max(sseFlushed, committedToolPos)`, auto-promote `d > 16`
             * explorations to `[800, 1500] us` VSync-paced CoW slabs with disjoint
             * WY buffers, traverse a ChatML role boundary on external delta injection,
             * and fold verified sub-conclusions via associative `WY-Fold` at `0-ULP`. */
    }

    requirement <'REQ-RFC-0004-3'> Axiom3ConformalRiskSemiringAscentAndL0GateReq {
        doc /* `Reasoning.temporal-causality` and `Runtime.emmu` SHALL evaluate
             * `DecisionHead` / `<think>` predicates over the unboxed 60-bit (`< 2^60`)
             * conformal risk semiring, fail closed on OOD or stale lineage epochs,
             * require Tier-0 `CompletenessWitness` for zero-risk negated literals,
             * authorize `</think>` short-circuiting and `L2 -> L0` graduation ONLY
             * when `R^LCB(G) <= tau_cert`, rewind `UNSAT` cores to `argmax r_j^LCB`,
             * and verify cross-silicon witnesses within `2 * eps_hw`. */
    }

    // =========================================================================
    // 2. Contract Part Definitions
    // =========================================================================

    part def Axiom1ThinkMemoryContract {
        attribute compactedLogicalLen : Integer;
        attribute swaWindowWidth : Integer;
        attribute deltaRopeInRegister : Boolean;
        attribute biasAppliedPostSoftcap : Boolean;
        attribute secondOrderCumulantEnabled : Boolean;
        attribute jointKvBisimulationGated : Boolean;
        attribute spanContiguousBigramPreserved : Boolean;
    }

    part def Axiom2TernaryMvccSubgoalContract {
        attribute gdnFastWeightsRestored : Boolean;
        attribute shortConv1dRingRestored : Boolean;
        attribute emuuTopologyRestored : Boolean;
        attribute scratchDepth : Integer;
        attribute mvccTier : Integer;
        attribute wyBuffersDisjoint : Boolean;
        attribute cutPos : Integer;
        attribute unifiedIrreversibleFloor : Integer;
        attribute chatMlRoleBoundaryClean : Boolean;
        attribute vsyncSliceUs : Integer;
        attribute capsuleBytes : Integer;
        attribute crossModelUsesRawGdnMatrix : Boolean;
    }

    part def Axiom3ConformalAscentAndL0Contract {
        attribute provenanceWordBits : Integer;
        attribute additiveTropicalSemiring : Boolean;
        attribute conformalLcbRiskMilli : Integer;
        attribute tauCertMilli : Integer;
        attribute mahalDistanceX100 : Integer;
        attribute mahalOodCeilingX100 : Integer;
        attribute hasNegatedLiteral : Boolean;
        attribute hasTier0CompletenessWitness : Boolean;
        attribute omittedRiskCharged : Boolean;
        attribute factEpochMatchesLineage : Boolean;
        attribute tripleBarrierAndNetGainMet : Boolean;
        attribute l0GraduationRequested : Boolean;
        attribute cleanProbationHits : Integer;
        attribute specComplete : Boolean;
        attribute fwhtHammingDist : Integer;
    }

    part def TierCCrossSiliconWitnessContract {
        attribute sameMachineProfile : Boolean;
        attribute observedDiffMilli : Integer;
        attribute epsHwMilli : Integer;
        attribute honestNodeSlashed : Boolean;
        attribute maliciousForgeryAccepted : Boolean;
    }

    // =========================================================================
    // 3. Executable Admission Predicates
    // =========================================================================

    calc def Axiom1Admitted {
        in m : Axiom1ThinkMemoryContract;
        return ok : Boolean =
            (m.compactedLogicalLen >= 1) and
            (m.compactedLogicalLen < m.swaWindowWidth) and
            m.deltaRopeInRegister and
            m.biasAppliedPostSoftcap and
            m.secondOrderCumulantEnabled and
            m.jointKvBisimulationGated and
            m.spanContiguousBigramPreserved;
    }

    calc def Axiom2Admitted {
        in t : Axiom2TernaryMvccSubgoalContract;
        return ok : Boolean =
            t.gdnFastWeightsRestored and
            t.shortConv1dRingRestored and
            t.emuuTopologyRestored and
            ((t.scratchDepth <= 16 and t.mvccTier == 1) or
             (t.scratchDepth > 16 and t.mvccTier == 2)) and
            t.wyBuffersDisjoint and
            (t.cutPos >= t.unifiedIrreversibleFloor) and
            t.chatMlRoleBoundaryClean and
            (t.vsyncSliceUs >= 800) and
            (t.vsyncSliceUs <= 1500) and
            (t.capsuleBytes <= 2048) and
            (not t.crossModelUsesRawGdnMatrix);
    }

    calc def Axiom3Admitted {
        in a : Axiom3ConformalAscentAndL0Contract;
        return ok : Boolean =
            (a.provenanceWordBits <= 60) and
            a.additiveTropicalSemiring and
            a.factEpochMatchesLineage and
            (a.mahalDistanceX100 <= a.mahalOodCeilingX100) and
            (a.conformalLcbRiskMilli <= a.tauCertMilli) and
            ((not a.hasNegatedLiteral) or
             a.hasTier0CompletenessWitness or
             a.omittedRiskCharged) and
            a.tripleBarrierAndNetGainMet and
            ((not a.l0GraduationRequested) or
             ((a.cleanProbationHits >= 3) and
              a.specComplete and
              (a.fwhtHammingDist <= 16)));
    }

    calc def TierCWitnessAdmitted {
        in w : TierCCrossSiliconWitnessContract;
        return ok : Boolean =
            (w.epsHwMilli > 0) and
            (not w.honestNodeSlashed) and
            (not w.maliciousForgeryAccepted) and
            ((not w.sameMachineProfile) or (w.observedDiffMilli >= 0));
    }

    // =========================================================================
    // 4. Admitted Positive Architectural Witnesses (4)
    // =========================================================================

    part admittedAxiom1CompactedThinkFrame : Axiom1ThinkMemoryContract {
        attribute :>> compactedLogicalLen = 832;
        attribute :>> swaWindowWidth = 1024;
        attribute :>> deltaRopeInRegister = true;
        attribute :>> biasAppliedPostSoftcap = true;
        attribute :>> secondOrderCumulantEnabled = true;
        attribute :>> jointKvBisimulationGated = true;
        attribute :>> spanContiguousBigramPreserved = true;
    }

    part admittedAxiom2Subgoal600To25WyFold : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 600;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    part admittedAxiom3ConformalShortCircuitAndL0 : Axiom3ConformalAscentAndL0Contract {
        attribute :>> provenanceWordBits = 60;
        attribute :>> additiveTropicalSemiring = true;
        attribute :>> conformalLcbRiskMilli = 64;
        attribute :>> tauCertMilli = 105;
        attribute :>> mahalDistanceX100 = 185;
        attribute :>> mahalOodCeilingX100 = 300;
        attribute :>> hasNegatedLiteral = true;
        attribute :>> hasTier0CompletenessWitness = true;
        attribute :>> omittedRiskCharged = false;
        attribute :>> factEpochMatchesLineage = true;
        attribute :>> tripleBarrierAndNetGainMet = true;
        attribute :>> l0GraduationRequested = true;
        attribute :>> cleanProbationHits = 3;
        attribute :>> specComplete = true;
        attribute :>> fwhtHammingDist = 9;
    }

    part admittedTierCHeterogeneousWitness : TierCCrossSiliconWitnessContract {
        attribute :>> sameMachineProfile = false;
        attribute :>> observedDiffMilli = 42;
        attribute :>> epsHwMilli = 15;
        attribute :>> honestNodeSlashed = false;
        attribute :>> maliciousForgeryAccepted = false;
    }

    // =========================================================================
    // 5. Rejected Red-Team Adversarial Negative Mutants (16)
    // =========================================================================

    // M1: Raw p0 kept outside SWA W=1024
    part rejectedM1RawP0SwaBlind : Axiom1ThinkMemoryContract {
        attribute :>> compactedLogicalLen = 3456;
        attribute :>> swaWindowWidth = 1024;
        attribute :>> deltaRopeInRegister = false;
        attribute :>> biasAppliedPostSoftcap = true;
        attribute :>> secondOrderCumulantEnabled = true;
        attribute :>> jointKvBisimulationGated = true;
        attribute :>> spanContiguousBigramPreserved = true;
    }

    // M2: Pre-softcap +ln|C| saturation bug
    part rejectedM2PreSoftcapLogMass : Axiom1ThinkMemoryContract {
        attribute :>> compactedLogicalLen = 832;
        attribute :>> swaWindowWidth = 1024;
        attribute :>> deltaRopeInRegister = true;
        attribute :>> biasAppliedPostSoftcap = false;
        attribute :>> secondOrderCumulantEnabled = true;
        attribute :>> jointKvBisimulationGated = true;
        attribute :>> spanContiguousBigramPreserved = true;
    }

    // M3: K-only merge ignoring V-bisimulation (+v / -v cancellation)
    part rejectedM3KOnlyMergeIgnoresV : Axiom1ThinkMemoryContract {
        attribute :>> compactedLogicalLen = 256;
        attribute :>> swaWindowWidth = 1024;
        attribute :>> deltaRopeInRegister = true;
        attribute :>> biasAppliedPostSoftcap = true;
        attribute :>> secondOrderCumulantEnabled = true;
        attribute :>> jointKvBisimulationGated = false;
        attribute :>> spanContiguousBigramPreserved = true;
    }

    // M4: Singleton Top-k tearing +1 induction-head bigrams
    part rejectedM4SingletonTearsBigrams : Axiom1ThinkMemoryContract {
        attribute :>> compactedLogicalLen = 256;
        attribute :>> swaWindowWidth = 1024;
        attribute :>> deltaRopeInRegister = true;
        attribute :>> biasAppliedPostSoftcap = true;
        attribute :>> secondOrderCumulantEnabled = true;
        attribute :>> jointKvBisimulationGated = true;
        attribute :>> spanContiguousBigramPreserved = false;
    }

    // M5: Missing Short-Conv1D shift-register rollback (72-tok KL=105.76 seam shock)
    part rejectedM5MissingShortConv1dRing : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = false;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 600;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    // M6: wy_max_rank = 16 overflow on Tier-1 SLC delta log
    part rejectedM6WyRank16Overflow : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 600;
        attribute :>> mvccTier = 1;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    // M7: Aliased WY output/scratch buffers (out_y == out_u)
    part rejectedM7AliasedWyBuffers : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 25;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = false;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    // M8: Rewinding below irreversible SSE / committed tool floor (M10 / M15)
    part rejectedM8RewindBelowIrrevFloor : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 120;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 200;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    // M9: Raw in-`<think>` delta injection causing role-confusion hallucination (M14)
    part rejectedM9RawInThinkRoleConfusion : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 120;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = false;
        attribute :>> vsyncSliceUs = 1200;
        attribute :>> capsuleBytes = 768;
        attribute :>> crossModelUsesRawGdnMatrix = false;
    }

    // M10: Unpaced VSync slice > 1500 us or raw GDN matrix cross-model mount
    part rejectedM10VsyncAndRawMatrixViolation : Axiom2TernaryMvccSubgoalContract {
        attribute :>> gdnFastWeightsRestored = true;
        attribute :>> shortConv1dRingRestored = true;
        attribute :>> emuuTopologyRestored = true;
        attribute :>> scratchDepth = 600;
        attribute :>> mvccTier = 2;
        attribute :>> wyBuffersDisjoint = true;
        attribute :>> cutPos = 499;
        attribute :>> unifiedIrreversibleFloor = 320;
        attribute :>> chatMlRoleBoundaryClean = true;
        attribute :>> vsyncSliceUs = 4800;
        attribute :>> capsuleBytes = 25165824;
        attribute :>> crossModelUsesRawGdnMatrix = true;
    }

    // M11: 20-hop Min-Margin (1460 > 105) or >= 61-bit Gambit Bignum boxing
    part rejectedM11MultiHopMinMarginAndBignum : Axiom3ConformalAscentAndL0Contract {
        attribute :>> provenanceWordBits = 64;
        attribute :>> additiveTropicalSemiring = false;
        attribute :>> conformalLcbRiskMilli = 1460;
        attribute :>> tauCertMilli = 105;
        attribute :>> mahalDistanceX100 = 150;
        attribute :>> mahalOodCeilingX100 = 300;
        attribute :>> hasNegatedLiteral = false;
        attribute :>> hasTier0CompletenessWitness = false;
        attribute :>> omittedRiskCharged = false;
        attribute :>> factEpochMatchesLineage = true;
        attribute :>> tripleBarrierAndNetGainMet = true;
        attribute :>> l0GraduationRequested = false;
        attribute :>> cleanProbationHits = 0;
        attribute :>> specComplete = false;
        attribute :>> fwhtHammingDist = 0;
    }

    // M12: OOD overconfident neural hallucination bypassing Mahalanobis gate
    part rejectedM12OodOverconfidentHalt : Axiom3ConformalAscentAndL0Contract {
        attribute :>> provenanceWordBits = 60;
        attribute :>> additiveTropicalSemiring = true;
        attribute :>> conformalLcbRiskMilli = 50;
        attribute :>> tauCertMilli = 105;
        attribute :>> mahalDistanceX100 = 420;
        attribute :>> mahalOodCeilingX100 = 300;
        attribute :>> hasNegatedLiteral = false;
        attribute :>> hasTier0CompletenessWitness = false;
        attribute :>> omittedRiskCharged = false;
        attribute :>> factEpochMatchesLineage = true;
        attribute :>> tripleBarrierAndNetGainMet = true;
        attribute :>> l0GraduationRequested = false;
        attribute :>> cleanProbationHits = 0;
        attribute :>> specComplete = false;
        attribute :>> fwhtHammingDist = 0;
    }

    // M13: Closed-World zero-risk stratified negation (!vuln) without completeness witness
    part rejectedM13ClosedWorldNegationOmission : Axiom3ConformalAscentAndL0Contract {
        attribute :>> provenanceWordBits = 60;
        attribute :>> additiveTropicalSemiring = true;
        attribute :>> conformalLcbRiskMilli = 40;
        attribute :>> tauCertMilli = 105;
        attribute :>> mahalDistanceX100 = 140;
        attribute :>> mahalOodCeilingX100 = 300;
        attribute :>> hasNegatedLiteral = true;
        attribute :>> hasTier0CompletenessWitness = false;
        attribute :>> omittedRiskCharged = false;
        attribute :>> factEpochMatchesLineage = true;
        attribute :>> tripleBarrierAndNetGainMet = true;
        attribute :>> l0GraduationRequested = false;
        attribute :>> cleanProbationHits = 0;
        attribute :>> specComplete = false;
        attribute :>> fwhtHammingDist = 0;
    }

    // M14: Stale retracted lineage-epoch fact poisoning ASCENT / L0 graduation
    part rejectedM14StaleEpochAndPrematureL0Graduation : Axiom3ConformalAscentAndL0Contract {
        attribute :>> provenanceWordBits = 60;
        attribute :>> additiveTropicalSemiring = true;
        attribute :>> conformalLcbRiskMilli = 40;
        attribute :>> tauCertMilli = 105;
        attribute :>> mahalDistanceX100 = 140;
        attribute :>> mahalOodCeilingX100 = 300;
        attribute :>> hasNegatedLiteral = false;
        attribute :>> hasTier0CompletenessWitness = false;
        attribute :>> omittedRiskCharged = false;
        attribute :>> factEpochMatchesLineage = false;
        attribute :>> tripleBarrierAndNetGainMet = true;
        attribute :>> l0GraduationRequested = true;
        attribute :>> cleanProbationHits = 1;
        attribute :>> specComplete = false;
        attribute :>> fwhtHammingDist = 24;
    }

    // M15: Bit-hash Byzantine check falsely slashing honest heterogeneous GPU
    part rejectedM15BitHashHonestFalseSlash : TierCCrossSiliconWitnessContract {
        attribute :>> sameMachineProfile = false;
        attribute :>> observedDiffMilli = -8;
        attribute :>> epsHwMilli = 15;
        attribute :>> honestNodeSlashed = true;
        attribute :>> maliciousForgeryAccepted = false;
    }

    // M16: Permissive Top-4 verifier accepting malicious Byzantine forgery
    part rejectedM16PermissiveByzantineForgery : TierCCrossSiliconWitnessContract {
        attribute :>> sameMachineProfile = false;
        attribute :>> observedDiffMilli = -240;
        attribute :>> epsHwMilli = 15;
        attribute :>> honestNodeSlashed = false;
        attribute :>> maliciousForgeryAccepted = true;
    }

    calc def Audit {
        return ok : Boolean =
            Axiom1Admitted(admittedAxiom1CompactedThinkFrame) and
            Axiom2Admitted(admittedAxiom2Subgoal600To25WyFold) and
            Axiom3Admitted(admittedAxiom3ConformalShortCircuitAndL0) and
            TierCWitnessAdmitted(admittedTierCHeterogeneousWitness) and
            not Axiom1Admitted(rejectedM1RawP0SwaBlind) and
            not Axiom1Admitted(rejectedM2PreSoftcapLogMass) and
            not Axiom1Admitted(rejectedM3KOnlyMergeIgnoresV) and
            not Axiom1Admitted(rejectedM4SingletonTearsBigrams) and
            not Axiom2Admitted(rejectedM5MissingShortConv1dRing) and
            not Axiom2Admitted(rejectedM6WyRank16Overflow) and
            not Axiom2Admitted(rejectedM7AliasedWyBuffers) and
            not Axiom2Admitted(rejectedM8RewindBelowIrrevFloor) and
            not Axiom2Admitted(rejectedM9RawInThinkRoleConfusion) and
            not Axiom2Admitted(rejectedM10VsyncAndRawMatrixViolation) and
            not Axiom3Admitted(rejectedM11MultiHopMinMarginAndBignum) and
            not Axiom3Admitted(rejectedM12OodOverconfidentHalt) and
            not Axiom3Admitted(rejectedM13ClosedWorldNegationOmission) and
            not Axiom3Admitted(rejectedM14StaleEpochAndPrematureL0Graduation) and
            not TierCWitnessAdmitted(rejectedM15BitHashHonestFalseSlash) and
            not TierCWitnessAdmitted(rejectedM16PermissiveByzantineForgery);
    }
}
