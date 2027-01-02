// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural, Optical-Chain & Failover Contract:
//   31.10.42 — Multi-Switch Disaggregated Optical CXL / UnifiedBus Hash-Chained `256B`
//   `Super32` Scatter-Gather DMA (`Kernel.bitplane-dma +cxl-ub-chained-dma`, `REQ-EDVM-47`)
//   and `Router.disaggregated-failover` x `Server.HttpPlane` `Bucket-3` Ping-Pong Zero-Tear
//   `SIGKILL` Zero-Re-Prefill Takeover with Monotonic Write-Ahead Causal Tombstone Join
//   (`REQ-EDVM-48`).
//
// Modularized as a dedicated `< 240 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC` (`< 800 LOC`).

package KontinuumEdvmCxlUbChainedDmaAndBucket3Failover {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-47'> KernelOpticalCxlUbChained256bSuper32DmaReq {
        doc /* `Kernel.bitplane-dma` (`+cxl-ub-chained-dma`) SHALL obey strict downward
             * Nine-Plane ownership (`KERNEL_IMPORTS_HIGHER == 0`), link multi-switch
             * optical CXL/UnifiedBus `256-byte` (`32 x u64`) `Super32` scatter-gather
             * descriptors via GF(2) `rotl60` hash chaining (`prev_seal_u60 -> next_seal_u60`),
             * preserve `Zone-0` local pin immunity (`0` remote `Zone-0` evacuations), exclude
             * `DRed` zombies across all disaggregated pools, strictly dominate dense remote
             * fetching in both physical bytes and optical picojoules, fail closed on any
             * mid-chain tamper or stale remote pool epoch, and gracefully fall back to the
             * local `S0/S1` exact path when optical link `BER` degrades below the Shannon floor. */
    }

    requirement <'REQ-EDVM-48'> RouterBucket3PingPongDisaggregatedSigkillFailoverReq {
        doc /* `Router.disaggregated-failover` and `Server.HttpPlane` SHALL compose
             * `Kernel.bitplane-dma`, `Runtime.emmu-kv (+dual-view-isolation)`, and
             * `Runtime.oopp (+block-isolated-attention)` strictly downward via `prefix-in`,
             * stage quaternary cuts into the inactive `Bucket-3` Ping-Pong slot with `0`
             * torn active reads, execute `SIGKILL` hot-takeover with `re_prefill_tokens == 0`
             * and `tail_replay_tokens < 16` only when optical chain integrity and remote
             * pool epochs verify (or degraded-BER local `S0/S1` fallback is active), join
             * post-eviction write-ahead causal tombstones monotonically (`0` resurrection leaks),
             * and discharge policy tuning via `1/5` `LeanPoo` `closePending` recertification. */
    }

    part def EdvmCxlUbChainedDmaAndBucket3FailoverContract {
        attribute upwardPlaneDependencyCycles : Integer;
        attribute descriptorBytes : Integer;
        attribute hopCount : Integer;
        attribute chainLinkageValid : Boolean;
        attribute remotePoolEpochsCurrent : Boolean;
        attribute zone0RemoteViolations : Integer;
        attribute dredZombieSegmentsPacked : Integer;
        attribute opticalBerExpNeg : Integer;
        attribute minOpticalBerExpNeg : Integer;
        attribute fallbackLocalS0S1Active : Boolean;
        attribute chainedSgBytes : Integer;
        attribute denseRemoteBytes : Integer;
        attribute opticalChainedEnergyPj : Integer;
        attribute denseRemoteEnergyPj : Integer;
        attribute activeSlotTornReads : Integer;
        attribute rePrefillTokens : Integer;
        attribute replayedTailTokens : Integer;
        attribute maxTailReplayTokens : Integer;
        attribute effectiveDredEpoch : Integer;
        attribute tombstoneDredEpoch : Integer;
        attribute tombstoneResurrectionLeaks : Integer;
        attribute dualViewAndOoppIsolated : Boolean;
        attribute closePendingCertMask : Integer;
        attribute requiredFullCertMask : Integer;
    }

    calc def CxlUbChainedDmaAndBucket3FailoverAdmitted {
        in c : EdvmCxlUbChainedDmaAndBucket3FailoverContract;
        return ok : Boolean =
            (c.upwardPlaneDependencyCycles == 0) and
            (c.descriptorBytes == 256) and
            (c.hopCount >= 1) and
            (c.zone0RemoteViolations == 0) and
            (c.dredZombieSegmentsPacked == 0) and
            ((c.chainLinkageValid and c.remotePoolEpochsCurrent and
              (c.opticalBerExpNeg >= c.minOpticalBerExpNeg) and
              (c.chainedSgBytes < c.denseRemoteBytes) and
              (c.opticalChainedEnergyPj < c.denseRemoteEnergyPj)) or
             ((c.opticalBerExpNeg < c.minOpticalBerExpNeg) and c.fallbackLocalS0S1Active)) and
            (c.activeSlotTornReads == 0) and
            (c.rePrefillTokens == 0) and
            (c.replayedTailTokens <= c.maxTailReplayTokens) and
            (c.maxTailReplayTokens <= 15) and
            (c.effectiveDredEpoch >= c.tombstoneDredEpoch) and
            (c.tombstoneResurrectionLeaks == 0) and
            c.dualViewAndOoppIsolated and
            (c.closePendingCertMask == c.requiredFullCertMask);
    }

    // Positive Witnesses (2)
    part admittedThreeHopOpticalCxlUbAndBucket3ZeroReprefillTakeover : EdvmCxlUbChainedDmaAndBucket3FailoverContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> hopCount = 3;
        attribute :>> chainLinkageValid = true;
        attribute :>> remotePoolEpochsCurrent = true;
        attribute :>> zone0RemoteViolations = 0;
        attribute :>> dredZombieSegmentsPacked = 0;
        attribute :>> opticalBerExpNeg = 15;
        attribute :>> minOpticalBerExpNeg = 12;
        attribute :>> fallbackLocalS0S1Active = false;
        attribute :>> chainedSgBytes = 3584;
        attribute :>> denseRemoteBytes = 36864;
        attribute :>> opticalChainedEnergyPj = 143360;
        attribute :>> denseRemoteEnergyPj = 1474560;
        attribute :>> activeSlotTornReads = 0;
        attribute :>> rePrefillTokens = 0;
        attribute :>> replayedTailTokens = 5;
        attribute :>> maxTailReplayTokens = 15;
        attribute :>> effectiveDredEpoch = 9;
        attribute :>> tombstoneDredEpoch = 9;
        attribute :>> tombstoneResurrectionLeaks = 0;
        attribute :>> dualViewAndOoppIsolated = true;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    part admittedDegradedBerGracefulLocalS0S1FallbackTakeover : EdvmCxlUbChainedDmaAndBucket3FailoverContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> hopCount = 2;
        attribute :>> chainLinkageValid = false;
        attribute :>> remotePoolEpochsCurrent = true;
        attribute :>> zone0RemoteViolations = 0;
        attribute :>> dredZombieSegmentsPacked = 0;
        attribute :>> opticalBerExpNeg = 7;
        attribute :>> minOpticalBerExpNeg = 12;
        attribute :>> fallbackLocalS0S1Active = true;
        attribute :>> chainedSgBytes = 0;
        attribute :>> denseRemoteBytes = 16384;
        attribute :>> opticalChainedEnergyPj = 0;
        attribute :>> denseRemoteEnergyPj = 655360;
        attribute :>> activeSlotTornReads = 0;
        attribute :>> rePrefillTokens = 0;
        attribute :>> replayedTailTokens = 4;
        attribute :>> maxTailReplayTokens = 15;
        attribute :>> effectiveDredEpoch = 6;
        attribute :>> tombstoneDredEpoch = 6;
        attribute :>> tombstoneResurrectionLeaks = 0;
        attribute :>> dualViewAndOoppIsolated = true;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    // Negative Adversarial Counterexample Witnesses (2)
    part rejectedTamperedChainOrRemoteZone0OpticalDma : EdvmCxlUbChainedDmaAndBucket3FailoverContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> hopCount = 3;
        attribute :>> chainLinkageValid = false;
        attribute :>> remotePoolEpochsCurrent = false;
        attribute :>> zone0RemoteViolations = 1;
        attribute :>> dredZombieSegmentsPacked = 0;
        attribute :>> opticalBerExpNeg = 15;
        attribute :>> minOpticalBerExpNeg = 12;
        attribute :>> fallbackLocalS0S1Active = false;
        attribute :>> chainedSgBytes = 3584;
        attribute :>> denseRemoteBytes = 36864;
        attribute :>> opticalChainedEnergyPj = 143360;
        attribute :>> denseRemoteEnergyPj = 1474560;
        attribute :>> activeSlotTornReads = 0;
        attribute :>> rePrefillTokens = 0;
        attribute :>> replayedTailTokens = 5;
        attribute :>> maxTailReplayTokens = 15;
        attribute :>> effectiveDredEpoch = 9;
        attribute :>> tombstoneDredEpoch = 9;
        attribute :>> tombstoneResurrectionLeaks = 0;
        attribute :>> dualViewAndOoppIsolated = true;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }

    part rejectedNonMonotonicTombstoneResurrectionOrExcessTailFailover : EdvmCxlUbChainedDmaAndBucket3FailoverContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> hopCount = 3;
        attribute :>> chainLinkageValid = true;
        attribute :>> remotePoolEpochsCurrent = true;
        attribute :>> zone0RemoteViolations = 0;
        attribute :>> dredZombieSegmentsPacked = 0;
        attribute :>> opticalBerExpNeg = 15;
        attribute :>> minOpticalBerExpNeg = 12;
        attribute :>> fallbackLocalS0S1Active = false;
        attribute :>> chainedSgBytes = 3584;
        attribute :>> denseRemoteBytes = 36864;
        attribute :>> opticalChainedEnergyPj = 143360;
        attribute :>> denseRemoteEnergyPj = 1474560;
        attribute :>> activeSlotTornReads = 1;
        attribute :>> rePrefillTokens = 64;
        attribute :>> replayedTailTokens = 16;
        attribute :>> maxTailReplayTokens = 15;
        attribute :>> effectiveDredEpoch = 3;
        attribute :>> tombstoneDredEpoch = 9;
        attribute :>> tombstoneResurrectionLeaks = 1;
        attribute :>> dualViewAndOoppIsolated = false;
        attribute :>> closePendingCertMask = 31;
        attribute :>> requiredFullCertMask = 31;
    }
}
