/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Parametric Contract for Epistemic Shared-Only Bypass
 * (`K_eff = 0`), Wave-Local Hot-Set Cold-Tail Consolidation (`ExFold-2`), and
 * Semantic Entropy-Adaptive OOPP-2 Survival Control (`REQ-EMMU-62..63`).
 */

package KontinuumEmmuEpistemicBypassExfold {
    private import ScalarValues::*;

    requirement <'REQ-EMMU-62'> EpistemicSharedBypassAndHotTailExfoldReq {
        doc /* Non-protected low-surprisal tokens MAY bypass Sparse MoE (K_eff = 0,
               Shared-Expert + Residual only) while Protected Spine, Sink, and
               Local-Tail tokens MUST remain strictly immune (K_eff >= K_min_protected).
               Wave-local ExFold-2 cold-tail consolidation MUST fold only un-protected
               cold experts into distinct already-hot experts under bounded fan-in,
               guaranteeing monotonic DRAM expert-fetch reduction with zero new loads. */
    }

    requirement <'REQ-EMMU-63'> ParallelCoalescerAndEntropyAdaptiveOoppReq {
        doc /* Single-threadgroup GPU coalescing MUST compute expert offsets via
               parallel prefix-sum across all threadgroup lanes, paired with a
               semantic entropy-adaptive OOPP-2 survival controller that expands
               token retention for high-surprisal reasoning waves while compacting
               low-surprisal bulk context above the hard survival floor. */
    }

    part def EpistemicBypassProfile {
        attribute nExperts : Integer = 256;
        attribute coldTailMax : Integer = 2;
        attribute minHotTokens : Integer = 8;
        attribute maxFanin : Integer = 4;
        attribute rawUniqueExperts : Integer = 248;
        attribute foldedUniqueExperts : Integer = 124;
        attribute kMinProtected : Integer = 2;
        attribute kMax : Integer = 8;
    }

    part def EntropyAdaptiveOoppProfile {
        attribute minSurvivalBps : Integer = 2500;
        attribute maxSurvivalBps : Integer = 10000;
        attribute hardFloorBps : Integer = 1500;
        attribute lowSurprisalBps : Integer = 1500;
        attribute highSurprisalBps : Integer = 9000;
        attribute coalescerSramBytes : Integer = 12288;
        attribute halfCoreSramCap : Integer = 16384;
    }

    part bypProf : EpistemicBypassProfile;
    part adpProf : EntropyAdaptiveOoppProfile;

    calc def Audit {
        return ok : Boolean =
            (bypProf.kMinProtected >= 1) and
            (bypProf.kMinProtected <= bypProf.kMax) and
            (bypProf.coldTailMax >= 1) and
            (bypProf.minHotTokens > bypProf.coldTailMax) and
            (bypProf.maxFanin >= 1) and
            (bypProf.maxFanin <= 8) and
            (bypProf.foldedUniqueExperts <= bypProf.rawUniqueExperts) and
            (bypProf.rawUniqueExperts <= bypProf.nExperts) and
            (adpProf.minSurvivalBps >= adpProf.hardFloorBps) and
            (adpProf.maxSurvivalBps <= 10000) and
            (adpProf.minSurvivalBps <= adpProf.maxSurvivalBps) and
            (adpProf.coalescerSramBytes <= adpProf.halfCoreSramCap);
    }
}
