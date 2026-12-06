// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-44: Apple Silicon 6-Bucket Weight-Stationary 2-Barrier M128 AMX
//                  (15,360 B <= 16,384 B half-core SRAM, maxTTPG = 1024) &
//                  Concurrent Encoder (MTLDispatchTypeConcurrent) Shared+Sparse Overlap
//   - REQ-EMMU-45: Platform-Neutral Mass-Preserving Dynamic Top-K / Confidence-Gated
//                  Router Pruning (kont_emmu_dynamic_topk.h, 5000..10000 bps floor)

package KontinuumEmmuWs128ConcurrentDynK {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-44'> ws128TwoBarrierConcurrentAmx : 'KontinuumInvariant' {
        doc /* Bucket-5 Weight-Stationary M128xN32xK32 (GU) and M128xN64xK32 (DN)
             * MUST fit within half-core SRAM (15,360 B <= 16,384 B) using exactly
             * 2 barriers per K=32 step, and concurrent encoder barriers MUST isolate
             * all 4 producer-consumer Full-FFN edges with zero race hazards. */
    }

    requirement <'REQ-EMMU-45'> massPreservingDynamicTopK : 'KontinuumInvariant' {
        doc /* Confidence-gated Dynamic Top-K pruning MUST enforce 1 <= k_min <= k_eff <= k_max <= 16,
             * retain cumulative probability mass >= mass_threshold_bps (with 10000 bps guaranteeing
             * k_eff == k_max), renormalize retained weights to 10000 bps, and mark pruned slots
             * with sentinel 0xFFFFFFFF skipped at zero FLOPs by GPU coalescers. */
    }

    part def Ws128ConcurrentWitness {
        attribute mTile : Integer;
        attribute kTile : Integer;
        attribute strideHalves : Integer;
        attribute guSramBytes : Integer;
        attribute dnSramBytes : Integer;
        attribute barriersPerK32 : Integer;
        attribute bucketCount : Integer;
        attribute concurrentStageBarriers : Integer;
        attribute maxTotalThreadsPerTg : Integer;
    }

    part def DynTopKWitness {
        attribute kMin : Integer;
        attribute kMax : Integer;
        attribute threshBps : Integer;
        attribute kEff : Integer;
        attribute retainedMassBps : Integer;
        attribute renormSumBps : Integer;
    }

    part apple8Ws128Concurrent : Ws128ConcurrentWitness {
        attribute :>> mTile = 128;
        attribute :>> kTile = 32;
        attribute :>> strideHalves = 40;
        attribute :>> guSramBytes = 15360;
        attribute :>> dnSramBytes = 15360;
        attribute :>> barriersPerK32 = 2;
        attribute :>> bucketCount = 6;
        attribute :>> concurrentStageBarriers = 4;
        attribute :>> maxTotalThreadsPerTg = 1024;
    }

    part dynTopKExact10000 : DynTopKWitness {
        attribute :>> kMin = 4;
        attribute :>> kMax = 8;
        attribute :>> threshBps = 10000;
        attribute :>> kEff = 8;
        attribute :>> retainedMassBps = 10000;
        attribute :>> renormSumBps = 10000;
    }

    part dynTopKAdaptive9000 : DynTopKWitness {
        attribute :>> kMin = 4;
        attribute :>> kMax = 8;
        attribute :>> threshBps = 9000;
        attribute :>> kEff = 5;
        attribute :>> retainedMassBps = 9350;
        attribute :>> renormSumBps = 10000;
    }

    calc def AuditWs128 {
        in w : Ws128ConcurrentWitness;
        return ok : Boolean =
            (w.mTile == 128) and
            (w.kTile == 32) and
            (w.strideHalves == 40) and
            (w.guSramBytes == 15360) and (w.guSramBytes <= 16384) and
            (w.dnSramBytes == 15360) and (w.dnSramBytes <= 16384) and
            (w.barriersPerK32 == 2) and
            (w.bucketCount == 6) and
            (w.concurrentStageBarriers >= 4) and
            (w.maxTotalThreadsPerTg == 1024);
    }

    calc def AuditDynTopK {
        in d : DynTopKWitness;
        return ok : Boolean =
            (d.kMax >= 1) and (d.kMax <= 16) and
            (d.kMin >= 1) and (d.kMin <= d.kMax) and
            (d.threshBps >= 5000) and (d.threshBps <= 10000) and
            (d.kEff >= d.kMin) and (d.kEff <= d.kMax) and
            ((d.threshBps != 10000) or (d.kEff == d.kMax)) and
            (d.retainedMassBps >= d.threshBps) and (d.retainedMassBps <= 10000) and
            (d.renormSumBps == 10000);
    }

    calc def Audit {
        return ok : Boolean =
            AuditWs128(apple8Ws128Concurrent) and
            AuditDynTopK(dynTopKExact10000) and
            AuditDynTopK(dynTopKAdaptive9000);
    }
}
