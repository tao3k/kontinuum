/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Structural Contract (`ADR-0089`):
 *   - REQ-GCFW-1: C Mechanism Framework closed 4-role ceiling & zero-policy
 *                 law (`policyBits == 0`, FNV-64 signed capability manifest)
 *   - REQ-GCFW-2: Strict unidirectional Gerbil-Scheme and C Frameworks separation
 *                 (`C Mechanism (0) < Substrate Bridge (1) < Gerbil-Scheme Dynamic Framework (2) < Server (3)`)
 *   - REQ-GCFW-3: Gerbil-Scheme Dynamic Concurrency Framework per-worker
 *                 zero-alloc slab isolation & Chase-Lev work-stealing wave
 *                 cascade (`1T == 8T` bit-exact parity across `R >= 4`)
 */
package KontinuumGerbilSchemeAndCFrameworksProtocols {
    private import ScalarValues::*;

    requirement def ReqCSubstrateZeroPolicyCeiling {
        doc /* C Substrate Mechanism Framework MUST be strictly bounded to its
             * 4 hardware mechanism roles (1..15) with policyBits == 0 and a
             * fixed 48-byte FNV-64-signed capability manifest. */
    }

    requirement def ReqStrictUnidirectionalGerbilCFrameworks {
        doc /* Framework dependency ranks MUST be strictly descending:
             * Server (3) -> Scheme Dynamic Framework (2) -> Substrate Bridge (1)
             * -> C Substrate Mechanism Framework (0), with zero reverse edges. */
    }

    requirement def ReqSchemeFanoutDynamicWaveIsolation {
        doc /* Gerbil-Actor Dynamic Concurrency Framework MUST isolate per-worker
             * scratch slabs by worker_id * slabStride, partition wave outputs
             * into disjoint req_idx * stride slices, and monotonically extend
             * forced spans via composable Scheme stages. */
    }

    requirement <'REQ-GCFW-1'> reqCSubstrateZeroPolicy : ReqCSubstrateZeroPolicyCeiling;
    requirement <'REQ-GCFW-2'> reqStrictGerbilCFrameworks : ReqStrictUnidirectionalGerbilCFrameworks;
    requirement <'REQ-GCFW-3'> reqSchemeFanoutWaveIso     : ReqSchemeFanoutDynamicWaveIsolation;

    calc def CSubstrateRoleLawSafe {
        in roleMask   : Integer;
        in policyBits : Integer;
        in abiBytes   : Integer;
        in poolThr    : Integer;
        return ok : Boolean =
            (roleMask >= 1) and
            (roleMask <= 15) and
            (policyBits == 0) and
            (abiBytes == 48) and
            (poolThr >= 1);
    }

    calc def LayerRankEdgeSafe {
        in srcRank : Integer;
        in dstRank : Integer;
        return ok : Boolean =
            (srcRank > dstRank) and
            (dstRank >= 0) and
            (srcRank <= 3);
    }

    calc def SchemeFanoutWaveIsolationSafe {
        in nReqs      : Integer;
        in workers    : Integer;
        in maxWorkers : Integer;
        in stride     : Integer;
        in flen       : Integer;
        in cont       : Integer;
        in maxW       : Integer;
        in chained    : Integer;
        return ok : Boolean =
            (nReqs >= 1) and
            (workers >= 1) and
            (workers <= nReqs) and
            (workers <= maxWorkers) and
            (stride == maxW + 1) and
            (flen <= maxW) and
            (chained >= flen) and
            (chained <= maxW);
    }

    calc def Audit {
        return ok : Boolean =
            // 1-3: C Substrate Mechanism Framework zero-policy & 48B ABI witnesses
            CSubstrateRoleLawSafe(15, 0, 48, 8) and
            CSubstrateRoleLawSafe(15, 0, 48, 1) and
            CSubstrateRoleLawSafe( 7, 0, 48, 4) and
            // 4-6: Strict unidirectional Gerbil-Scheme and C Frameworks layer hierarchy
            LayerRankEdgeSafe(3, 2) and
            LayerRankEdgeSafe(2, 1) and
            LayerRankEdgeSafe(1, 0) and
            // 7-12: Gerbil-Actor Actor-Fanout Dynamic Wave Cascade (R=4, 8, 16, 32, 64)
            SchemeFanoutWaveIsolationSafe( 4, 4, 8, 65,  3, 12, 64, 15) and
            SchemeFanoutWaveIsolationSafe( 8, 8, 8, 65,  4, 16, 64, 20) and
            SchemeFanoutWaveIsolationSafe(16, 8, 8, 65,  2, 30, 64, 32) and
            SchemeFanoutWaveIsolationSafe(32, 8, 8, 65,  6, 58, 64, 64) and
            SchemeFanoutWaveIsolationSafe(64, 8, 8, 65,  0, 16, 64, 16) and
            SchemeFanoutWaveIsolationSafe( 1, 1, 8, 17,  4, 12, 16, 16);
    }
}
