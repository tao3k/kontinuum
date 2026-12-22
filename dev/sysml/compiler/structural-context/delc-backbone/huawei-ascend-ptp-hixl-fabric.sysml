// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Huawei Ascend DaVinci P2P (UnifiedBus / HIXL / UDMA) Contiguous 512B-Aligned Staging Fabric

package KontinuumHuaweiAscendPtpHixlFabric {
    private import ScalarValues::*;

    requirement def <'REQ-USRF-9'> AscendPtpPlaneIsolationAndContiguousAlignmentRequirement {
        doc /* Huawei Ascend 910B/910C DaVinci P2P (`UnifiedBus` / `HIXL` / `UDMA` / CANN):
             * (1) Cross-NPU KV/capsule staging MUST isolate onto a dedicated HIXL/RDMA staging plane
             *     disjoint from UnifiedBus (UB) MoE dispatch/combine waves (`planeContentionCount == 0`);
             * (2) Every staging bucket transfer (`4K/64K/1M/8M`) MUST be 1D-contiguous and strictly
             *     512B-aligned (`sub512FixpipeCount == 0`, `strided2dMte2Count == 0`), avoiding the
             *     empirical 5.9-13.3x MTE2 2D-DataCopyPad cliff and 1.667x sub-512B Fixpipe RMW cliff;
             * (3) Layer-first Shannon-coded capsule streaming MUST feed the `1 AIC : 2 AIV` 3-stage
             *     ring via reusable pre-registered HIXL HBM buffers, and any `ACL 507015` die fault
             *     MUST trigger fail-closed shadow die quarantine (`unquarantinedDieFaults == 0`). */
    }

    requirement <'REQ-USRF-9'> reqUsrf9 : AscendPtpPlaneIsolationAndContiguousAlignmentRequirement;

    calc def AscendPtpHixlSafe {
        in planeContentionCount : Integer;
        in sub512FixpipeCount : Integer;
        in strided2dMte2Count : Integer;
        in hixlDynamicReregCount : Integer;
        in unquarantinedDieFaults : Integer;
        return ok : Boolean =
            (planeContentionCount == 0) and
            (sub512FixpipeCount == 0) and
            (strided2dMte2Count == 0) and
            (hixlDynamicReregCount == 0) and
            (unquarantinedDieFaults == 0);
    }

    calc def Audit {
        attribute pAscendPtpSafe : Boolean =
            AscendPtpHixlSafe(0, 0, 0, 0, 0);
        attribute nAscendRejectCliffOrContention : Boolean =
            not AscendPtpHixlSafe(1, 1, 1, 1, 1);
        return passed : Boolean =
            pAscendPtpSafe and nAscendRejectCliffOrContention;
    }
}
