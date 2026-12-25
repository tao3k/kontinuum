// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract (Hardened v2):
//   5-Plane Decoupled Single-Machine Live Evolution Across Yuanxu Namespaces:
//     Plane A: Runtime.residency.placement-lattice  (ColdExpertExecutor. boundary)
//     Plane B: Runtime.residency.synaptic-adapter   (AdapterSlabRing. / SeqlockEpochPublisher. / QsbrSlabReclaimer.)
//     Plane C: Compiler.live-evolution.choice-rlvr  (ContrastiveWitness boundary)
//     Plane D: Compiler.graph-ir.dual-reverse + Kernel.tile-pipeline.affine-swizzle
//     Plane E: Runtime.decode                       (PinnedAdapterLease. read-only consumer)

package KontinuumSynapticLiveEvolution {
    private import ScalarValues::*;

    part def PolymorphicPlacementLattice {
        attribute yuanxuNamespace : String = "Runtime.residency.placement-lattice";
        attribute narrowInterface : String = "ColdExpertExecutor.";
        attribute stratumHot : String = "gpu-hot-stratum";
        attribute stratumExfold : String = "exfold-gpu-scalar";
        attribute stratumCpuAmx : String = "cpu-numa-amx-tile";
        attribute stratumEnsembleRpc : String = "ensemble-peer-rpc";
        attribute spineFoldForbidden : Boolean = true;
        attribute zeroTauAuditExact : Boolean = true;
        attribute spinWaitCores : Integer = 0;
        attribute ensembleRpcOptionalOnly : Boolean = true;
    }

    part def DualReverseSliceEngine {
        attribute yuanxuNamespace : String = "Compiler.graph-ir.dual-reverse";
        attribute swizzleNamespace : String = "Kernel.tile-pipeline.affine-swizzle";
        attribute totalLayers : Integer = 48;
        attribute lexicalCutoffLayer : Integer = 16;
        attribute sliceStrideLayers : Integer = 4;
        attribute memoryFloorMiB : Integer = 5120;
        attribute peakEvolutionMiB : Integer = 4912;
        attribute coreSramBytes : Integer = 32768;
        attribute stagedTransposeBytes : Integer = 8704;
        attribute dramDequantMaterializedBytes : Integer = 0;
        attribute quantGroupDividesTileCol : Boolean = true;
        attribute maxPreemptionSliceUs : Integer = 1000;
    }

    part def AdapterSlabRingAndQsbr {
        attribute yuanxuNamespace : String = "Runtime.residency.synaptic-adapter";
        attribute storageInterface : String = "AdapterSlabRing.";
        attribute publishInterface : String = "SeqlockEpochPublisher.";
        attribute reclaimInterface : String = "QsbrSlabReclaimer.";
        attribute physicalSlabSlots : Integer = 3;
        attribute adapterSlotMaxMiB : Integer = 16;
        attribute refKlExtraWeightBytes : Integer = 0;
        attribute maxKlBps : Integer = 150;
        attribute maxFrobBps : Integer = 400;
        attribute convexWeightScaleBps : Integer = 10000;
        attribute globalDefaultMutated : Boolean = false;
        attribute seqlockEvenEpochOnly : Boolean = true;
        attribute gpuFenceRequiredBeforeReclaim : Boolean = true;
    }

    part def ChoiceRlvrWitnessOracle {
        attribute yuanxuNamespace : String = "Compiler.live-evolution.choice-rlvr";
        attribute narrowInterface : String = "ContrastiveWitness";
        attribute zeroGpuKernelImports : Boolean = true;
        attribute basePromptDigestBindingRequired : Boolean = true;
    }

    part def ForegroundPinnedLeaseConsumer {
        attribute yuanxuNamespace : String = "Runtime.decode";
        attribute narrowInterface : String = "PinnedAdapterLease.";
        attribute pinnedPerWaveProducerDigest : Boolean = true;
        attribute immuneToEvolutionFaultLatch : Boolean = true;
        attribute speculativeDraftIndependentZeroUlp : Boolean = true;
        attribute rlsForgettingClampedPositive : Boolean = true;
        attribute runtimeServerImports : Integer = 0;
    }

    part def AdapterPersistenceStore {
        attribute yuanxuNamespace : String = "Runtime.residency.synaptic-adapter";
        attribute narrowInterface : String = "AdapterPersistenceStore.";
        attribute atomicRenameZeroUnlinkGap : Boolean = true;
        attribute wholeDocumentCanonicalSeal : Boolean = true;
        attribute monotonicGenerationRequired : Boolean = true;
        attribute baseDigestMismatchFallbackBaseOnly : Boolean = true;
    }

    part def DomainAdapterBank {
        attribute yuanxuNamespace : String = "Runtime.residency.synaptic-adapter";
        attribute narrowInterface : String = "DomainAdapterBank.";
        attribute residentBankSlots : Integer = 4;
        attribute stagingSlots : Integer = 1;
        attribute bankPeakMiB : Integer = 4944;
        attribute generationalHandleAntiAba : Boolean = true;
        attribute allPinnedDegradesBaseOnly : Boolean = true;
    }

    part def SingleMachineLiveEvolutionSystem {
        part placement : PolymorphicPlacementLattice;
        part reverseSlice : DualReverseSliceEngine;
        part slabRing : AdapterSlabRingAndQsbr;
        part persistenceStore : AdapterPersistenceStore;
        part domainBank : DomainAdapterBank;
        part witnessOracle : ChoiceRlvrWitnessOracle;
        part foregroundLease : ForegroundPinnedLeaseConsumer;
    }

    requirement <'REQ-SCLE-1'> SynapticMemoryFloorAndSwizzleRequirement {
        doc /* Compiler.graph-ir.dual-reverse and Kernel.tile-pipeline.affine-swizzle MUST
             * keep triple-buffered (3-slot) peak evolution memory <= 5120 MiB (`4912 MiB`),
             * freeze lexical layers l < L_lex (`3 * L_lex >= L`), materialize 0 B in DRAM via
             * 64x64 in-register transpose, pad arbitrary shapes via padUp with quant-group
             * divisibility (`g | tc`, zero cross-tile scale tearing), and protect Spine N. */
    }

    requirement <'REQ-SCLE-2'> SeqlockPreemptionAndScopeIsolationRequirement {
        doc /* SeqlockEpochPublisher. MUST transition SRFI-230 Seqlock EVEN -> ODD -> EVEN
             * strictly after passing complete-slice, zero-regression, Ref-KL (0 B extra
             * reference RAM), Frobenius, and FNV-64 seal gates with O(1) rollback, isolate
             * deltas by SRFI-226 continuation-mark domain fingerprint, and bound foreground
             * preemption to <= 1000 us with 0 spin-wait CPU cores. */
    }

    requirement <'REQ-SCLE-3'> QsbrTripleSlotAndPinnedLeaseRequirement {
        doc /* AdapterSlabRing. and QsbrSlabReclaimer. MUST provision >= 3 physical off-heap
             * slab slots and forbid reclaiming any slot that is live, rollback-pinned, holds
             * active Actor PinnedAdapterLease refs, or has in-flight GPU command buffers
             * (`useAfterFree == 0`); Runtime.decode MUST pin (slot, epoch, ProducerDigest)
             * per wave so mid-wave Seqlock swaps cause 0 mixed-epoch 0-ULP drift. */
    }

    requirement <'REQ-SCLE-4'> CompleteSliceConvexCompositionAndFaultIsolationRequirement {
        doc /* Evolution gate audit MUST enforce completedSlices == totalSlices (0 partial
             * gradient publication), multi-adapter runtime composition MUST obey convex
             * weights (`sum w_i <= 10000` bps) preserving Frobenius & KL caps, and background
             * evolution faults MUST trip only an isolated fault latch without blocking
             * foreground serving availability. */
    }

    requirement <'REQ-SCLE-5'> CrashAtomicPersistenceAndColdBootRecoveryRequirement {
        doc /* AdapterPersistenceStore. MUST persist via blob-tmp -> fsync -> manifest-tmp
             * -> fsync -> atomic POSIX rename (zero unlink-before-rename gap), discard orphan
             * `.tmp` artifacts on cold boot, reject unsealed/incomplete/base-digest-mismatched
             * manifests, prefer strictly higher monotonic generationSeq, and fall back
             * deterministically to sealed rollback or exact 0-ULP base-only mode. */
    }

    requirement <'REQ-SCLE-6'> BoundedDomainBankAntiAbaAndSpeculativeConditioningRequirement {
        doc /* DomainAdapterBank. MUST keep constant resident RAM (`4944 MiB <= 5120 MiB` for
             * 4 resident slots + 1 staging slot) regardless of unbounded disk domains, enforce
             * generational slot handles `(slotIdx, slotGen)` preventing ABA under LRU-QSBR
             * eviction, degrade fail-closed to base-only when all slots are pinned, and guard
             * L2 latent speculative drafting via exact integer break-even (`alpha * T1 > Tver +
             * Texposed`), draft-independent 0-ULP verification, and strictly positive clamped
             * Sherman-Morrison RLS denominators (`lambda + quad >= lambdaMin > 0`). */
    }

    calc def AuditSynapticEvolution {
        in memoryFloorMiB : Integer;
        in peakEvolutionMiB : Integer;
        in bankPeakMiB : Integer;
        in physicalSlabSlots : Integer;
        in residentBankSlots : Integer;
        in totalLayers : Integer;
        in lexicalCutoffLayer : Integer;
        in coreSramBytes : Integer;
        in stagedTransposeBytes : Integer;
        in dramDequantMaterializedBytes : Integer;
        in refKlExtraWeightBytes : Integer;
        in maxPreemptionSliceUs : Integer;
        in spinWaitCores : Integer;
        in runtimeServerImports : Integer;
        in globalDefaultMutated : Boolean;
        in spineFoldForbidden : Boolean;
        in seqlockEvenEpochOnly : Boolean;
        in gpuFenceRequiredBeforeReclaim : Boolean;
        in immuneToEvolutionFaultLatch : Boolean;
        in ensembleRpcOptionalOnly : Boolean;
        in atomicRenameZeroUnlinkGap : Boolean;
        in generationalHandleAntiAba : Boolean;
        in allPinnedDegradesBaseOnly : Boolean;
        return ok : Boolean =
            (peakEvolutionMiB <= memoryFloorMiB) and
            (bankPeakMiB <= memoryFloorMiB) and
            (memoryFloorMiB == 5120) and
            (physicalSlabSlots >= 3) and
            (residentBankSlots >= 3) and
            (lexicalCutoffLayer * 3 >= totalLayers) and
            (lexicalCutoffLayer < totalLayers) and
            (stagedTransposeBytes <= coreSramBytes) and
            (dramDequantMaterializedBytes == 0) and
            (refKlExtraWeightBytes == 0) and
            (maxPreemptionSliceUs <= 1000) and
            (spinWaitCores == 0) and
            (runtimeServerImports == 0) and
            (not globalDefaultMutated) and
            spineFoldForbidden and
            seqlockEvenEpochOnly and
            gpuFenceRequiredBeforeReclaim and
            immuneToEvolutionFaultLatch and
            ensembleRpcOptionalOnly and
            atomicRenameZeroUnlinkGap and
            generationalHandleAntiAba and
            allPinnedDegradesBaseOnly;
    }

    calc def Audit {
        return ok : Boolean = AuditSynapticEvolution(
            5120,
            4912,
            4944,
            3,
            4,
            48,
            16,
            32768,
            8704,
            0,
            0,
            1000,
            0,
            0,
            false,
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
