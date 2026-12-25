// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-38: GPU-Resident 5-Bucket Heterogeneous Indirect Coalescer &
//                  Zero-Staging Streaming SIMD GEMV (`M1..4`) Roofline Fast Path
//   - REQ-EMMU-39: Hardware-Telemetry Active-RSS Watermark, Multi-Model Wired-Stratum
//                  Budget Guard & Routing-Entropy Q2 Cold-Tail Circuit-Breaker

package KontinuumEmmuBucketedGemvRssGuard {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-38'> heterogeneousBucketedIndirectAndStreamingGemv : 'KontinuumInvariant' {
        doc /* The Apple Silicon Metal 3 VPT MoE actuator MUST partition every layer's
             * coalesced expert groups on GPU by actual per-group token count into 5 open,
             * disjoint indirect buckets (`M1..4` zero-staging streaming SIMD GEMV, `M8`,
             * `M16`, `M32`, and 256-thread `M64` 2D-Mesh AMX). Bucket 0 MUST execute with
             * zero threadgroup weight staging and zero K-loop barriers (`<= 64 B` SRAM),
             * saturating unified DRAM bandwidth for both `B=1` single-stream decode and
             * high-entropy sparse expert scatter while preserving `M64` peak throughput
             * for clustered hot experts. */
    }

    requirement <'REQ-EMMU-39'> activeRssWiredBudgetAndEntropyCircuitBreaker : 'KontinuumInvariant' {
        doc /* The platform-neutral Plane-3 residency guard (`csrc/include/kont_emmu_residency_guard.h`)
             * and Plane-2 Gerbil-POO `ResidencyHealthGuardProto.` MUST enforce fail-closed
             * multi-model wired-stratum budgets (`self_wired + peer_wired <= gpu_ws * wired_bps / 10000`),
             * Active-RSS watermarks (`active_rss + wave_bytes <= host_ram * rss_bps / 10000`),
             * high-entropy scatter `Q2_0_EMMU` cold-tail demotion, and hardware page-in /
             * major-fault circuit-breaker trips so co-resident multi-model alternation NEVER
             * collapses into silent IOGPU eviction or NVMe swap thrashing. */
    }

    part def BucketedGemvWitness {
        attribute bucketCount : Integer;
        attribute gemvMaxToks : Integer;
        attribute gemvSramBytes : Integer;
        attribute halfCoreSramBytes : Integer;
        attribute b1Bucket : Integer;
        attribute b4Bucket : Integer;
        attribute b8Bucket : Integer;
        attribute b16Bucket : Integer;
        attribute b32Bucket : Integer;
        attribute b64Bucket : Integer;
        attribute valid : Boolean;
    }

    part def ResidencyGuardWitness {
        attribute hostRamMiB : Integer;
        attribute gpuWsMiB : Integer;
        attribute wiredCeilingMiB : Integer;
        attribute rssCeilingMiB : Integer;
        attribute selfWiredMiB : Integer;
        attribute peerWiredMiB : Integer;
        attribute scatterBps : Integer;
        attribute scatterThresholdBps : Integer;
        attribute deltaPageins : Integer;
        attribute pageinTripPages : Integer;
        attribute demoteColdQ2 : Boolean;
        attribute tripBreaker : Boolean;
        attribute admitWithoutShed : Boolean;
    }

    part apple8BucketedGemv : BucketedGemvWitness {
        attribute :>> bucketCount = 5;
        attribute :>> gemvMaxToks = 4;
        attribute :>> gemvSramBytes = 64;
        attribute :>> halfCoreSramBytes = 16384;
        attribute :>> b1Bucket = 0;
        attribute :>> b4Bucket = 0;
        attribute :>> b8Bucket = 1;
        attribute :>> b16Bucket = 2;
        attribute :>> b32Bucket = 3;
        attribute :>> b64Bucket = 4;
        attribute :>> valid = true;
    }

    part safeCoResidentMixedStrata : ResidencyGuardWitness {
        // 32 GiB host (32768 MiB), 24.96 GiB GPU WS (25559 MiB), 80% ceilings => 20447 MiB wired / 26214 MiB RSS.
        // Co-resident Hot-Q4 + Cold-Q2_0_EMMU: 9800 + 7300 = 17100 MiB <= 20447 MiB wired ceiling!
        attribute :>> hostRamMiB = 32768;
        attribute :>> gpuWsMiB = 25559;
        attribute :>> wiredCeilingMiB = 20447;
        attribute :>> rssCeilingMiB = 26214;
        attribute :>> selfWiredMiB = 9800;
        attribute :>> peerWiredMiB = 7300;
        attribute :>> scatterBps = 2500;
        attribute :>> scatterThresholdBps = 4000;
        attribute :>> deltaPageins = 0;
        attribute :>> pageinTripPages = 16384;
        attribute :>> demoteColdQ2 = false;
        attribute :>> tripBreaker = false;
        attribute :>> admitWithoutShed = true;
    }

    part adversarialMonolithicOversub : ResidencyGuardWitness {
        // Adversarial monolithic 22.46 GiB + 13.45 GiB = 35.91 GiB > 20.4 GiB wired ceiling -> MUST TRIP!
        attribute :>> hostRamMiB = 32768;
        attribute :>> gpuWsMiB = 25559;
        attribute :>> wiredCeilingMiB = 20447;
        attribute :>> rssCeilingMiB = 26214;
        attribute :>> selfWiredMiB = 22999;
        attribute :>> peerWiredMiB = 13772;
        attribute :>> scatterBps = 8670;
        attribute :>> scatterThresholdBps = 4000;
        attribute :>> deltaPageins = 912656;
        attribute :>> pageinTripPages = 16384;
        attribute :>> demoteColdQ2 = true;
        attribute :>> tripBreaker = true;
        attribute :>> admitWithoutShed = false;
    }

    calc def AuditBucketedGemv {
        in w : BucketedGemvWitness;
        return ok : Boolean =
            w.valid and
            (w.bucketCount == 5) and
            (w.gemvMaxToks == 4) and
            (w.gemvSramBytes <= w.halfCoreSramBytes) and
            (w.b1Bucket == 0) and (w.b4Bucket == 0) and
            (w.b8Bucket == 1) and (w.b16Bucket == 2) and
            (w.b32Bucket == 3) and (w.b64Bucket == 4);
    }

    calc def AuditGuardWitness {
        in g : ResidencyGuardWitness;
        return ok : Boolean =
            (g.wiredCeilingMiB <= g.gpuWsMiB) and
            (g.rssCeilingMiB <= g.hostRamMiB) and
            (if (g.selfWiredMiB + g.peerWiredMiB > g.wiredCeilingMiB or g.deltaPageins >= g.pageinTripPages)
                ? (g.tripBreaker and not g.admitWithoutShed)
                else (not g.tripBreaker and g.admitWithoutShed)) and
            (if (g.scatterBps >= g.scatterThresholdBps) ? g.demoteColdQ2 else true);
    }

    calc def Audit {
        return ok : Boolean =
            AuditBucketedGemv(apple8BucketedGemv) and
            AuditGuardWitness(safeCoResidentMixedStrata) and
            AuditGuardWitness(adversarialMonolithicOversub);
    }
}
