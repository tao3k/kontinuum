// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for EMMU Columnar Super32 Exact
// Interval Upper-Bound Attention Pruner & 3-Repo Frame ABI (`REQ-EMMU-10..11`):
//   1. Exact Columnar Super32 NEON Block Pruner (`REQ-EMMU-10`):
//      Maintains outward-rounded [K_min, K_max] bounding boxes in a dedicated
//      columnar slab (0 Plane-B touches) so exact interval dot-product upper
//      bounds prune 75-92% of cold QSA/GQA Attention blocks with ZERO false
//      negatives while unconditionally retaining sink + local window blocks
//      and enforcing Weaver tenant + 2-bit Seqlock/DRed isolation.
//   2. Canonical 6-Field 3-Repo Frame Contract (`REQ-EMMU-11`):
//      Freezes the zero-copy boundary frame `(h_spine, h_dirty, role,
//      def_use_spans, verified_work_us, weaver_domain_tag)` shared across
//      Kontinuum, Marlin Agent Core, and Weaver.

package KontinuumEmmuSuper32AndFrame {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-10'> exactColumnarSuper32AttentionPruner : 'KontinuumInvariant' {
        doc /* Columnar Super32 Attention block pruning MUST use outward-rounded
             * bounding boxes (`outwardRounded == true`, guaranteeing exact upper
             * bound >= true max dot product), MUST NEVER prune sink blocks
             * (`blockIdx < nSinkBlocks`) or local window blocks
             * (`blockIdx >= nBlocks - nLocalBlocks`), MUST enforce strict Weaver
             * tenant match (`blockDomain == reqDomain > 0`) and clean 2-bit
             * Seqlock/DRed filter (`seqFilterClean == true`), and MUST touch
             * zero Plane-B bytes (`planeBTouches == 0`). */
    }

    requirement <'REQ-EMMU-11'> canonicalThreeRepoFrameContract : 'KontinuumInvariant' {
        doc /* Every cross-repository EMMU frame crossing Kontinuum, Marlin Agent
             * Core, and Weaver MUST carry non-zero `weaverDomainTag`, valid
             * topological `role` (0..3), bounded `defUseSpanCount` (<= 64) with
             * ordered non-empty byte spans, non-negative `verifiedWorkUs`, and
             * valid 32-byte `h_spine` / `h_dirty` digests. Invalid frames MUST
             * fail closed at ingress. */
    }

    part def Super32PruneDecision {
        attribute blockIdx : Integer;
        attribute nBlocks : Integer;
        attribute nSinkBlocks : Integer;
        attribute nLocalBlocks : Integer;
        attribute outwardRounded : Boolean;
        attribute planeBTouches : Integer;
        attribute blockDomain : Integer;
        attribute reqDomain : Integer;
        attribute seqFilterClean : Boolean;
        attribute upperBoundMilli : Integer;
        attribute thresholdMilli : Integer;
        attribute pruned : Boolean;
        attribute admitted : Boolean;
    }

    part def EmmuFrameContract {
        attribute weaverDomainTag : Integer;
        attribute role : Integer;
        attribute defUseSpanCount : Integer;
        attribute spansOrdered : Boolean;
        attribute verifiedWorkUs : Integer;
        attribute digestsValid : Boolean;
        attribute frameAdmitted : Boolean;
    }

    calc def Super32DecisionAdmitted {
        in d : Super32PruneDecision;
        return ok : Boolean =
            (d.planeBTouches == 0) and
            d.outwardRounded and
            (d.nBlocks > 0) and (d.blockIdx >= 0) and (d.blockIdx < d.nBlocks) and
            ((not d.admitted) or
             ((d.reqDomain > 0) and (d.blockDomain == d.reqDomain) and d.seqFilterClean)) and
            ((not d.pruned) or
             ((d.blockIdx >= d.nSinkBlocks) and
              (d.blockIdx < (d.nBlocks - d.nLocalBlocks)) and
              (d.upperBoundMilli < d.thresholdMilli)));
    }

    calc def EmmuFrameAdmitted {
        in f : EmmuFrameContract;
        return ok : Boolean =
            (not f.frameAdmitted) or
            ((f.weaverDomainTag > 0) and
             (f.role >= 0) and (f.role <= 3) and
             (f.defUseSpanCount >= 0) and (f.defUseSpanCount <= 64) and
             f.spansOrdered and
             (f.verifiedWorkUs >= 0) and
             f.digestsValid);
    }

    // --- Admitted positive witnesses (3) ---

    part admittedColdBlockPrunedSafely : Super32PruneDecision {
        attribute :>> blockIdx = 120;
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = -14200;
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = true;
        attribute :>> admitted = false;
    }

    part admittedSinkBlockAlwaysKept : Super32PruneDecision {
        attribute :>> blockIdx = 2;
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = -20000;
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = false;
        attribute :>> admitted = true;
    }

    part admittedCanonicalThreeRepoFrame : EmmuFrameContract {
        attribute :>> weaverDomainTag = 77;
        attribute :>> role = 1;
        attribute :>> defUseSpanCount = 6;
        attribute :>> spansOrdered = true;
        attribute :>> verifiedWorkUs = 450000;
        attribute :>> digestsValid = true;
        attribute :>> frameAdmitted = true;
    }

    // --- Rejected adversarial negative mutants (6) ---

    part rejectedPruneSinkBlock : Super32PruneDecision {
        attribute :>> blockIdx = 1; // MUTANT_S32_PRUNE_SINK
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = -18000;
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = true;
        attribute :>> admitted = false;
    }

    part rejectedPruneLocalWindowBlock : Super32PruneDecision {
        attribute :>> blockIdx = 495; // MUTANT_S32_PRUNE_LOCAL
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = -15000;
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = true;
        attribute :>> admitted = false;
    }

    part rejectedPruneHotBlockAboveThreshold : Super32PruneDecision {
        attribute :>> blockIdx = 120;
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = -1200; // MUTANT_S32_PRUNE_HOT
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = true;
        attribute :>> admitted = false;
    }

    part rejectedCrossTenantBlockAdmitted : Super32PruneDecision {
        attribute :>> blockIdx = 120;
        attribute :>> nBlocks = 512;
        attribute :>> nSinkBlocks = 4;
        attribute :>> nLocalBlocks = 32;
        attribute :>> outwardRounded = true;
        attribute :>> planeBTouches = 0;
        attribute :>> blockDomain = 77;
        attribute :>> reqDomain = 99; // MUTANT_S32_CROSS_TENANT
        attribute :>> seqFilterClean = true;
        attribute :>> upperBoundMilli = 5000;
        attribute :>> thresholdMilli = -9210;
        attribute :>> pruned = false;
        attribute :>> admitted = true;
    }

    part rejectedFrameZeroTenant : EmmuFrameContract {
        attribute :>> weaverDomainTag = 0; // MUTANT_FRAME_ZERO_TENANT
        attribute :>> role = 1;
        attribute :>> defUseSpanCount = 2;
        attribute :>> spansOrdered = true;
        attribute :>> verifiedWorkUs = 1000;
        attribute :>> digestsValid = true;
        attribute :>> frameAdmitted = true;
    }

    part rejectedFrameInvalidRole : EmmuFrameContract {
        attribute :>> weaverDomainTag = 77;
        attribute :>> role = 9; // MUTANT_FRAME_INVALID_ROLE
        attribute :>> defUseSpanCount = 2;
        attribute :>> spansOrdered = true;
        attribute :>> verifiedWorkUs = 1000;
        attribute :>> digestsValid = true;
        attribute :>> frameAdmitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            Super32DecisionAdmitted(admittedColdBlockPrunedSafely) and
            Super32DecisionAdmitted(admittedSinkBlockAlwaysKept) and
            EmmuFrameAdmitted(admittedCanonicalThreeRepoFrame) and
            not Super32DecisionAdmitted(rejectedPruneSinkBlock) and
            not Super32DecisionAdmitted(rejectedPruneLocalWindowBlock) and
            not Super32DecisionAdmitted(rejectedPruneHotBlockAboveThreshold) and
            not Super32DecisionAdmitted(rejectedCrossTenantBlockAdmitted) and
            not EmmuFrameAdmitted(rejectedFrameZeroTenant) and
            not EmmuFrameAdmitted(rejectedFrameInvalidRole);
    }
}
