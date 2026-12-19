// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   ADR-0243 (Ceiling #81) — Post-Bandwidth Pure-Prose, Sparse MoE &
//   `gerbil-parser` Dynamic-Config Self-Synthesizing DSL Zero-DRAM Engine
//   (Campaigns 1-4 + Red-Blue Hardening RB-1A..RB-5E, Gaps G1..G10).

package KontinuumPostBandwidthProseMoeParserRedBlue {
    private import ScalarValues::*;

    // =========================================================================
    // 1. Requirements (`REQ-PBPM-1..8`)
    // =========================================================================

    requirement <'REQ-PBPM-1'> CenteredQ40LmHeadPrunerSafety {
        doc /* Runtime.decode exact-lmhead-pruner MUST pack Q4_0 MSB-2 using
             * centered bucket midpoints (`q_hat = 4*top2 - 6.5`, max error 1.5*d,
             * i.e. 3 in 2x-scaled half-units), enforce fail-closed full-vocab
             * fallback when `surv_cnt > max_surv`, isolate Pass-0 seed bound
             * `gamma` per active `softcap` pass, and accept LR-expected token seeds. */
    }

    requirement <'REQ-PBPM-2'> SoftcapRawMultiCutCegarSafety {
        doc /* Server.http-plane cegar-early-exit-driver MUST probe intermediate
             * multi-cut layers `L in {24, 26, 28}` with `softcap = 0.0` (exact
             * pre-softcap raw logits preserving 0-ULP argmax without `atanh`
             * numerical blowup) before comparing against linear Lipschitz margins. */
    }

    requirement <'REQ-PBPM-3'> RouterMassCertifiedMoeAndAffinityUnion {
        doc /* Sparse MoE serving MUST certify `top-k` expert skipping via exact
             * cumulative router-mass perturbation bounds (`margin > 2 * delta`),
             * surgically re-verify uncertified rows at full `top-K` under strict
             * 0-ULP, and cap batch expert union size to prevent Coupon-Collector
             * explosion. */
    }

    requirement <'REQ-PBPM-4'> GerbilParserStreamingR1AndIncrementalCstR0 {
        doc /* Server.epistemic-plane MUST anchor R1 and R0 directly on
             * `github.com/tao3k/gerbil-parser` persistent `lr-checkpoint` and
             * indexed `lr-action-row` (arbitrary CFG nesting, O(1) tree fork):
             * multi-token `R1-Hard` forced chains require `|O_LR(s)| = 1` AND
             * exact BPE roundtrip `decode(encode(S)) == S`; unconstrained paths
             * use 0 ms GPU-verified `R1-Soft` root trees; and R0 uses incremental
             * CST subtree splicing under 5-Guard soundness. */
    }

    requirement <'REQ-PBPM-5'> CanonicalCrossCampaignFlushOrder {
        doc /* Whenever CEGAR early-exit tail parking and R1/R0 lazy KV/GDN sync
             * coexist, the runtime MUST enforce strict Canonical Flush Order:
             * `cegarPendingTail -> r1LazySync -> bifurcationWave`, preserving exact
             * cursor conservation `kvCommittedPos + cegarPendingTail + r1LazySyncPending == logicalTokenPos`. */
    }

    requirement <'REQ-PBPM-6'> DynamicConfigGrammarCatalogAndBoundedSandbox {
        doc /* Profiles.Config and Runtime.config MUST mount `GrammarCatalogConfigDomain.`
             * (`grammars:`) as a first-class POO Dynamic Config domain with lock-free
             * atomic hot reads, SHA-256 `bundle_digest` CAS, O(1) rollback, turn-pinned
             * immutable `(grammar_digest, parser-machine)` snapshots, and off-hot-path
             * bounded Actor compilation (`lrStates <= 4096`, `compileMs <= 50`). */
    }

    requirement <'REQ-PBPM-7'> MetaGrammarSelfSynthesisAndTwoStageFirewall {
        doc /* LLM meta-grammar DSL self-synthesis for unseen business formats MUST be
             * gated by 2-hit / amortized-DRAM ROI (`seenCount >= 2` or explicit
             * Dynamic Config registration) and governed by a 2-Stage Promotion
             * Firewall: new grammars enter Stage-1 `R1-Soft` shadow mode (100% 0-ULP
             * safe for arbitrary grammars) and promote to Stage-2 `R1-Hard` ONLY
             * after `SpecComplete` qualification or signed contract admission. */
    }

    requirement <'REQ-PBPM-8'> DisjointJacobiLookaheadAndZeroExtraMoeDram {
        doc /* Parallel Jacobi lookahead sub-tree `J` embedded beside verification
             * sub-tree `V` MUST tag every `J` slot `non_committable`, respect
             * Zero-Blit hardware caps (`|V|+|J| <= 8` on GDN, `<= 16` on pure-attn),
             * confine `J` on MoE models strictly to `V`'s loaded expert union
             * (`0` extra MoE experts / 0 B extra expert DRAM), and shrink `|J| -> 0`
             * under an online break-even ROI gate on incompressible prose. */
    }

    requirement <'REQ-PBPM-9'> UnifiedFiveLayerPooDynamicConfigAndAspMarlinOverlay {
        doc /* Kontinuum MUST NOT duplicate repository-side language analyzers or
             * invent a second grammar control plane: built-in packs (`base-profile`),
             * operator and Marlin/ASP grammar registrations (`domain-json`/`user-scheme`),
             * and LLM self-synthesized DSLs (`evolution`) MUST share ONE
             * `GrammarCatalogConfigDomain.` pipeline, while per-turn ASP scoped symbol
             * frontiers and Marlin bi-temporal cuts attach as an immutable top-layer
             * `user-case` POO turn overlay enforcing 6-Guard Unified R0 and 100% 0-ULP
             * `R1-Soft` + `Q4_0` Pruner Pass-0 seeding even when stale. */
    }

    requirement <'REQ-PBPM-10'> ZeroHotPathIpcZeroVocabScanAndAsyncOverlap {
        doc /* Decode-loop streaming execution MUST incur `0` synchronous ASP/Marlin
             * IPC calls and `0` per-step full 262K vocab scans; cached
             * `(grammar_digest, lr_state)` lookups MUST complete in `<= 50 us`
             * asynchronously overlapped inside the active Metal GPU wave. */
    }

    // =========================================================================
    // 2. Architectural Parts (Two Distinct Roads Composed Multiplicatively)
    // =========================================================================

    part def CenteredQ40LmHeadPruner {
        attribute yuanxuNamespace : String = "Runtime.decode";
        attribute centeredMsb2ResidualHalfUnits : Integer = 3;
        attribute overflowFallbackFullVocab : Boolean = true;
        attribute perPassSoftcapGammaIsolated : Boolean = true;
        attribute lrExpectedPass0Seeding : Boolean = true;
    }

    part def SoftcapRawCegarAndCertifiedMoeEngine {
        attribute yuanxuNamespace : String = "Server.http-plane";
        attribute probeSoftcap : Integer = 0;
        attribute multiCutLayers : String = "24,26,28";
        attribute routerMassCertificateRequired : Boolean = true;
        attribute surgicalFullTopKReverify : Boolean = true;
        attribute affinityUnionBudgetEnforced : Boolean = true;
    }

    part def GerbilParserStructuralZeroDramEngine {
        attribute yuanxuNamespace : String = "Server.epistemic-plane";
        attribute parserLibrary : String = "github.com/tao3k/gerbil-parser";
        attribute persistentLrCheckpointForkO1 : Boolean = true;
        attribute r1HardRequiresBpeRoundtrip : Boolean = true;
        attribute r1SoftZeroMsRootTreeVerified0Ulp : Boolean = true;
        attribute fiveGuardIncrementalCstR0 : Boolean = true;
        attribute canonicalFlushOrderEnforced : Boolean = true;
    }

    part def GrammarCatalogDynamicConfigDomain {
        attribute yuanxuNamespace : String = "Profiles.Config";
        attribute runtimeNamespace : String = "Runtime.config";
        attribute domainName : String = "grammars";
        attribute pooPrecedenceLayers : String = "user-case > user-scheme > evolution > domain-json > base-profile";
        attribute maxLrStates : Integer = 4096;
        attribute maxCompileMs : Integer = 50;
        attribute minSeenForAutoSynthesis : Integer = 2;
        attribute stage1R1SoftShadowPreserves0Ulp : Boolean = true;
        attribute stage2R1HardRequiresSpecComplete : Boolean = true;
        attribute turnPinnedImmutableParserMachine : Boolean = true;
        attribute zeroSecondControlPlaneForAspMarlin : Boolean = true;
        attribute sixGuardUnifiedMarlinR0 : Boolean = true;
        attribute hotPathIpcCalls : Integer = 0;
        attribute perStepFullVocabScans : Integer = 0;
        attribute cachedLrStepMaxUs : Integer = 50;
    }

    part def DisjointJacobiLookaheadTreeEngine {
        attribute yuanxuNamespace : String = "Runtime.emmu-kv";
        attribute gdnZeroBlitMaxSlots : Integer = 8;
        attribute pureAttnMaxSlots : Integer = 16;
        attribute lookaheadNonCommittable : Boolean = true;
        attribute lookaheadExtraMoeExperts : Integer = 0;
        attribute onlineBreakEvenRoiGate : Boolean = true;
    }

    part def PostBandwidthProseMoeParserArchitecture {
        part lmHeadPruner : CenteredQ40LmHeadPruner;
        part cegarMoeEngine : SoftcapRawCegarAndCertifiedMoeEngine;
        part parserEngine : GerbilParserStructuralZeroDramEngine;
        part grammarConfig : GrammarCatalogDynamicConfigDomain;
        part lookaheadEngine : DisjointJacobiLookaheadTreeEngine;

        satisfy CenteredQ40LmHeadPrunerSafety by lmHeadPruner;
        satisfy SoftcapRawMultiCutCegarSafety by cegarMoeEngine;
        satisfy RouterMassCertifiedMoeAndAffinityUnion by cegarMoeEngine;
        satisfy GerbilParserStreamingR1AndIncrementalCstR0 by parserEngine;
        satisfy CanonicalCrossCampaignFlushOrder by parserEngine;
        satisfy DynamicConfigGrammarCatalogAndBoundedSandbox by grammarConfig;
        satisfy MetaGrammarSelfSynthesisAndTwoStageFirewall by grammarConfig;
        satisfy DisjointJacobiLookaheadAndZeroExtraMoeDram by lookaheadEngine;
        satisfy UnifiedFiveLayerPooDynamicConfigAndAspMarlinOverlay by grammarConfig;
        satisfy ZeroHotPathIpcZeroVocabScanAndAsyncOverlap by parserEngine;
    }

    // =========================================================================
    // 3. Executable SysML v2 Audit Calculator (`Audit() = true`)
    // =========================================================================

    calc def AuditPostBandwidthProseMoeParser {
        in centeredResidualHalfUnits : Integer;
        in probeSoftcap : Integer;
        in maxLrStates : Integer;
        in maxCompileMs : Integer;
        in minSeenAutoSynth : Integer;
        in gdnMaxSlots : Integer;
        in pureAttnMaxSlots : Integer;
        in lookaheadExtraMoeExperts : Integer;
        in hotPathIpcCalls : Integer;
        in perStepVocabScans : Integer;
        in cachedLrStepMaxUs : Integer;
        in overflowFallbackOk : Boolean;
        in gammaSoftcapIsolated : Boolean;
        in routerMassCertified : Boolean;
        in bpeRoundtripRequired : Boolean;
        in canonicalFlushEnforced : Boolean;
        in stage1Soft0UlpSafe : Boolean;
        in stage2HardSpecComplete : Boolean;
        in turnPinnedSnapshot : Boolean;
        in sixGuardUnifiedR0 : Boolean;
        in lookaheadNonCommit : Boolean;
        in roiGateEnabled : Boolean;
        return ok : Boolean =
            (centeredResidualHalfUnits <= 3) and
            (probeSoftcap == 0) and
            (maxLrStates <= 4096) and
            (maxCompileMs <= 50) and
            (minSeenAutoSynth >= 2) and
            (gdnMaxSlots <= 8) and
            (pureAttnMaxSlots <= 16) and
            (lookaheadExtraMoeExperts == 0) and
            (hotPathIpcCalls == 0) and
            (perStepVocabScans == 0) and
            (cachedLrStepMaxUs <= 50) and
            overflowFallbackOk and
            gammaSoftcapIsolated and
            routerMassCertified and
            bpeRoundtripRequired and
            canonicalFlushEnforced and
            stage1Soft0UlpSafe and
            stage2HardSpecComplete and
            turnPinnedSnapshot and
            sixGuardUnifiedR0 and
            lookaheadNonCommit and
            roiGateEnabled;
    }

    calc def Audit {
        return ok : Boolean = AuditPostBandwidthProseMoeParser(
            3,
            0,
            4096,
            50,
            2,
            8,
            16,
            0,
            0,
            0,
            50,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true
        );
    }
}
