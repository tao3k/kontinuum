// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Specification: Layer Stream Coherency & Unified Memory Policy Closure.

package LayerStreamCoherency {
  private import ScalarValues::*;

  part def MemoryGovernorPolicySnapshot {
    attribute budgetMb : Integer;
    attribute softPct : Integer;
    attribute hardPct : Integer;
    attribute critPct : Integer;
    attribute rollingColdLayers : Integer;
    attribute policyEpoch : Integer;
    attribute reclaimColdMb : Integer;
    attribute mmapPeakMb : Integer;
    attribute pressureLevel : Integer;
    attribute thermalCapMw : Integer;
  }

  part def LowmemEnergyCoherencyStore {
    attribute readSlot : Integer;
    attribute writeSlot : Integer;
    attribute readGen : Integer;
    attribute writeGen : Integer;
    attribute streamLayerIdx : Integer;
    attribute workingSetKiB : Integer;
    attribute prefetchUs : Integer;
    attribute computeUs : Integer;
    attribute seqlockVersion : Integer;
    attribute closed : Boolean;
  }

  part def LayerStreamCoherencyCoordinator {
    attribute activeStart : Integer;
    attribute activeEnd : Integer;
    attribute prefetchStart : Integer;
    attribute prefetchEnd : Integer;
    attribute evictStart : Integer;
    attribute evictEnd : Integer;
    attribute coreStart : Integer;
    attribute coreEnd : Integer;
    attribute schedulerSwaps : Integer;
    attribute replacedSchedulersClosed : Integer;
    attribute activeSlotClobbers : Integer;
    attribute prefetchOverlaps : Integer;
    attribute coreClobbers : Integer;
    attribute tornPolicyReads : Integer;
    attribute cubeWakeupsUnderDistress : Integer;
  }

  requirement def AtomicPolicySnapshotOrderReq {
    doc /* REQ-LSC-1: Unified memory policy updates MUST publish an immutable snapshot with 50 <= softPct < hardPct < critPct <= 100 and zero torn policy reads. */
    attribute softPct : Integer;
    attribute hardPct : Integer;
    attribute critPct : Integer;
    attribute tornPolicyReads : Integer;
    require constraint {
      softPct >= 50 and softPct < hardPct and hardPct < critPct and critPct <= 100 and tornPolicyReads == 0
    }
  }

  requirement def MonotonicColdCreditCasReq {
    doc /* REQ-LSC-2: Reclaimable cold-layer credits and mmap peak tracking MUST update via lock-free CAS monotonic-max with zero lost updates. */
    attribute priorCreditMb : Integer;
    attribute candidateCreditMb : Integer;
    attribute recordedCreditMb : Integer;
    require constraint {
      recordedCreditMb >= priorCreditMb and recordedCreditMb >= candidateCreditMb
    }
  }

  requirement def DisjointPrefetchAndCoreProtectionReq {
    doc /* REQ-LSC-3: Lookahead cold-layer prefetch MUST be disjoint from the active slice and cold eviction MUST never overlap any pinned recurrent core. */
    attribute prefetchOverlaps : Integer;
    attribute coreClobbers : Integer;
    attribute activeSlotClobbers : Integer;
    require constraint {
      prefetchOverlaps == 0 and coreClobbers == 0 and activeSlotClobbers == 0
    }
  }

  requirement def ZeroSwapPingPongCoherencyReq {
    doc /* REQ-LSC-4: Generation-fenced two-slot ping-pong streaming MUST preserve readSlot != writeSlot, writeGen > readGen, workingSetKiB <= 524288, and prefetchUs <= computeUs. */
    attribute readSlot : Integer;
    attribute writeSlot : Integer;
    attribute readGen : Integer;
    attribute writeGen : Integer;
    attribute workingSetKiB : Integer;
    attribute prefetchUs : Integer;
    attribute computeUs : Integer;
    require constraint {
      readSlot != writeSlot and writeGen > readGen and workingSetKiB <= 524288 and prefetchUs <= computeUs
    }
  }

  requirement def PressureThermalAntitoneThrottleReq {
    doc /* REQ-LSC-5: Unified memory pressure escalation MUST monotonically tighten asymmetric-silicon thermal headroom so hard and critical pressure block 32000 mW Matrix Cube wakeups. */
    attribute pressureLevel : Integer;
    attribute thermalCapMw : Integer;
    attribute cubeWakeupsUnderDistress : Integer;
    require constraint {
      pressureLevel >= 0 and pressureLevel <= 3 and thermalCapMw >= 4000 and thermalCapMw <= 35000 and cubeWakeupsUnderDistress == 0
    }
  }

  requirement def UnwindSafeSeqlockAndExactOnceCloseReq {
    doc /* REQ-LSC-6: Seqlock critical sections MUST restore even parity on unwind and scheduler/store replacement or shutdown MUST close prior instances exactly once. */
    attribute seqlockParity : Integer;
    attribute schedulerSwaps : Integer;
    attribute replacedSchedulersClosed : Integer;
    require constraint {
      seqlockParity == 0 and replacedSchedulersClosed == schedulerSwaps
    }
  }

  part nominalLayerStreamWitness {
    part policy : MemoryGovernorPolicySnapshot {
      attribute :>> budgetMb = 5120;
      attribute :>> softPct = 80;
      attribute :>> hardPct = 92;
      attribute :>> critPct = 98;
      attribute :>> rollingColdLayers = 12;
      attribute :>> policyEpoch = 2;
      attribute :>> reclaimColdMb = 512;
      attribute :>> mmapPeakMb = 3200;
      attribute :>> pressureLevel = 2;
      attribute :>> thermalCapMw = 18000;
    }

    part store : LowmemEnergyCoherencyStore {
      attribute :>> readSlot = 0;
      attribute :>> writeSlot = 1;
      attribute :>> readGen = 2;
      attribute :>> writeGen = 3;
      attribute :>> streamLayerIdx = 2;
      attribute :>> workingSetKiB = 294912;
      attribute :>> prefetchUs = 120;
      attribute :>> computeUs = 220;
      attribute :>> seqlockVersion = 6;
      attribute :>> closed = false;
    }

    part coord : LayerStreamCoherencyCoordinator {
      attribute :>> activeStart = 0;
      attribute :>> activeEnd = 8;
      attribute :>> prefetchStart = 48;
      attribute :>> prefetchEnd = 56;
      attribute :>> evictStart = 56;
      attribute :>> evictEnd = 64;
      attribute :>> coreStart = 8;
      attribute :>> coreEnd = 32;
      attribute :>> schedulerSwaps = 1;
      attribute :>> replacedSchedulersClosed = 1;
      attribute :>> activeSlotClobbers = 0;
      attribute :>> prefetchOverlaps = 0;
      attribute :>> coreClobbers = 0;
      attribute :>> tornPolicyReads = 0;
      attribute :>> cubeWakeupsUnderDistress = 0;
    }

    requirement r1 : AtomicPolicySnapshotOrderReq {
      attribute :>> softPct = 80;
      attribute :>> hardPct = 92;
      attribute :>> critPct = 98;
      attribute :>> tornPolicyReads = 0;
    }
    requirement r2 : MonotonicColdCreditCasReq {
      attribute :>> priorCreditMb = 256;
      attribute :>> candidateCreditMb = 512;
      attribute :>> recordedCreditMb = 512;
    }
    requirement r3 : DisjointPrefetchAndCoreProtectionReq {
      attribute :>> prefetchOverlaps = 0;
      attribute :>> coreClobbers = 0;
      attribute :>> activeSlotClobbers = 0;
    }
    requirement r4 : ZeroSwapPingPongCoherencyReq {
      attribute :>> readSlot = 0;
      attribute :>> writeSlot = 1;
      attribute :>> readGen = 2;
      attribute :>> writeGen = 3;
      attribute :>> workingSetKiB = 294912;
      attribute :>> prefetchUs = 120;
      attribute :>> computeUs = 220;
    }
    requirement r5 : PressureThermalAntitoneThrottleReq {
      attribute :>> pressureLevel = 2;
      attribute :>> thermalCapMw = 18000;
      attribute :>> cubeWakeupsUnderDistress = 0;
    }
    requirement r6 : UnwindSafeSeqlockAndExactOnceCloseReq {
      attribute :>> seqlockParity = 0;
      attribute :>> schedulerSwaps = 1;
      attribute :>> replacedSchedulersClosed = 1;
    }
  }
}
