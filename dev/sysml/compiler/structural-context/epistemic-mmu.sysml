// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for EMMU (Epistemic MMU)
// (Rectified Distributed Epistemic Lattice-Continuation EMUU-KV):
//   Formally rectifies the 6-pillar EMUU-KV architecture before C11/Metal
//   implementation, eliminating 5 mathematical/hardware defects:
//     1. Split-Merkle (H_spine / H_dirty) + Scope-Header exact sibling fork
//     2. Dual-plane 64B Read-Plane / 64B Ctrl-Plane SoA (zero false sharing)
//        + SRFI-226 Virtual Capability ID + columnar exact Super32 slab
//     3. GDN per-head spectral contraction gate (rho_{C,h} <= 8 KiB/chunk,
//        replacing broken 96 MB full-WY M_C) + conv1d(k=4) seam & KL gate
//     4. Hybrid O(K) branching stratification (GQA + GDN) + epoch compaction
//        + E-core authoritative DRed with P-core fail-closed one-sided filter
//     5. Apple Silicon portable page-table (zero mandatory 64KB VMM),
//        ADR-0013 single-backbone IDWR (0 foreign encoders), and verified-only
//        Phase 4 Symbolic Escape with deterministic H_spine recall.
//
// Strictly `< 450L`. Authoritatively referenced by
// `docs/40-49-specs/41.01-emmu-core-ontology-cartridge-and-packstore.org` and composes cleanly with
// `KontinuumInlineDecisionWaveRouter` (`REQ-IDWR-1..6`).
package KontinuumEpistemicMmu {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-1'> splitMerkleSpineAndScopedSiblingFork : 'KontinuumInvariant' {
        doc /* Every CST/AST graph node MUST separate `H_spine` (interface/contract
             * addressing key) from `H_dirty` (subtree mutation digest) so leaf
             * implementation edits preserve 100% ancestor spine hits with
             * O(depth) dirty pruning, and sibling nodes under a shared Scope
             * Header MUST fork from an exact Scope-Header GDN checkpoint with
             * block-diagonal GQA isolation (zero cross-sibling leakage). */
    }

    requirement <'REQ-EMMU-2'> dualPlaneCachelineIsolationAndVirtualCap : 'KontinuumInvariant' {
        doc /* Hot EMUU-KV metadata MUST split into two cache-line-isolated
             * 64 B planes (`readPlaneBytes == 64`, `ctrlPlaneBytes == 64`,
             * `seqlockSharedWithMutablePricing == false`) so E-core pricing and
             * drift sweeps never invalidate P-core Seqlock reads. Suspended
             * SRFI-226 continuations MUST hold only ABA-protected virtual
             * capability IDs (`rawGpuPtrInContinuation == false`), and exact
             * `Super32` `K_min/K_max` bounds MUST reside in a dedicated
             * columnar slab (`super32ExactSlabBacked == true`). */
    }

    requirement <'REQ-EMMU-3'> gdnSpectralContractionAndConv1dSeamGate : 'KontinuumInvariant' {
        doc /* Non-prefix GDN reuse MUST NOT materialize per-chunk dense d x d
             * `M_C` transfer matrices (`chunkOperatorBytes <= 8192`). Fast-head
             * reuse MUST be certified by the closed-form spectral contraction
             * bound `rhoMilli <= maxFastRhoMilli` (or exact `scopeHeaderFork`),
             * enforce the causal `conv1d (k=4)` boundary seam repair, and pass
             * the empirical cross-layer KL gate (`empiricalKlMilli <= 15`)
             * before kernel admission. */
    }

    requirement <'REQ-EMMU-4'> hybridStratifiedOkAndSoundDredFilter : 'KontinuumInvariant' {
        doc /* Multi-world exploration over hybrid 75% GDN + 25% GQA models MUST
             * stratify K mutually exclusive branches as O(K) sibling forks from
             * a shared Scope state (`exclusiveGdnStates <= K`, forbidding 2^K
             * GDN blowup), retire resolved choice bits via epoch compaction,
             * and enforce two-level coherence where E-core `DRed` is exact and
             * authoritative (`dredAuthoritative == true`) while P-core's 64-bit
             * digest is strictly a fail-closed one-sided filter
             * (`filterFalseHitPossible == false`). */
    }

    requirement <'REQ-EMMU-5'> portableConvergenceAndVerifiedSymbolicEscape : 'KontinuumInvariant' {
        doc /* Per ADR-0013 and Apple Silicon portability, EMMU (Epistemic MMU) MUST NOT
             * require non-portable 64 KB GPU VMM stitching (`vmmMandatory ==
             * false`) or foreign second encoders (`extraEncoderStacks == 0`).
             * Phase 4 Symbolic Escape (Tensor -> 0-FLOP Ascent tuple + 16 B
             * ghost signature) MUST fire ONLY on externally verified closed
             * milestones confirmed by IDWR `Q_halt` + zero lattice gain, and
             * MUST preserve deterministic `H_spine` exact recall alongside
             * ghost resonance (`deterministicSpineRecallPresent == true`). */
    }

    part def SplitMerkleTopologyContract {
        attribute separateSpineAndDirtyHash : Boolean;
        attribute ancestorSpineHitOnLeafEdit : Boolean;
        attribute dirtyPruningDepthBounded : Boolean;
        attribute scopedSiblingExactFork : Boolean;
        attribute crossSiblingAttnLeak : Boolean;
    }

    part def DualPlaneMemoryContract {
        attribute readPlaneBytes : Integer;
        attribute ctrlPlaneBytes : Integer;
        attribute seqlockSharedWithMutablePricing : Boolean;
        attribute rawGpuPtrInContinuation : Boolean;
        attribute abaEpochChecked : Boolean;
        attribute super32ExactSlabBacked : Boolean;
    }

    part def GdnContractionContract {
        attribute chunkOperatorBytes : Integer;
        attribute maxOperatorBytes : Integer;
        attribute scopeHeaderFork : Boolean;
        attribute rhoMilli : Integer;
        attribute maxFastRhoMilli : Integer;
        attribute conv1dSeamChecked : Boolean;
        attribute empiricalKlMilli : Integer;
        attribute maxKlMilli : Integer;
    }

    part def HybridCoherenceContract {
        attribute choiceBranchCount : Integer;
        attribute exclusiveGdnStates : Integer;
        attribute choiceEpochCompactionEnabled : Boolean;
        attribute dredAuthoritative : Boolean;
        attribute filterFalseHitPossible : Boolean;
    }

    part def PortabilityAndEscapeContract {
        attribute vmmMandatory : Boolean;
        attribute extraEncoderStacks : Integer;
        attribute symbolicEscapeFired : Boolean;
        attribute externallyVerifiedMilestone : Boolean;
        attribute idwrHaltAndZeroGainConfirmed : Boolean;
        attribute deterministicSpineRecallPresent : Boolean;
    }

    calc def SplitMerkleTopologyAdmitted {
        in s : SplitMerkleTopologyContract;
        return ok : Boolean =
            s.separateSpineAndDirtyHash and
            s.ancestorSpineHitOnLeafEdit and
            s.dirtyPruningDepthBounded and
            s.scopedSiblingExactFork and
            (not s.crossSiblingAttnLeak);
    }

    calc def DualPlaneMemoryAdmitted {
        in m : DualPlaneMemoryContract;
        return ok : Boolean =
            (m.readPlaneBytes == 64) and
            (m.ctrlPlaneBytes == 64) and
            (not m.seqlockSharedWithMutablePricing) and
            (not m.rawGpuPtrInContinuation) and
            m.abaEpochChecked and
            m.super32ExactSlabBacked;
    }

    calc def GdnContractionAdmitted {
        in g : GdnContractionContract;
        return ok : Boolean =
            (g.chunkOperatorBytes >= 0) and
            (g.chunkOperatorBytes <= g.maxOperatorBytes) and
            (g.maxOperatorBytes <= 8192) and
            (g.scopeHeaderFork or (g.rhoMilli >= 0 and g.rhoMilli <= g.maxFastRhoMilli)) and
            g.conv1dSeamChecked and
            (g.empiricalKlMilli >= 0) and
            (g.empiricalKlMilli <= g.maxKlMilli) and
            (g.maxKlMilli <= 15);
    }

    calc def HybridCoherenceAdmitted {
        in h : HybridCoherenceContract;
        return ok : Boolean =
            (h.choiceBranchCount >= 1) and
            (h.choiceBranchCount <= 20) and
            (h.exclusiveGdnStates >= 1) and
            (h.exclusiveGdnStates <= h.choiceBranchCount) and
            h.choiceEpochCompactionEnabled and
            h.dredAuthoritative and
            (not h.filterFalseHitPossible);
    }

    calc def PortabilityAndEscapeAdmitted {
        in p : PortabilityAndEscapeContract;
        return ok : Boolean =
            (not p.vmmMandatory) and
            (p.extraEncoderStacks == 0) and
            ((not p.symbolicEscapeFired) or
             (p.externallyVerifiedMilestone and
              p.idwrHaltAndZeroGainConfirmed and
              p.deterministicSpineRecallPresent));
    }

    // --- Admitted positive witnesses (5) ---

    part admittedSplitMerkleScopedFork : SplitMerkleTopologyContract {
        attribute :>> separateSpineAndDirtyHash = true;
        attribute :>> ancestorSpineHitOnLeafEdit = true;
        attribute :>> dirtyPruningDepthBounded = true;
        attribute :>> scopedSiblingExactFork = true;
        attribute :>> crossSiblingAttnLeak = false;
    }

    part admittedDualPlane64BSoa : DualPlaneMemoryContract {
        attribute :>> readPlaneBytes = 64;
        attribute :>> ctrlPlaneBytes = 64;
        attribute :>> seqlockSharedWithMutablePricing = false;
        attribute :>> rawGpuPtrInContinuation = false;
        attribute :>> abaEpochChecked = true;
        attribute :>> super32ExactSlabBacked = true;
    }

    part admittedGdnSpectralFastHeadReuse : GdnContractionContract {
        attribute :>> chunkOperatorBytes = 6144;
        attribute :>> maxOperatorBytes = 8192;
        attribute :>> scopeHeaderFork = false;
        attribute :>> rhoMilli = 8;
        attribute :>> maxFastRhoMilli = 50;
        attribute :>> conv1dSeamChecked = true;
        attribute :>> empiricalKlMilli = 6;
        attribute :>> maxKlMilli = 15;
    }

    part admittedHybrid12BranchStratifiedDred : HybridCoherenceContract {
        attribute :>> choiceBranchCount = 12;
        attribute :>> exclusiveGdnStates = 12;
        attribute :>> choiceEpochCompactionEnabled = true;
        attribute :>> dredAuthoritative = true;
        attribute :>> filterFalseHitPossible = false;
    }

    part admittedPortableVerifiedSymbolicEscape : PortabilityAndEscapeContract {
        attribute :>> vmmMandatory = false;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> symbolicEscapeFired = true;
        attribute :>> externallyVerifiedMilestone = true;
        attribute :>> idwrHaltAndZeroGainConfirmed = true;
        attribute :>> deterministicSpineRecallPresent = true;
    }

    // --- Rejected adversarial negative mutants (12) ---

    part rejectedUnifiedHashCascade : SplitMerkleTopologyContract {
        attribute :>> separateSpineAndDirtyHash = false; // MUTANT_EMMU_UNIFIED_HASH_CASCADE
        attribute :>> ancestorSpineHitOnLeafEdit = false;
        attribute :>> dirtyPruningDepthBounded = true;
        attribute :>> scopedSiblingExactFork = true;
        attribute :>> crossSiblingAttnLeak = false;
    }

    part rejectedSiblingCrossAttnLeak : SplitMerkleTopologyContract {
        attribute :>> separateSpineAndDirtyHash = true;
        attribute :>> ancestorSpineHitOnLeafEdit = true;
        attribute :>> dirtyPruningDepthBounded = true;
        attribute :>> scopedSiblingExactFork = true;
        attribute :>> crossSiblingAttnLeak = true; // MUTANT_EMMU_SIBLING_CROSS_ATTN_LEAK
    }

    part rejectedShared128BFalseSharing : DualPlaneMemoryContract {
        attribute :>> readPlaneBytes = 128;
        attribute :>> ctrlPlaneBytes = 0;
        attribute :>> seqlockSharedWithMutablePricing = true; // MUTANT_EMMU_SHARED_128B_FALSE_SHARING
        attribute :>> rawGpuPtrInContinuation = false;
        attribute :>> abaEpochChecked = true;
        attribute :>> super32ExactSlabBacked = true;
    }

    part rejectedRawGpuPtrInContinuation : DualPlaneMemoryContract {
        attribute :>> readPlaneBytes = 64;
        attribute :>> ctrlPlaneBytes = 64;
        attribute :>> seqlockSharedWithMutablePricing = false;
        attribute :>> rawGpuPtrInContinuation = true; // MUTANT_EMMU_RAW_GPU_PTR_IN_CONT
        attribute :>> abaEpochChecked = true;
        attribute :>> super32ExactSlabBacked = true;
    }

    part rejectedTruncated32BSuper32 : DualPlaneMemoryContract {
        attribute :>> readPlaneBytes = 64;
        attribute :>> ctrlPlaneBytes = 64;
        attribute :>> seqlockSharedWithMutablePricing = false;
        attribute :>> rawGpuPtrInContinuation = false;
        attribute :>> abaEpochChecked = true;
        attribute :>> super32ExactSlabBacked = false; // MUTANT_EMMU_TRUNCATED_32B_SUPER32
    }

    part rejected96MbFullWyMatrix : GdnContractionContract {
        attribute :>> chunkOperatorBytes = 98304000; // MUTANT_EMMU_96MB_FULL_WY_MATRIX
        attribute :>> maxOperatorBytes = 8192;
        attribute :>> scopeHeaderFork = false;
        attribute :>> rhoMilli = 5;
        attribute :>> maxFastRhoMilli = 50;
        attribute :>> conv1dSeamChecked = true;
        attribute :>> empiricalKlMilli = 4;
        attribute :>> maxKlMilli = 15;
    }

    part rejectedSkipConv1dSeam : GdnContractionContract {
        attribute :>> chunkOperatorBytes = 4096;
        attribute :>> maxOperatorBytes = 8192;
        attribute :>> scopeHeaderFork = false;
        attribute :>> rhoMilli = 8;
        attribute :>> maxFastRhoMilli = 50;
        attribute :>> conv1dSeamChecked = false; // MUTANT_EMMU_SKIP_CONV1D_SEAM
        attribute :>> empiricalKlMilli = 6;
        attribute :>> maxKlMilli = 15;
    }

    part rejectedUnboundedSlowHeadReuse : GdnContractionContract {
        attribute :>> chunkOperatorBytes = 4096;
        attribute :>> maxOperatorBytes = 8192;
        attribute :>> scopeHeaderFork = false;
        attribute :>> rhoMilli = 620; // MUTANT_EMMU_UNBOUNDED_SLOW_HEAD_REUSE
        attribute :>> maxFastRhoMilli = 50;
        attribute :>> conv1dSeamChecked = true;
        attribute :>> empiricalKlMilli = 6;
        attribute :>> maxKlMilli = 15;
    }

    part rejectedExponentialGdnFork : HybridCoherenceContract {
        attribute :>> choiceBranchCount = 12;
        attribute :>> exclusiveGdnStates = 4096; // MUTANT_EMMU_EXPONENTIAL_GDN_FORK
        attribute :>> choiceEpochCompactionEnabled = true;
        attribute :>> dredAuthoritative = true;
        attribute :>> filterFalseHitPossible = false;
    }

    part rejectedCyclicRefcountZombie : HybridCoherenceContract {
        attribute :>> choiceBranchCount = 12;
        attribute :>> exclusiveGdnStates = 12;
        attribute :>> choiceEpochCompactionEnabled = true;
        attribute :>> dredAuthoritative = false; // MUTANT_EMMU_CYCLIC_REFCOUNT_ZOMBIE
        attribute :>> filterFalseHitPossible = false;
    }

    part rejectedRequire64KbVmmOnMetal : PortabilityAndEscapeContract {
        attribute :>> vmmMandatory = true; // MUTANT_EMMU_REQUIRE_64KB_VMM_ON_METAL
        attribute :>> extraEncoderStacks = 0;
        attribute :>> symbolicEscapeFired = false;
        attribute :>> externallyVerifiedMilestone = false;
        attribute :>> idwrHaltAndZeroGainConfirmed = false;
        attribute :>> deterministicSpineRecallPresent = true;
    }

    part rejectedEvaporateUnverifiedExploration : PortabilityAndEscapeContract {
        attribute :>> vmmMandatory = false;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> symbolicEscapeFired = true;
        attribute :>> externallyVerifiedMilestone = false; // MUTANT_EMMU_EVAPORATE_UNVERIFIED_EXPLORATION
        attribute :>> idwrHaltAndZeroGainConfirmed = true;
        attribute :>> deterministicSpineRecallPresent = true;
    }

    part rejectedGhostOnlyNoSpineRecall : PortabilityAndEscapeContract {
        attribute :>> vmmMandatory = false;
        attribute :>> extraEncoderStacks = 0;
        attribute :>> symbolicEscapeFired = true;
        attribute :>> externallyVerifiedMilestone = true;
        attribute :>> idwrHaltAndZeroGainConfirmed = true;
        attribute :>> deterministicSpineRecallPresent = false; // MUTANT_EMMU_GHOST_ONLY_NO_SPINE_RECALL
    }

    calc def Audit {
        return ok : Boolean =
            SplitMerkleTopologyAdmitted(admittedSplitMerkleScopedFork) and
            DualPlaneMemoryAdmitted(admittedDualPlane64BSoa) and
            GdnContractionAdmitted(admittedGdnSpectralFastHeadReuse) and
            HybridCoherenceAdmitted(admittedHybrid12BranchStratifiedDred) and
            PortabilityAndEscapeAdmitted(admittedPortableVerifiedSymbolicEscape) and
            not SplitMerkleTopologyAdmitted(rejectedUnifiedHashCascade) and
            not SplitMerkleTopologyAdmitted(rejectedSiblingCrossAttnLeak) and
            not DualPlaneMemoryAdmitted(rejectedShared128BFalseSharing) and
            not DualPlaneMemoryAdmitted(rejectedRawGpuPtrInContinuation) and
            not DualPlaneMemoryAdmitted(rejectedTruncated32BSuper32) and
            not GdnContractionAdmitted(rejected96MbFullWyMatrix) and
            not GdnContractionAdmitted(rejectedSkipConv1dSeam) and
            not GdnContractionAdmitted(rejectedUnboundedSlowHeadReuse) and
            not HybridCoherenceAdmitted(rejectedExponentialGdnFork) and
            not HybridCoherenceAdmitted(rejectedCyclicRefcountZombie) and
            not PortabilityAndEscapeAdmitted(rejectedRequire64KbVmmOnMetal) and
            not PortabilityAndEscapeAdmitted(rejectedEvaporateUnverifiedExploration) and
            not PortabilityAndEscapeAdmitted(rejectedGhostOnlyNoSpineRecall);
    }
}
