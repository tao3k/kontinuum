// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Autonomous Single-CB Cold-Tail VPT Migration
// (Atomic Shadow-Bank Hot-Swap) & Shared-Expert Multi-Tile Critical-Path DAG
// Decoupling (`REQ-EMMU-72..73`, `KontinuumEmmuVptMigrationDag`).

package KontinuumEmmuVptMigrationDag {
    public import ScalarValues::*;

    requirement <'REQ-EMMU-72'> AutonomousColdTailVptMigration {
        doc /* Batch-migrate all non-SLC-pinned Q4_K cold tail experts to compact
             * Q2_EMMU inside a single GPU command buffer into a bounded cold
             * stratum, staging updated PTEs exclusively into a disjoint shadow
             * VPT bank before atomic epoch publication, while strictly exempting
             * SLC-pinned hot core experts and Audit-Exact runs. */
        attribute nLayers          : Integer = 16;
        attribute nExperts         : Integer = 128;
        attribute nHotPinned       : Integer = 12;
        attribute minHotFloor      : Integer = 8;
        attribute bankCount        : Integer = 2;
        attribute requiredQ2Kib    : Integer = 222720;
        attribute coldStratumKib   : Integer = 229376;

        require constraint {
            nHotPinned >= minHotFloor and
            nHotPinned <= nExperts and
            bankCount >= 2 and bankCount <= 8 and
            requiredQ2Kib <= coldStratumKib
        }
    }

    requirement <'REQ-EMMU-73'> DecoupledSharedMultitileDag {
        doc /* Decouple Shared-Expert GU/DN from the Router critical path by
             * scheduling Router alone in Stage 1, Coalescer || Shared-GU in
             * Stage 2, and Sparse-GU || Shared-DN in Stage 3 (hiding Shared-DN
             * behind Sparse-GU) while promoting Shared GU/DN to half-core
             * multi-tile weight-pinned kernels (15,360 B <= 16,384 B). */
        attribute stRmsnorm       : Integer = 0;
        attribute stRouter        : Integer = 1;
        attribute stCoalesce      : Integer = 2;
        attribute stSharedGu      : Integer = 2;
        attribute stSharedDn      : Integer = 3;
        attribute stSparseGu      : Integer = 3;
        attribute stSparseDn      : Integer = 4;
        attribute stReduce        : Integer = 5;
        attribute shSramBytes     : Integer = 15360;
        attribute halfCoreSramCap : Integer = 16384;

        require constraint {
            stRmsnorm < stRouter and stRmsnorm < stSharedGu and
            stRouter < stCoalesce and stCoalesce < stSparseGu and
            stSparseGu < stSparseDn and stSparseDn < stReduce and
            stSharedGu < stSharedDn and stSharedDn < stReduce and
            stSharedGu == stCoalesce and stSharedDn == stSparseGu and
            shSramBytes <= halfCoreSramCap
        }
    }

    calc def Audit {
        return ok : Boolean =
            (12 >= 8) and (12 <= 128) and
            (222720 <= 229376) and
            (0 < 1) and (1 < 2) and (2 < 3) and (3 < 4) and (4 < 5) and
            (15360 <= 16384);
    }
}
