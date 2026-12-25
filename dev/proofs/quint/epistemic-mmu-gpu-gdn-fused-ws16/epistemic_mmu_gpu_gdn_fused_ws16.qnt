// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 100k x 101 State-Machine Model for `REQ-EMMU-50..51`:
//   - Split-Stage Half-Core GPU GDN (`12,800 B <= 16,384 B`, shared L2 Gram,
//     `T=1` fast decode path) + Fused `DynK-Softmax + Parallel 6-Bucket Coalescer`
//     (eliminating intermediate `ids` DRAM round-trip & 1 barrier/layer) +
//     Quarter-Core `WS16-2Bar` (`6,400 B <= 16,384 B`).

module epistemic_mmu_gpu_gdn_fused_ws16 {
    var chunkT: int
    var roSpecEval: bool
    var commitLen: int
    var gramReady: bool
    var gdnSweepSram: int
    var ws16Sram: int
    var fusedDone: bool
    var phase: int // 0=GramOrT1, 1=GdnSweep, 2=RmsNorm, 3=RouterLogits, 4=FusedDynKCoalesce, 5=ConcGU, 6=ConcDN, 7=Reduce
    var hostSyncs: int

    action init = all {
        chunkT' = 32,
        roSpecEval' = true,
        commitLen' = 0,
        gramReady' = false,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = false,
        phase' = 0,
        hostSyncs' = 0,
    }

    action step_gram_or_t1 = all {
        phase == 0,
        nondet t = oneOf(Set(1, 16, 32))
        nondet ro = oneOf(Set(true, false))
        nondet c = oneOf(Set(0, 1, 16, 32))
        val cClamped = if (c > t) t else c
        val effCommit = if (ro) 0 else cClamped
        all {
            chunkT' = t,
            roSpecEval' = ro,
            commitLen' = effCommit,
            gramReady' = true,
            gdnSweepSram' = 12800,
            ws16Sram' = 6400,
            fusedDone' = false,
            phase' = if (t == 1) 2 else 1,
            hostSyncs' = hostSyncs,
        }
    }

    action step_gdn_sweep = all {
        phase == 1,
        gramReady,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = true,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = false,
        phase' = 2,
        hostSyncs' = hostSyncs,
    }

    action step_rmsnorm = all {
        phase == 2,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = gramReady,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = false,
        phase' = 3,
        hostSyncs' = hostSyncs,
    }

    action step_router_logits = all {
        phase == 3,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = gramReady,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = false,
        phase' = 4,
        hostSyncs' = hostSyncs,
    }

    action step_fused_dynk_coalesce = all {
        phase == 4,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = gramReady,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = true,
        phase' = 5,
        hostSyncs' = hostSyncs,
    }

    action step_conc_gu = all {
        phase == 5,
        fusedDone,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = gramReady,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = true,
        phase' = 6,
        hostSyncs' = hostSyncs,
    }

    action step_conc_dn = all {
        phase == 6,
        fusedDone,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = gramReady,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = true,
        phase' = 7,
        hostSyncs' = hostSyncs,
    }

    action step_reduce = all {
        phase == 7,
        chunkT' = chunkT,
        roSpecEval' = roSpecEval,
        commitLen' = commitLen,
        gramReady' = false,
        gdnSweepSram' = 12800,
        ws16Sram' = 6400,
        fusedDone' = false,
        phase' = 0,
        hostSyncs' = hostSyncs,
    }

    action step = any {
        step_gram_or_t1,
        step_gdn_sweep,
        step_rmsnorm,
        step_router_logits,
        step_fused_dynk_coalesce,
        step_conc_gu,
        step_conc_dn,
        step_reduce,
    }

    val inv_all = and {
        (chunkT >= 1 and chunkT <= 32),
        (not(roSpecEval) or commitLen == 0),
        (commitLen >= 0 and commitLen <= chunkT),
        (gdnSweepSram <= 16384),
        (ws16Sram <= 16384),
        (phase != 1 or gramReady),
        (phase < 5 or fusedDone),
        (hostSyncs == 0),
    }
}
