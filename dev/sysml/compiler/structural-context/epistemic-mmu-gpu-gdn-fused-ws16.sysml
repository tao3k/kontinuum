/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Quantitative Specification for `REQ-EMMU-50..51`:
 *   - REQ-EMMU-50: Split-Stage Half-Core GPU Chunked-WY GDN (`12,800 B <= 16,384 B`
 *     SRAM, shared L2 Gram computed once/head, 4-SG parallel solve, `T=1` fast decode).
 *   - REQ-EMMU-51: Single-TG Fused `DynK-Softmax + Parallel 6-Bucket Coalescer`
 *     (`-1` barrier/layer = `-40` barriers/40L) + Quarter-Core `WS16-2Bar` (`6,400 B` SRAM).
 */

package KontinuumEmmuGpuGdnFusedWs16 {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-EMMU-50'> SplitHalfCoreGpuGdnReq {
        doc /* Split-stage GPU Chunked-WY GDN computing shared L2 Gram once per head
             * and executing state sweep in `<= 16,384 B` half-core SRAM (`12,800 B`)
             * with 4-SG parallel triangular solve and zero-barrier `T=1` decode. */
    }

    requirement <'REQ-EMMU-51'> FusedDynKCoalesceAndWs16Req {
        doc /* Single-TG fused `DynK-Softmax + Parallel 6-Bucket Coalescer` (`256`
             * threads, eliminating 1 GPU barrier & `ids` DRAM round-trip per layer)
             * paired with Quarter-Core `WS16-2Bar` (`6,400 B <= 16,384 B` SRAM). */
    }

    part def HalfCoreGdnSpec {
        attribute gramBytesPerHead : Integer = 8464;
        attribute sweepSramBytes : Integer = 12800;
        attribute halfCoreCapBytes : Integer = 16384;
        attribute t1Barriers : Integer = 0;
    }

    part def FusedDynKWs16Spec {
        attribute fusedThreads : Integer = 256;
        attribute barriersSavedPerLayer : Integer = 1;
        attribute ws16GuSramBytes : Integer = 6400;
        attribute ws16DnSramBytes : Integer = 6400;
        attribute halfCoreCapBytes : Integer = 16384;
    }

    part gdn : HalfCoreGdnSpec;
    part fused : FusedDynKWs16Spec;

    calc def Audit {
        (gdn.gramBytesPerHead == 8464) and
        (gdn.sweepSramBytes <= gdn.halfCoreCapBytes) and
        (gdn.t1Barriers == 0) and
        (fused.fusedThreads == 256) and
        (fused.barriersSavedPerLayer == 1) and
        (fused.ws16GuSramBytes <= fused.halfCoreCapBytes) and
        (fused.ws16DnSramBytes <= fused.halfCoreCapBytes)
    }

    assert constraint <'INV-EMMU-50-51'> { Audit() }
}
