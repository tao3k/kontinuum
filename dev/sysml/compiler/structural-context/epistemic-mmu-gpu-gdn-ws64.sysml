/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Quantitative Specification for `REQ-EMMU-48..49`:
 *   - REQ-EMMU-48: Standalone Plane-2 Gerbil-POO Prefill/Attention Module
 *     (`runtime/prefill-attention/`) & GPU Metal 3 Chunked-WY GDN Recurrence
 *     inside the Unified Single-CB (disjoint hybrid masks, immutable RO eval).
 *   - REQ-EMMU-49: Half-Core `WS64-2Bar` (`10,240 B <= 16,384 B` SRAM, FP16-direct
 *     `x_norm_h`), Parallel 256-Thread 6-Bucket GPU Coalescer & Concurrent
 *     `Shared || Sparse` Overlap (zero tail-wave bubbles).
 */

package KontinuumEmmuGpuGdnWs64 {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-EMMU-48'> GpuChunkedWyGdnAndPrefillModuleReq {
        doc /* Two independent standard Plane-2 Scheme modules (`runtime/oopp-prefill/`
             * & `runtime/epistemic-attention/`) + GPU Chunked-WY GDN linear recurrence
             * with immutable read-only speculative eval (`commit_len == 0` -> 0 COW
             * bytes), `commit_len <= T`, and strictly disjoint hybrid layer masks. */
    }

    requirement <'REQ-EMMU-49'> HalfCoreWs64AndSharedSparseOverlapReq {
        doc /* Quarter/Half-Core WS32/WS64-2Bar (`7,680 B` / `10,240 B <= 16,384 B`
             * SRAM, FP16-direct `x_norm_h`, 2 barriers/K32) + Parallel 256-thread GPU
             * Coalescer + Disjoint Concurrent `Shared || Sparse` GU/DN execution. */
    }

    part def OoppPrefillAndEpistemicAttentionSpec {
        attribute independentModules : Integer = 2; /* runtime/oopp-prefill/ + runtime/epistemic-attention/ */
        attribute standardFilesPerModule : Integer = 3; /* types.ss, objects.ss, interface.ss */
        attribute directFfiImports : Integer = 0;
        attribute gdnMaxChunk : Integer = 32;
        attribute gdnColStrip : Integer = 32;
        attribute hostSyncsPerWave : Integer = 0;
    }

    part def Ws64HalfCoreSpec {
        attribute mTile : Integer = 64;
        attribute nGu : Integer = 32;
        attribute nDn : Integer = 64;
        attribute strideHalf : Integer = 40;
        attribute barriersPerK32 : Integer = 2;
        attribute halfCoreSramCapBytes : Integer = 16384;
        attribute coalesceThreads : Integer = 256;
    }

    part prefillAttn : OoppPrefillAndEpistemicAttentionSpec;
    part ws64 : Ws64HalfCoreSpec;

    calc def Audit {
        (prefillAttn.independentModules == 2) and
        (prefillAttn.standardFilesPerModule == 3) and
        (prefillAttn.directFfiImports == 0) and
        (prefillAttn.gdnMaxChunk == 32) and
        (prefillAttn.gdnColStrip == 32) and
        (prefillAttn.hostSyncsPerWave == 0) and
        (((ws64.mTile + 2 * ws64.nGu) * ws64.strideHalf * 2) <= ws64.halfCoreSramCapBytes) and
        (((ws64.mTile + ws64.nDn) * ws64.strideHalf * 2) <= ws64.halfCoreSramCapBytes) and
        (ws64.barriersPerK32 == 2) and
        (ws64.coalesceThreads == 256)
    }

    assert constraint <'INV-EMMU-48-49'> { Audit() }
}
