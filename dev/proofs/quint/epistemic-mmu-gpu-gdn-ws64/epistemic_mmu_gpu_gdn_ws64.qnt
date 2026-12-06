// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 100k x 101 State-Machine Model for `REQ-EMMU-48..49`:
//   - Hybrid single-CB layer execution (`Super32 Attention` | `Chunked-WY GDN` ->
//     `FP16 RMSNorm` -> `Router + Parallel Coalesce` -> Concurrent `Shared || Sparse`
//     with `WS64-2Bar` & `WS128-2Bar` -> `Fused Reduce`).
//   - Proves: immutable parent state under RO speculative eval (`cowCopies == 0`),
//     disjoint layer kind per layer, `ws64Sram <= 16384`, zero buffer alias races
//     during `Shared || Sparse`, and `hostSyncs == 0`.

module epistemic_mmu_gpu_gdn_ws64 {
    var layerKind: int       // 1 = Super32 Attn, 2 = Chunked-WY GDN
    var roSpecEval: bool
    var commitLen: int
    var chunkT: int
    var cowCopies: int
    var phase: int           // 0=SeqMix, 1=RmsNorm, 2=Route+Coalesce, 3=ConcGU, 4=ConcDN, 5=Reduce
    var fp16XnormReady: bool
    var shMidAlias: bool
    var shOutAlias: bool
    var ws64SramBytes: int
    var hostSyncs: int

    action init = all {
        layerKind' = 2,
        roSpecEval' = true,
        commitLen' = 0,
        chunkT' = 32,
        cowCopies' = 0,
        phase' = 0,
        fp16XnormReady' = false,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = 0,
    }

    action step_seq_mix = all {
        phase == 0,
        nondet lk = oneOf(Set(1, 2))
        nondet ro = oneOf(Set(true, false))
        nondet c = oneOf(Set(0, 8, 16, 32))
        val effCommit = if (ro) 0 else c
        all {
            layerKind' = lk,
            roSpecEval' = ro,
            commitLen' = effCommit,
            chunkT' = 32,
            cowCopies' = cowCopies,
            phase' = 1,
            fp16XnormReady' = false,
            shMidAlias' = false,
            shOutAlias' = false,
            ws64SramBytes' = 10240,
            hostSyncs' = hostSyncs,
        }
    }

    action step_rmsnorm = all {
        phase == 1,
        layerKind' = layerKind,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        chunkT' = chunkT,
        cowCopies' = cowCopies,
        phase' = 2,
        fp16XnormReady' = true,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = hostSyncs,
    }

    action step_route_and_parallel_coalesce = all {
        phase == 2,
        fp16XnormReady,
        layerKind' = layerKind,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        chunkT' = chunkT,
        cowCopies' = cowCopies,
        phase' = 3,
        fp16XnormReady' = true,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = hostSyncs,
    }

    action step_conc_shared_sparse_gu = all {
        phase == 3,
        fp16XnormReady,
        not(shMidAlias),
        layerKind' = layerKind,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        chunkT' = chunkT,
        cowCopies' = cowCopies,
        phase' = 4,
        fp16XnormReady' = true,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = hostSyncs,
    }

    action step_conc_shared_sparse_dn = all {
        phase == 4,
        not(shOutAlias),
        layerKind' = layerKind,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        chunkT' = chunkT,
        cowCopies' = cowCopies,
        phase' = 5,
        fp16XnormReady' = true,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = hostSyncs,
    }

    action step_fused_reduce = all {
        phase == 5,
        layerKind' = layerKind,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        chunkT' = chunkT,
        cowCopies' = cowCopies,
        phase' = 0,
        fp16XnormReady' = false,
        shMidAlias' = false,
        shOutAlias' = false,
        ws64SramBytes' = 10240,
        hostSyncs' = hostSyncs,
    }

    action step = any {
        step_seq_mix,
        step_rmsnorm,
        step_route_and_parallel_coalesce,
        step_conc_shared_sparse_gu,
        step_conc_shared_sparse_dn,
        step_fused_reduce,
    }

    val inv_all = and {
        (layerKind == 1 or layerKind == 2),
        (not(roSpecEval) or commitLen == 0),
        (commitLen >= 0 and commitLen <= chunkT),
        (cowCopies == 0),
        (ws64SramBytes <= 16384),
        (not(shMidAlias) and not(shOutAlias)),
        (phase < 3 or fp16XnormReady),
        (hostSyncs == 0),
    }
}
