// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for IDWR (Inline Decision-Wave Router):
//   Single-backbone non-generative inline decision engine (`OpenJev-4B`,
//   hybrid GDN + GQA backbone sharing 100% Qwen4 BPE tokens and
//   `hybrid_ssm.c` operators with `Qwen4-35B-A3B`; zero second tokenizer or foreign encoder
//   stack per ADR-0013 Inward Convergence). Unified under
//   `DecisionRouterTransportPolicy.` (Phase 1 single-host workstation default;
//   Phase 2 multi-node Ensemble RPC).
//
// Strictly `< 450L`. Authoritatively referenced by
// `docs/40-49-specs/43.01-idwr-inline-router-and-decision-heads.org` and composes cleanly with
// `PolicyPanel` (`dev/sysml/clause/policy-panel.sysml`) and
// `KontinuumSingleHostSiliconConcurrencyProtocols` (H21/H22).
package KontinuumInlineDecisionWaveRouter {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-IDWR-1'> permutationEquivariantCompactWriteback : 'KontinuumInvariant' {
        doc /* The inline `OP_SET_INTERACT_DECIDE` Plan Bytecode primitive MUST
             * evaluate `2 <= K <= 20` transient option branches with zero
             * persistent KV allocation, preserve permutation equivariance across
             * option orderings, and write back `<= 128 B` (K float32 probs +
             * confidence + status) to the off-heap ring (zero vocab logits copy). */
    }

    requirement <'REQ-IDWR-2'> nullOptionCollapseEscapeSentinel : 'KontinuumInvariant' {
        doc /* Every candidate set submitted by `marlin-agent-core` / Ascent MUST
             * reserve slot `0` (`opt_0`) as the mandatory escape sentinel
             * ("none hold; open abductive / Demand Repair"). Selecting `opt_0`
             * OR observing `confidenceMilli < tauEscapeMilli` MUST fail open to
             * full base-model abductive exploration (never force-commit a false action). */
    }

    requirement <'REQ-IDWR-3'> dualThresholdHysteresisAndClauseLock : 'KontinuumInvariant' {
        doc /* Inline gear-shifting MUST enforce strict hysteresis
             * (`tauUpMilli > tauDownMilli`) AND an SRFI-226 `prompt-tag` clause
             * lock (`clauseOpen == true` forbids downshifting until clause close)
             * to eliminate mmap page-cache chattering under borderline confidence. */
    }

    requirement <'REQ-IDWR-4'> audit0UlpGearShiftWitnessReplay : 'KontinuumInvariant' {
        doc /* Under `Audit0ULP` custody, any semantic gear shift influenced by
             * live physical page fault cost (`C_mmap_fault`) MUST emit an exact
             * `8 B` witness frame `(range_offset, profile_slot, confidence_u8,
             * trigger_tag)` into the execution stream; deterministic audit replay
             * MUST follow the recorded witness slot rather than re-sampling OS RSS. */
    }

    requirement <'REQ-IDWR-5'> singleBackboneZeroRetokAndCalibrationGate : 'KontinuumInvariant' {
        doc /* Per ADR-0013 Inward Convergence, core IDWR MUST share the base
             * model's exact Qwen BPE tokenizer (`sharedTokenizerWithBase == true`,
             * zero re-tokenization) and introduce zero foreign encoder operator
             * stacks (`extraEncoderStacks == 0`, rejecting dual-model ModernBERT
             * fragmentation on Apple Silicon Unified Memory). Quantized
             * `OpenJev-4B` (`Q4_0`/`Q2T`/`PTQ1_0`) MUST pass Brier calibration
             * (`brierDeltaMilli <= maxBrierDeltaMilli`, <= 15 milli-Brier) before
             * Phase 1 single-host admission alongside the `Qwen4-35B-A3B` base model. */
    }

    requirement <'REQ-IDWR-6'> splitDepthEarlyExitAndPredictivePrefetch : 'KontinuumInvariant' {
        doc /* Single-backbone `OpenJev-4B` MUST support zero-recompute split-depth
             * early exit via `kont_slice_plan_t` (`0 < probeLayer < totalLayers`):
             * early exit is admitted ONLY when calibrated (`brierDeltaMilli <= 15`),
             * `chosenSlot != 0`, `confidenceMilli >= tauEarlyExitMilli`, and
             * `marginMilli >= tauMarginMilli`; on continuation, execution MUST resume
             * strictly at `resumeStartLayer == probeLayer` (zero wasted recompute).
             * Asynchronous E-core `F_RDADVISE` cold-expert prefetch MUST be bounded
             * (`prefetchMb <= 512`) and suppressed when `stage0ShortCircuit` or
             * `slabAlreadyWarm` holds. */
    }

    // =========================================================================
    // Executable Contract Definitions & Admission Predicates
    // =========================================================================

    part def DecisionWavePrimitiveContract {
        attribute numOptions : Integer;
        attribute persistentKvBytes : Integer;
        attribute writebackBytes : Integer;
        attribute permutationEquivariant : Boolean;
    }

    calc def DecisionWavePrimitiveAdmitted {
        in c : DecisionWavePrimitiveContract;
        return ok : Boolean =
            (c.numOptions >= 2) and
            (c.numOptions <= 20) and
            (c.persistentKvBytes == 0) and
            (c.writebackBytes > 0) and
            (c.writebackBytes <= 128) and
            c.permutationEquivariant;
    }

    part def EscapeAndHysteresisContract {
        attribute hasNullSentinelOpt0 : Boolean;
        attribute chosenSlot : Integer;
        attribute confidenceMilli : Integer;
        attribute tauEscapeMilli : Integer;
        attribute escapedToAbductive : Boolean;
        attribute tauUpMilli : Integer;
        attribute tauDownMilli : Integer;
        attribute clauseOpen : Boolean;
        attribute downshiftRequested : Boolean;
        attribute downshiftAllowed : Boolean;
    }

    calc def EscapeAndHysteresisAdmitted {
        in c : EscapeAndHysteresisContract;
        return ok : Boolean =
            c.hasNullSentinelOpt0 and
            (((c.chosenSlot == 0) or (c.confidenceMilli < c.tauEscapeMilli)) implies c.escapedToAbductive) and
            (c.tauUpMilli > c.tauDownMilli) and
            ((c.clauseOpen and c.downshiftRequested) implies (not c.downshiftAllowed));
    }

    part def CustodyAndCalibrationContract {
        attribute audit0Ulp : Boolean;
        attribute semanticGearShift : Boolean;
        attribute witnessFrameBytes : Integer;
        attribute replayUsesRecordedWitness : Boolean;
        attribute sharedTokenizerWithBase : Boolean;
        attribute extraEncoderStacks : Integer;
        attribute brierDeltaMilli : Integer;
        attribute maxBrierDeltaMilli : Integer;
        attribute singleHostAdmitted : Boolean;
    }

    calc def CustodyAndCalibrationAdmitted {
        in c : CustodyAndCalibrationContract;
        return ok : Boolean =
            ((c.audit0Ulp and c.semanticGearShift) implies
                ((c.witnessFrameBytes == 8) and c.replayUsesRecordedWitness)) and
            c.sharedTokenizerWithBase and
            (c.extraEncoderStacks == 0) and
            (c.singleHostAdmitted implies (c.brierDeltaMilli <= c.maxBrierDeltaMilli));
    }

    part def SplitDepthAndPrefetchContract {
        attribute probeLayer : Integer;
        attribute totalLayers : Integer;
        attribute resumeStartLayer : Integer;
        attribute chosenSlot : Integer;
        attribute confidenceMilli : Integer;
        attribute tauEarlyExitMilli : Integer;
        attribute marginMilli : Integer;
        attribute tauMarginMilli : Integer;
        attribute brierDeltaMilli : Integer;
        attribute earlyExitTaken : Boolean;
        attribute stage0ShortCircuit : Boolean;
        attribute slabAlreadyWarm : Boolean;
        attribute prefetchIssued : Boolean;
        attribute prefetchMb : Integer;
    }

    calc def SplitDepthAndPrefetchAdmitted {
        in c : SplitDepthAndPrefetchContract;
        return ok : Boolean =
            (c.probeLayer > 0) and
            (c.probeLayer < c.totalLayers) and
            (c.earlyExitTaken implies (
                (c.chosenSlot != 0) and
                (c.brierDeltaMilli <= 15) and
                (c.confidenceMilli >= c.tauEarlyExitMilli) and
                (c.marginMilli >= c.tauMarginMilli)
            )) and
            ((not c.earlyExitTaken) implies (c.resumeStartLayer == c.probeLayer)) and
            (c.prefetchIssued implies (
                (not c.stage0ShortCircuit) and
                (not c.slabAlreadyWarm) and
                (c.prefetchMb > 0) and
                (c.prefetchMb <= 512)
            ));
    }

    // =========================================================================
    // Admitted Witnesses
    // =========================================================================

    part admittedOpenJev12OptCompactWave : DecisionWavePrimitiveContract {
        attribute :>> numOptions = 12;
        attribute :>> persistentKvBytes = 0;
        attribute :>> writebackBytes = 64;
        attribute :>> permutationEquivariant = true;
    }

    part admittedNullSentinelEscapeAndClauseLock : EscapeAndHysteresisContract {
        attribute :>> hasNullSentinelOpt0 = true;
        attribute :>> chosenSlot = 0;
        attribute :>> confidenceMilli = 810;
        attribute :>> tauEscapeMilli = 550;
        attribute :>> escapedToAbductive = true;
        attribute :>> tauUpMilli = 750;
        attribute :>> tauDownMilli = 550;
        attribute :>> clauseOpen = true;
        attribute :>> downshiftRequested = true;
        attribute :>> downshiftAllowed = false;
    }

    part admittedSingleBackboneAudit0UlpCalibrated : CustodyAndCalibrationContract {
        attribute :>> audit0Ulp = true;
        attribute :>> semanticGearShift = true;
        attribute :>> witnessFrameBytes = 8;
        attribute :>> replayUsesRecordedWitness = true;
        attribute :>> sharedTokenizerWithBase = true;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> maxBrierDeltaMilli = 15;
        attribute :>> singleHostAdmitted = true;
    }

    part admittedEarlyExitL12AndBoundedPrefetch : SplitDepthAndPrefetchContract {
        attribute :>> probeLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> resumeStartLayer = 12;
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 920;
        attribute :>> tauEarlyExitMilli = 880;
        attribute :>> marginMilli = 340;
        attribute :>> tauMarginMilli = 250;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> earlyExitTaken = true;
        attribute :>> stage0ShortCircuit = false;
        attribute :>> slabAlreadyWarm = false;
        attribute :>> prefetchIssued = true;
        attribute :>> prefetchMb = 256;
    }

    // =========================================================================
    // Rejected Adversarial Negative Mutants
    // =========================================================================

    part rejectedWritebackOver128B : DecisionWavePrimitiveContract {
        attribute :>> numOptions = 12;
        attribute :>> persistentKvBytes = 0;
        attribute :>> writebackBytes = 65536; // MUTANT_IDWR_FULL_VOCAB_LOGITS_COPY
        attribute :>> permutationEquivariant = true;
    }

    part rejectedOptionBranchesLeakKv : DecisionWavePrimitiveContract {
        attribute :>> numOptions = 8;
        attribute :>> persistentKvBytes = 131072; // MUTANT_IDWR_PERSIST_OPTION_KV
        attribute :>> writebackBytes = 48;
        attribute :>> permutationEquivariant = true;
    }

    part rejectedMissingNullSentinel : EscapeAndHysteresisContract {
        attribute :>> hasNullSentinelOpt0 = false; // MUTANT_IDWR_DROP_OPT0_SENTINEL
        attribute :>> chosenSlot = 1;
        attribute :>> confidenceMilli = 900;
        attribute :>> tauEscapeMilli = 550;
        attribute :>> escapedToAbductive = false;
        attribute :>> tauUpMilli = 750;
        attribute :>> tauDownMilli = 550;
        attribute :>> clauseOpen = false;
        attribute :>> downshiftRequested = false;
        attribute :>> downshiftAllowed = true;
    }

    part rejectedChatteringInvertedHysteresis : EscapeAndHysteresisContract {
        attribute :>> hasNullSentinelOpt0 = true;
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 800;
        attribute :>> tauEscapeMilli = 550;
        attribute :>> escapedToAbductive = false;
        attribute :>> tauUpMilli = 500;
        attribute :>> tauDownMilli = 700; // MUTANT_IDWR_INVERTED_HYSTERESIS
        attribute :>> clauseOpen = false;
        attribute :>> downshiftRequested = false;
        attribute :>> downshiftAllowed = true;
    }

    part rejectedDownshiftMidClause : EscapeAndHysteresisContract {
        attribute :>> hasNullSentinelOpt0 = true;
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 800;
        attribute :>> tauEscapeMilli = 550;
        attribute :>> escapedToAbductive = false;
        attribute :>> tauUpMilli = 750;
        attribute :>> tauDownMilli = 550;
        attribute :>> clauseOpen = true;
        attribute :>> downshiftRequested = true;
        attribute :>> downshiftAllowed = true; // MUTANT_IDWR_BREAK_CLAUSE_LOCK
    }

    part rejectedAudit0UlpResamplesMmap : CustodyAndCalibrationContract {
        attribute :>> audit0Ulp = true;
        attribute :>> semanticGearShift = true;
        attribute :>> witnessFrameBytes = 8;
        attribute :>> replayUsesRecordedWitness = false; // MUTANT_IDWR_NONDET_REPLAY
        attribute :>> sharedTokenizerWithBase = true;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> maxBrierDeltaMilli = 15;
        attribute :>> singleHostAdmitted = true;
    }

    part rejectedForeignSecondTokenizerStack : CustodyAndCalibrationContract {
        attribute :>> audit0Ulp = false;
        attribute :>> semanticGearShift = false;
        attribute :>> witnessFrameBytes = 0;
        attribute :>> replayUsesRecordedWitness = true;
        attribute :>> sharedTokenizerWithBase = false; // MUTANT_IDWR_SECOND_TOKENIZER_STACK
        attribute :>> extraEncoderStacks = 1;
        attribute :>> brierDeltaMilli = 5;
        attribute :>> maxBrierDeltaMilli = 15;
        attribute :>> singleHostAdmitted = true;
    }

    part rejectedUncalibrated1BitDecisionHead : CustodyAndCalibrationContract {
        attribute :>> audit0Ulp = false;
        attribute :>> semanticGearShift = false;
        attribute :>> witnessFrameBytes = 0;
        attribute :>> replayUsesRecordedWitness = true;
        attribute :>> sharedTokenizerWithBase = true;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> brierDeltaMilli = 42; // MUTANT_IDWR_COLLAPSED_BRIER_CALIBRATION
        attribute :>> maxBrierDeltaMilli = 15;
        attribute :>> singleHostAdmitted = true;
    }

    part rejectedEarlyExitLowMargin : SplitDepthAndPrefetchContract {
        attribute :>> probeLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> resumeStartLayer = 12;
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 910;
        attribute :>> tauEarlyExitMilli = 880;
        attribute :>> marginMilli = 80; // MUTANT_IDWR_EE_IGNORE_MARGIN
        attribute :>> tauMarginMilli = 250;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> earlyExitTaken = true;
        attribute :>> stage0ShortCircuit = false;
        attribute :>> slabAlreadyWarm = true;
        attribute :>> prefetchIssued = false;
        attribute :>> prefetchMb = 0;
    }

    part rejectedEarlyExitWastesPrefixWork : SplitDepthAndPrefetchContract {
        attribute :>> probeLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> resumeStartLayer = 0; // MUTANT_IDWR_EE_RECOMPUTE_FROM_ZERO
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 620;
        attribute :>> tauEarlyExitMilli = 880;
        attribute :>> marginMilli = 110;
        attribute :>> tauMarginMilli = 250;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> earlyExitTaken = false;
        attribute :>> stage0ShortCircuit = false;
        attribute :>> slabAlreadyWarm = true;
        attribute :>> prefetchIssued = false;
        attribute :>> prefetchMb = 0;
    }

    part rejectedEarlyExitIgnoresOpt0 : SplitDepthAndPrefetchContract {
        attribute :>> probeLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> resumeStartLayer = 12;
        attribute :>> chosenSlot = 0; // MUTANT_IDWR_EE_IGNORE_OPT0
        attribute :>> confidenceMilli = 950;
        attribute :>> tauEarlyExitMilli = 880;
        attribute :>> marginMilli = 500;
        attribute :>> tauMarginMilli = 250;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> earlyExitTaken = true;
        attribute :>> stage0ShortCircuit = false;
        attribute :>> slabAlreadyWarm = true;
        attribute :>> prefetchIssued = false;
        attribute :>> prefetchMb = 0;
    }

    part rejectedPrefetchExceeds512MbFloor : SplitDepthAndPrefetchContract {
        attribute :>> probeLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> resumeStartLayer = 12;
        attribute :>> chosenSlot = 2;
        attribute :>> confidenceMilli = 920;
        attribute :>> tauEarlyExitMilli = 880;
        attribute :>> marginMilli = 340;
        attribute :>> tauMarginMilli = 250;
        attribute :>> brierDeltaMilli = 8;
        attribute :>> earlyExitTaken = true;
        attribute :>> stage0ShortCircuit = false;
        attribute :>> slabAlreadyWarm = false;
        attribute :>> prefetchIssued = true;
        attribute :>> prefetchMb = 2048; // MUTANT_IDWR_PREFETCH_UNBOUNDED_FLOOR
    }

    calc def Audit {
        return ok : Boolean =
            DecisionWavePrimitiveAdmitted(admittedOpenJev12OptCompactWave) and
            EscapeAndHysteresisAdmitted(admittedNullSentinelEscapeAndClauseLock) and
            CustodyAndCalibrationAdmitted(admittedSingleBackboneAudit0UlpCalibrated) and
            SplitDepthAndPrefetchAdmitted(admittedEarlyExitL12AndBoundedPrefetch) and
            not DecisionWavePrimitiveAdmitted(rejectedWritebackOver128B) and
            not DecisionWavePrimitiveAdmitted(rejectedOptionBranchesLeakKv) and
            not EscapeAndHysteresisAdmitted(rejectedMissingNullSentinel) and
            not EscapeAndHysteresisAdmitted(rejectedChatteringInvertedHysteresis) and
            not EscapeAndHysteresisAdmitted(rejectedDownshiftMidClause) and
            not CustodyAndCalibrationAdmitted(rejectedAudit0UlpResamplesMmap) and
            not CustodyAndCalibrationAdmitted(rejectedForeignSecondTokenizerStack) and
            not CustodyAndCalibrationAdmitted(rejectedUncalibrated1BitDecisionHead) and
            not SplitDepthAndPrefetchAdmitted(rejectedEarlyExitLowMargin) and
            not SplitDepthAndPrefetchAdmitted(rejectedEarlyExitWastesPrefixWork) and
            not SplitDepthAndPrefetchAdmitted(rejectedEarlyExitIgnoresOpt0) and
            not SplitDepthAndPrefetchAdmitted(rejectedPrefetchExceeds512MbFloor);
    }
}
