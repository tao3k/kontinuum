// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural, Epilogue & Tri-Fabric Contract:
//   31.10.44 — Hardware-Fused Outward-Rounded Cauchy-Schwarz Centroid-Bound Persistent
//   `LM-Head` Tile Epilogue (`Kernel.bitplane-dma +vocab-centroid-epilogue`, `REQ-EDVM-49`)
//   and Multi-Host Apple `TB5` (`<= 10` UC QP Overflow Deflection) / Linux `RoCEv2` /
//   Ascend `HIXL` Dual-Track Epistemic Scheduler (`Router.epistemic-fabric-scheduler` x
//   `Server.HttpPlane`, `REQ-EDVM-50`).
//
// Modularized as a dedicated `< 240 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC` (`< 800 LOC`).

package KontinuumEdvmVocabCentroidEpilogueAndTriFabricScheduler {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-49'> KernelOutwardCauchySchwarz256bVocabCentroidEpilogueReq {
        doc /* `Kernel.bitplane-dma` (`+vocab-centroid-epilogue`) SHALL obey strict downward
             * Nine-Plane ownership (`KERNEL_IMPORTS_HIGHER == 0`), seal `256-byte` (`32 x u64`)
             * GF(2) `rotl60` persistent `LM-Head` tile epilogue descriptors, certify outward-rounded
             * Cauchy-Schwarz cluster upper bounds (`outwardGuardPpm >= 100`) so pruned cold
             * clusters preserve `0-ULP` argmax identity (escaping fail-closed on rare cold winners),
             * coalesce zero-conditional-entropy `DFA` spans with `0` `LM-Head` projections,
             * strictly dominate dense `LM-Head` DRAM traffic (`epilogueDramBytes < denseLmHeadBytes`),
             * and fail closed on uncertified outward rounding, tamper, or stale ring/DRed epoch. */
    }

    requirement <'REQ-EDVM-50'> RouterTriFabricTb5OverflowAndHonestTieQuarantineReq {
        doc /* `Router.epistemic-fabric-scheduler` and `Server.HttpPlane` SHALL compose
             * `Kernel.bitplane-dma (+vocab-centroid-epilogue)` strictly downward via `prefix-in`,
             * enforce the Apple `TB5` `<= 10` active UC QP hardware cap via idempotent overflow
             * deflection (`tb5ActiveUcQps <= 10`, zero dropped/deadlocked transfers) alongside
             * Linux `RoCEv2` and Ascend `HIXL` dual-track `Bucket-1` `E_univ` zero-wave lemmas
             * and `Bucket-3` failover cuts, achieve `2M < M*(M-1)` linear two-sort scaling for
             * `M >= 4`, quarantine honest cross-silicon `[-2*eps_hw, 2*eps_hw]` ties with
             * `honestFalseSlashes == 0`, slash Byzantine forged/drifting peers, block cross-tenant
             * or stale-epoch mounts, and discharge policy updates via `1/5` `LeanPoo` `closePending`. */
    }

    part def EdvmVocabCentroidEpilogueAndTriFabricContract {
        attribute upwardPlaneDependencyCycles : Integer;
        attribute descriptorBytes : Integer;
        attribute outwardRoundingCertified : Boolean;
        attribute outwardGuardPpm : Integer;
        attribute minOutwardGuardPpm : Integer;
        attribute zeroUlpArgmaxVerified : Boolean;
        attribute epilogueDramBytes : Integer;
        attribute denseLmHeadBytes : Integer;
        attribute modelFamiliesCount : Integer;
        attribute twoSortCodecs : Integer;
        attribute pairwiseAdapterCost : Integer;
        attribute tb5ActiveUcQps : Integer;
        attribute tb5MaxUcQps : Integer;
        attribute tb5DeflectedQps : Integer;
        attribute honestTieQuarantinedCount : Integer;
        attribute honestFalseSlashes : Integer;
        attribute byzantineAdmissions : Integer;
        attribute crossTenantOrStaleAdmissions : Integer;
        attribute totalFabricWireBytes : Integer;
        attribute totalDenseBaselineBytes : Integer;
        attribute closePendingCertMask : Integer;
        attribute requiredFullCertMask : Integer;
    }

    calc def VocabCentroidEpilogueAndTriFabricAdmitted {
        in c : EdvmVocabCentroidEpilogueAndTriFabricContract;
        return ok : Boolean =
            (c.upwardPlaneDependencyCycles == 0) and
            (c.descriptorBytes == 256) and
            c.outwardRoundingCertified and
            (c.outwardGuardPpm >= c.minOutwardGuardPpm) and
            c.zeroUlpArgmaxVerified and
            (c.epilogueDramBytes < c.denseLmHeadBytes) and
            (c.modelFamiliesCount >= 4) and
            (c.twoSortCodecs == (2 * c.modelFamiliesCount)) and
            (c.twoSortCodecs < c.pairwiseAdapterCost) and
            (c.tb5ActiveUcQps <= c.tb5MaxUcQps) and
            (c.tb5MaxUcQps <= 10) and
            (c.honestFalseSlashes == 0) and
            (c.byzantineAdmissions == 0) and
            (c.crossTenantOrStaleAdmissions == 0) and
            (c.totalFabricWireBytes < c.totalDenseBaselineBytes) and
            (c.closePendingCertMask == c.requiredFullCertMask);
    }

    // Positive Verified Witnesses (2)
    part admittedHotHitVocabEpilogueAndTb5OverflowTriFabric : EdvmVocabCentroidEpilogueAndTriFabricContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> outwardRoundingCertified = true;
        attribute :>> outwardGuardPpm = 100;
        attribute :>> minOutwardGuardPpm = 100;
        attribute :>> zeroUlpArgmaxVerified = true;
        attribute :>> epilogueDramBytes = 2048;
        attribute :>> denseLmHeadBytes = 8192;
        attribute :>> modelFamiliesCount = 4;
        attribute :>> twoSortCodecs = 8;
        attribute :>> pairwiseAdapterCost = 12;
        attribute :>> tb5ActiveUcQps = 10;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> tb5DeflectedQps = 4;
        attribute :>> honestTieQuarantinedCount = 1;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> byzantineAdmissions = 0;
        attribute :>> crossTenantOrStaleAdmissions = 0;
        attribute :>> totalFabricWireBytes = 3200;
        attribute :>> totalDenseBaselineBytes = 204800;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    part admittedDfaZeroLmHeadAndTriFabricNominal : EdvmVocabCentroidEpilogueAndTriFabricContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> outwardRoundingCertified = true;
        attribute :>> outwardGuardPpm = 150;
        attribute :>> minOutwardGuardPpm = 100;
        attribute :>> zeroUlpArgmaxVerified = true;
        attribute :>> epilogueDramBytes = 256;
        attribute :>> denseLmHeadBytes = 32768;
        attribute :>> modelFamiliesCount = 5;
        attribute :>> twoSortCodecs = 10;
        attribute :>> pairwiseAdapterCost = 20;
        attribute :>> tb5ActiveUcQps = 8;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> tb5DeflectedQps = 0;
        attribute :>> honestTieQuarantinedCount = 2;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> byzantineAdmissions = 0;
        attribute :>> crossTenantOrStaleAdmissions = 0;
        attribute :>> totalFabricWireBytes = 1408;
        attribute :>> totalDenseBaselineBytes = 229376;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    // Negative Adversarial Counterexample Witnesses (2)
    part rejectedInwardRoundedVocabEpilogueArgmaxFlip : EdvmVocabCentroidEpilogueAndTriFabricContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> outwardRoundingCertified = false;
        attribute :>> outwardGuardPpm = 0;
        attribute :>> minOutwardGuardPpm = 100;
        attribute :>> zeroUlpArgmaxVerified = false;
        attribute :>> epilogueDramBytes = 2048;
        attribute :>> denseLmHeadBytes = 8192;
        attribute :>> modelFamiliesCount = 4;
        attribute :>> twoSortCodecs = 8;
        attribute :>> pairwiseAdapterCost = 12;
        attribute :>> tb5ActiveUcQps = 8;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> tb5DeflectedQps = 0;
        attribute :>> honestTieQuarantinedCount = 0;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> byzantineAdmissions = 0;
        attribute :>> crossTenantOrStaleAdmissions = 0;
        attribute :>> totalFabricWireBytes = 3200;
        attribute :>> totalDenseBaselineBytes = 204800;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    part rejectedTb5QpOversubscriptionOrHonestCrossSiliconSlash : EdvmVocabCentroidEpilogueAndTriFabricContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> outwardRoundingCertified = true;
        attribute :>> outwardGuardPpm = 100;
        attribute :>> minOutwardGuardPpm = 100;
        attribute :>> zeroUlpArgmaxVerified = true;
        attribute :>> epilogueDramBytes = 2048;
        attribute :>> denseLmHeadBytes = 8192;
        attribute :>> modelFamiliesCount = 4;
        attribute :>> twoSortCodecs = 8;
        attribute :>> pairwiseAdapterCost = 12;
        attribute :>> tb5ActiveUcQps = 14;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> tb5DeflectedQps = 0;
        attribute :>> honestTieQuarantinedCount = 0;
        attribute :>> honestFalseSlashes = 1;
        attribute :>> byzantineAdmissions = 1;
        attribute :>> crossTenantOrStaleAdmissions = 1;
        attribute :>> totalFabricWireBytes = 3200;
        attribute :>> totalDenseBaselineBytes = 204800;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }
}
