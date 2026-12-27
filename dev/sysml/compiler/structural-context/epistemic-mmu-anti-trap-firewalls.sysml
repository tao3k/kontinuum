// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Anti-Trap Defense Layer for Mutually-Leveraging
// EMMU (Epistemic MMU) x IDWR Architecture (`REQ-TRAP-1..5`):
//   Hardens the 5 structural failure modes of mutually-leveraging inference
//   architectures BEFORE Cut 1 C11/Scheme implementation begins:
//     1. Unilateral Degradability & Coupling-Cascade Circuit Breaker
//     2. Zero Verification-Theater (Single-Source Header + Real-Weight Gate)
//     3. End-to-End Multi-Turn Ablation Veto & Plain-Text Zero-Regression
//     4. Strict Complexity Budget & Minimal 6-Field Opaque Cross-Repo Seam
//     5. Amdahl Bottleneck Admission Gate (>= 15% flamegraph share or OOM/safety)
//
// Strictly `< 450L`. Authoritatively referenced by
// `docs/40-49-specs/41.01-emmu-core-ontology-cartridge-and-packstore.org` and composes with
// `KontinuumEpistemicMmu` (`REQ-EMMU-1..5`) and
// `KontinuumInlineDecisionWaveRouter` (`REQ-IDWR-1..6`).
package KontinuumEmmuAntiTrapFirewalls {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-TRAP-1'> unilateralDegradabilityAndCircuitBreaker : 'KontinuumInvariant' {
        doc /* Every optional lever (`idwr`, `gdnApprox`, `symEscape`) MUST be
             * unilaterally toggleable without breaking the exact deterministic
             * baseline (`baselineExactOnAnySubset == true`). When coupled
             * feedback rollbacks reach `consecutiveRollbacks >= maxRollbacks`
             * (`maxRollbacks <= 2`), the monotonic circuit breaker MUST trip
             * (`circuitBreakerTripped == true`) and quarantine optional
             * approximate/escape levers until explicit clean epoch reset. */
    }

    requirement <'REQ-TRAP-2'> zeroVerificationTheaterAndRealWeightGate : 'KontinuumInvariant' {
        doc /* Once runtime code lands, CBMC MUST verify the production C11
             * header directly (`cbmcVerifiesProdHeader == true`, zero shadow
             * copies). Any neural approximation lever MUST stay disabled unless
             * calibrated on real target-family weights (`realWeightCalibrated
             * == true`) with `empiricalKlMilli <= 15` and `top1DropMilli <= 15`. */
    }

    requirement <'REQ-TRAP-3'> endToEndAblationVetoAndPlainTextZeroRegression : 'KontinuumInvariant' {
        doc /* Promoting any optional lever to `default_on` MUST pass an
             * end-to-end multi-turn Agent ablation gate (`e2eWallClockGainPct
             * >= 10`, `e2eAccuracyDropMilli <= 5`) AND preserve unstructured
             * plain-text zero regression (`plainTextOverheadPct <= 2`),
             * rejecting microbenchmark-only promotions. */
    }

    requirement <'REQ-TRAP-4'> complexityBudgetAndThinOpaqueSeam : 'KontinuumInvariant' {
        doc /* Cross-repo integration across `marlin-agent-core`, `weaver`,
             * and `kontinuum` MUST pass through a minimal opaque frame contract
             * (`seamFieldCount <= 6`, `exposesPhysicalInternals == false`), and
             * every runtime/server module MUST obey `maxModuleLines < 800`,
             * `extraEncoderStacks == 0`, and `handwrittenMetalShaders == 0`. */
    }

    requirement <'REQ-TRAP-5'> amdahlBottleneckAdmissionGate : 'KontinuumInvariant' {
        doc /* Every new complexity-adding optimization lever MUST either target
             * a measured Apple Silicon end-to-end flamegraph hotspot
             * (`hotspotSharePermille >= 150`, i.e., >= 15% of wall-clock time)
             * OR eliminate a hard OOM/safety ceiling
             * (`preventsOomOrSafetyFault == true`). */
    }

    part def CouplingDefenseContract {
        attribute baselineExactOnAnySubset : Boolean;
        attribute consecutiveRollbacks : Integer;
        attribute maxRollbacks : Integer;
        attribute circuitBreakerTripped : Boolean;
        attribute approxLeversQuarantined : Boolean;
    }

    part def VerificationTruthContract {
        attribute cbmcVerifiesProdHeader : Boolean;
        attribute approxEnabled : Boolean;
        attribute realWeightCalibrated : Boolean;
        attribute empiricalKlMilli : Integer;
        attribute top1DropMilli : Integer;
    }

    part def AblationVetoContract {
        attribute promotedToDefaultOn : Boolean;
        attribute e2eWallClockGainPct : Integer;
        attribute e2eAccuracyDropMilli : Integer;
        attribute plainTextOverheadPct : Integer;
    }

    part def SeamAndComplexityContract {
        attribute seamFieldCount : Integer;
        attribute exposesPhysicalInternals : Boolean;
        attribute maxModuleLines : Integer;
        attribute extraEncoderStacks : Integer;
        attribute handwrittenMetalShaders : Integer;
    }

    part def AmdahlAdmissionContract {
        attribute addsComplexity : Boolean;
        attribute hotspotSharePermille : Integer;
        attribute preventsOomOrSafetyFault : Boolean;
    }

    calc def CouplingDefenseAdmitted {
        in c : CouplingDefenseContract;
        return ok : Boolean =
            c.baselineExactOnAnySubset and
            (c.maxRollbacks >= 1) and
            (c.maxRollbacks <= 2) and
            (c.consecutiveRollbacks >= 0) and
            ((c.consecutiveRollbacks < c.maxRollbacks) or
             (c.circuitBreakerTripped and c.approxLeversQuarantined));
    }

    calc def VerificationTruthAdmitted {
        in v : VerificationTruthContract;
        return ok : Boolean =
            v.cbmcVerifiesProdHeader and
            ((not v.approxEnabled) or
             (v.realWeightCalibrated and
              (v.empiricalKlMilli >= 0) and (v.empiricalKlMilli <= 15) and
              (v.top1DropMilli >= 0) and (v.top1DropMilli <= 15)));
    }

    calc def AblationVetoAdmitted {
        in a : AblationVetoContract;
        return ok : Boolean =
            (a.plainTextOverheadPct >= 0) and
            (a.plainTextOverheadPct <= 2) and
            ((not a.promotedToDefaultOn) or
             ((a.e2eWallClockGainPct >= 10) and
              (a.e2eAccuracyDropMilli >= 0) and
              (a.e2eAccuracyDropMilli <= 5)));
    }

    calc def SeamAndComplexityAdmitted {
        in s : SeamAndComplexityContract;
        return ok : Boolean =
            (s.seamFieldCount >= 1) and
            (s.seamFieldCount <= 6) and
            (not s.exposesPhysicalInternals) and
            (s.maxModuleLines > 0) and
            (s.maxModuleLines < 800) and
            (s.extraEncoderStacks == 0) and
            (s.handwrittenMetalShaders == 0);
    }

    calc def AmdahlAdmissionAdmitted {
        in m : AmdahlAdmissionContract;
        return ok : Boolean =
            (not m.addsComplexity) or
            (m.hotspotSharePermille >= 150) or
            m.preventsOomOrSafetyFault;
    }

    // --- Admitted positive witnesses (5) ---

    part admittedCircuitBreakerTripsAtTwoRollbacks : CouplingDefenseContract {
        attribute :>> baselineExactOnAnySubset = true;
        attribute :>> consecutiveRollbacks = 2;
        attribute :>> maxRollbacks = 2;
        attribute :>> circuitBreakerTripped = true;
        attribute :>> approxLeversQuarantined = true;
    }

    part admittedSingleSourceRealWeightCalibrated : VerificationTruthContract {
        attribute :>> cbmcVerifiesProdHeader = true;
        attribute :>> approxEnabled = true;
        attribute :>> realWeightCalibrated = true;
        attribute :>> empiricalKlMilli = 7;
        attribute :>> top1DropMilli = 4;
    }

    part admittedE2eAblationPassed : AblationVetoContract {
        attribute :>> promotedToDefaultOn = true;
        attribute :>> e2eWallClockGainPct = 28;
        attribute :>> e2eAccuracyDropMilli = 2;
        attribute :>> plainTextOverheadPct = 1;
    }

    part admittedThin6FieldSeamUnder800L : SeamAndComplexityContract {
        attribute :>> seamFieldCount = 6;
        attribute :>> exposesPhysicalInternals = false;
        attribute :>> maxModuleLines = 420;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> handwrittenMetalShaders = 0;
    }

    part admittedAmdahlHotspotOrOomGuard : AmdahlAdmissionContract {
        attribute :>> addsComplexity = true;
        attribute :>> hotspotSharePermille = 340;
        attribute :>> preventsOomOrSafetyFault = false;
    }

    // --- Rejected adversarial negative mutants (10) ---

    part rejectedCouplingBreaksBaseline : CouplingDefenseContract {
        attribute :>> baselineExactOnAnySubset = false; // MUTANT_TRAP_COUPLING_BREAKS_BASELINE
        attribute :>> consecutiveRollbacks = 0;
        attribute :>> maxRollbacks = 2;
        attribute :>> circuitBreakerTripped = false;
        attribute :>> approxLeversQuarantined = false;
    }

    part rejectedRunawayFeedbackNoBreaker : CouplingDefenseContract {
        attribute :>> baselineExactOnAnySubset = true;
        attribute :>> consecutiveRollbacks = 3;
        attribute :>> maxRollbacks = 2;
        attribute :>> circuitBreakerTripped = false; // MUTANT_TRAP_RUNAWAY_FEEDBACK_NO_BREAKER
        attribute :>> approxLeversQuarantined = false;
    }

    part rejectedShadowHeaderDrift : VerificationTruthContract {
        attribute :>> cbmcVerifiesProdHeader = false; // MUTANT_TRAP_SHADOW_HEADER_DRIFT
        attribute :>> approxEnabled = false;
        attribute :>> realWeightCalibrated = false;
        attribute :>> empiricalKlMilli = 0;
        attribute :>> top1DropMilli = 0;
    }

    part rejectedSyntheticOnlyApproxPromotion : VerificationTruthContract {
        attribute :>> cbmcVerifiesProdHeader = true;
        attribute :>> approxEnabled = true;
        attribute :>> realWeightCalibrated = false; // MUTANT_TRAP_SYNTHETIC_ONLY_APPROX
        attribute :>> empiricalKlMilli = 5;
        attribute :>> top1DropMilli = 3;
    }

    part rejectedMicrobenchOnlyPromotion : AblationVetoContract {
        attribute :>> promotedToDefaultOn = true;
        attribute :>> e2eWallClockGainPct = 2; // MUTANT_TRAP_MICROBENCH_ONLY_PROMOTION
        attribute :>> e2eAccuracyDropMilli = 1;
        attribute :>> plainTextOverheadPct = 1;
    }

    part rejectedPlainTextRegression : AblationVetoContract {
        attribute :>> promotedToDefaultOn = false;
        attribute :>> e2eWallClockGainPct = 25;
        attribute :>> e2eAccuracyDropMilli = 1;
        attribute :>> plainTextOverheadPct = 18; // MUTANT_TRAP_PLAINTEXT_REGRESSION
    }

    part rejectedFatCrossRepoSeam : SeamAndComplexityContract {
        attribute :>> seamFieldCount = 14; // MUTANT_TRAP_FAT_CROSS_REPO_SEAM
        attribute :>> exposesPhysicalInternals = true;
        attribute :>> maxModuleLines = 350;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> handwrittenMetalShaders = 0;
    }

    part rejectedModuleBloatOver800L : SeamAndComplexityContract {
        attribute :>> seamFieldCount = 6;
        attribute :>> exposesPhysicalInternals = false;
        attribute :>> maxModuleLines = 920; // MUTANT_TRAP_MODULE_BLOAT_OVER_800L
        attribute :>> extraEncoderStacks = 0;
        attribute :>> handwrittenMetalShaders = 0;
    }

    part rejectedHandwrittenMetalShader : SeamAndComplexityContract {
        attribute :>> seamFieldCount = 6;
        attribute :>> exposesPhysicalInternals = false;
        attribute :>> maxModuleLines = 300;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> handwrittenMetalShaders = 1; // MUTANT_TRAP_HANDWRITTEN_METAL
    }

    part rejectedAmdahlMicroBottleneck : AmdahlAdmissionContract {
        attribute :>> addsComplexity = true;
        attribute :>> hotspotSharePermille = 30; // MUTANT_TRAP_AMDAHL_MICRO_BOTTLENECK
        attribute :>> preventsOomOrSafetyFault = false;
    }

    calc def Audit {
        return ok : Boolean =
            CouplingDefenseAdmitted(admittedCircuitBreakerTripsAtTwoRollbacks) and
            VerificationTruthAdmitted(admittedSingleSourceRealWeightCalibrated) and
            AblationVetoAdmitted(admittedE2eAblationPassed) and
            SeamAndComplexityAdmitted(admittedThin6FieldSeamUnder800L) and
            AmdahlAdmissionAdmitted(admittedAmdahlHotspotOrOomGuard) and
            not CouplingDefenseAdmitted(rejectedCouplingBreaksBaseline) and
            not CouplingDefenseAdmitted(rejectedRunawayFeedbackNoBreaker) and
            not VerificationTruthAdmitted(rejectedShadowHeaderDrift) and
            not VerificationTruthAdmitted(rejectedSyntheticOnlyApproxPromotion) and
            not AblationVetoAdmitted(rejectedMicrobenchOnlyPromotion) and
            not AblationVetoAdmitted(rejectedPlainTextRegression) and
            not SeamAndComplexityAdmitted(rejectedFatCrossRepoSeam) and
            not SeamAndComplexityAdmitted(rejectedModuleBloatOver800L) and
            not SeamAndComplexityAdmitted(rejectedHandwrittenMetalShader) and
            not AmdahlAdmissionAdmitted(rejectedAmdahlMicroBottleneck);
    }
}
