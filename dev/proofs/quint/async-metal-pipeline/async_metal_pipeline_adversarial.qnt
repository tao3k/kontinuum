// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Suite for Kontinuum P1 Async Metal Pipeline.
// Proves all 5 safety invariants catch real GPU concurrency bug classes:
//   1. Mutant 1 (Free slab while GPU slot in_flight)    -> caught by `invNoGpuUseAfterFree`
//   2. Mutant 2 (Overwrite active GPU slot buffers)     -> caught by `invSlotBufferExclusivity`
//   3. Mutant 3 (Forget deferred release on fence)      -> caught by `invExactRefcountWithInflight` & `invZeroLeakAfterFenceDrain`
//   4. Mutant 4 (Out-of-order GPU fence retirement)     -> caught by `invDeterministicOrderPreserved`
//   5. Mutant 5 (Reallocate slab still pinned by GPU)   -> caught by `invNoGpuUseAfterFree`
module async_metal_pipeline_adversarial {
  import async_metal_pipeline.* from "./async_metal_pipeline"

  // Mutant 1: Cancel wipes slabRefcount to 0 even though GPU slot 0 still holds the slab!
  action buggyFreeWhileGpuInFlight(b: BranchId, s: SlabId): bool = all {
    branchState.get(b) == "active",
    anySlotUses(inflightSlabs, s),
    branchState' = branchState.set(b, "cancelled"),
    activeSlabs' = activeSlabs.set(b, Set()),
    ckptSlabs' = ckptSlabs.set(b, Set()),
    slabRefcount' = slabRefcount.set(s, 0),
    gpuSafe' = false,
    radixPinned' = radixPinned,
    slotState' = slotState,
    inflightSlabs' = inflightSlabs,
    slotEpoch' = slotEpoch,
    nextEpoch' = nextEpoch,
    retiredEpoch' = retiredEpoch,
    slotBufferClean' = slotBufferClean,
    orderPreserved' = orderPreserved,
  }

  // Mutant 2: CPU overwrites command slot 0 buffers while slot 0 is still `in_flight`!
  action buggyOverwriteInFlightSlot(slot: SlotId, b: BranchId): bool = all {
    slotState.get(slot) == "in_flight",
    branchState.get(b) == "active",
    slotBufferClean' = false,
    branchState' = branchState,
    activeSlabs' = activeSlabs,
    ckptSlabs' = ckptSlabs,
    radixPinned' = radixPinned,
    slotState' = slotState,
    inflightSlabs' = inflightSlabs,
    slotEpoch' = slotEpoch,
    nextEpoch' = nextEpoch,
    retiredEpoch' = retiredEpoch,
    slabRefcount' = slabRefcount,
    gpuSafe' = gpuSafe,
    orderPreserved' = orderPreserved,
  }

  // Mutant 3: GPU fence completes slot but forgets to decrement deferred slabRefcount!
  action buggyForgetDeferredRelease(slot: SlotId): bool = {
    val ep = slotEpoch.get(slot)
    all {
      slotState.get(slot) == "in_flight",
      ep == retiredEpoch + 1,
      slotState' = slotState.set(slot, "idle"),
      inflightSlabs' = inflightSlabs.set(slot, Set()),
      slotEpoch' = slotEpoch.set(slot, 0),
      retiredEpoch' = ep,
      // BUG: forgets to decrement slabRefcount for released inflightSlabs!
      slabRefcount' = slabRefcount,
      branchState' = branchState,
      activeSlabs' = activeSlabs,
      ckptSlabs' = ckptSlabs,
      radixPinned' = radixPinned,
      nextEpoch' = nextEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  // Mutant 4: Retires Slot 1 (epoch 2) ahead of Slot 0 (epoch 1)!
  action buggyOutOfOrderRetire(slot: SlotId): bool = {
    val ep = slotEpoch.get(slot)
    val nextInflight = inflightSlabs.set(slot, Set())
    val nextRefs = SLABS.mapBy(x => totalHolders(activeSlabs, ckptSlabs, radixPinned, nextInflight, x))
    all {
      slotState.get(slot) == "in_flight",
      ep > retiredEpoch + 1,
      slotState' = slotState.set(slot, "idle"),
      inflightSlabs' = nextInflight,
      slotEpoch' = slotEpoch.set(slot, 0),
      retiredEpoch' = ep,
      slabRefcount' = nextRefs,
      orderPreserved' = false,
      branchState' = branchState,
      activeSlabs' = activeSlabs,
      ckptSlabs' = ckptSlabs,
      radixPinned' = radixPinned,
      nextEpoch' = nextEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
    }
  }

  // Mutant 5: Reallocates slab `s` to a new branch while GPU slot still references `s`!
  action buggyReallocateInflightSlab(b: BranchId, s: SlabId): bool = {
    val nextAct = activeSlabs.set(b, Set(s))
    val nextCkpt = ckptSlabs.set(b, Set(s))
    val nextRefs = SLABS.mapBy(x => totalHolders(nextAct, nextCkpt, radixPinned, inflightSlabs, x))
    all {
      branchState.get(b) == "idle",
      anySlotUses(inflightSlabs, s),
      branchState' = branchState.set(b, "active"),
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      slabRefcount' = nextRefs,
      gpuSafe' = false,
      radixPinned' = radixPinned,
      slotState' = slotState,
      inflightSlabs' = inflightSlabs,
      slotEpoch' = slotEpoch,
      nextEpoch' = nextEpoch,
      retiredEpoch' = retiredEpoch,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  run mutant1CaughtByNoGpuUafTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(submitGpuWave(0, 1, 2, true))
      .then(buggyFreeWhileGpuInFlight(1, 2))
      .expect(not(invNoGpuUseAfterFree) and not(invExactRefcountWithInflight) and not(invAll))
  }

  run mutant2CaughtBySlotExclusivityTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(submitGpuWave(0, 1, 2, false))
      .then(buggyOverwriteInFlightSlot(0, 1))
      .expect(not(invSlotBufferExclusivity) and not(invAll))
  }

  run mutant3CaughtByZeroLeakAfterFenceTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(submitGpuWave(0, 1, 2, true))
      .then(cancelOrRollbackBranch(1, true))
      .then(buggyForgetDeferredRelease(0))
      .expect(not(invExactRefcountWithInflight) and not(invZeroLeakAfterFenceDrain) and not(invAll))
  }

  run mutant4CaughtByFifoOrderTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(admitBranch(2, 2, false))
      .then(submitGpuWave(0, 1, 3, false))
      .then(submitGpuWave(1, 2, 4, false))
      .then(buggyOutOfOrderRetire(1))
      .expect(not(invDeterministicOrderPreserved) and not(invAll))
  }

  run mutant5CaughtByReallocInflightTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(submitGpuWave(0, 1, 2, true))
      .then(cancelOrRollbackBranch(1, true))
      .then(buggyReallocateInflightSlab(2, 2))
      .expect(not(invNoGpuUseAfterFree) and not(invAll))
  }
}
