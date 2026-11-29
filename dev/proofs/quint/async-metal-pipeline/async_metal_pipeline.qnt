// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum P1:
//   - Double-Buffered Asynchronous Metal GPU Completion Fence (`SLOTS = {0, 1}`)
//   - Deferred COW KV Slab Reclamation across concurrent SSE cancellation / SRFI-226 rollback
//   - Strict FIFO Epoch Retirement preserving 0-ULP cross-kernel batch invariance
module async_metal_pipeline {
  type SlotId = int
  type BranchId = int
  type SlabId = int
  type BranchState = str // "idle" | "active" | "done" | "cancelled"
  type SlotState = str   // "idle" | "in_flight"

  pure val SLOTS: Set[SlotId] = Set(0, 1)
  pure val BRANCHES: Set[BranchId] = Set(1, 2, 3)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6)

  var branchState: BranchId -> BranchState
  var activeSlabs: BranchId -> Set[SlabId]
  var ckptSlabs: BranchId -> Set[SlabId]
  var radixPinned: Set[SlabId]

  // Double-buffered Metal command slots + FIFO fence epochs
  var slotState: SlotId -> SlotState
  var inflightSlabs: SlotId -> Set[SlabId]
  var slotEpoch: SlotId -> int
  var nextEpoch: int
  var retiredEpoch: int

  // C11 atomic slab refcounts (CPU active + checkpoint + Radix + GPU in-flight pins)
  var slabRefcount: SlabId -> int

  // Safety ghost trackers
  var gpuSafe: bool
  var slotBufferClean: bool
  var orderPreserved: bool

  pure def totalHolders(
    act: BranchId -> Set[SlabId],
    ckpt: BranchId -> Set[SlabId],
    radix: Set[SlabId],
    inflight: SlotId -> Set[SlabId],
    s: SlabId
  ): int =
    BRANCHES.filter(b => act.get(b).contains(s)).size()
    + BRANCHES.filter(b => ckpt.get(b).contains(s)).size()
    + (if (radix.contains(s)) 1 else 0)
    + SLOTS.filter(k => inflight.get(k).contains(s)).size()

  pure def anySlotUses(inflight: SlotId -> Set[SlabId], s: SlabId): bool =
    SLOTS.exists(k => inflight.get(k).contains(s))

  action init = all {
    branchState' = BRANCHES.mapBy(_ => "idle"),
    activeSlabs' = BRANCHES.mapBy(_ => Set()),
    ckptSlabs' = BRANCHES.mapBy(_ => Set()),
    radixPinned' = Set(),
    slotState' = SLOTS.mapBy(_ => "idle"),
    inflightSlabs' = SLOTS.mapBy(_ => Set()),
    slotEpoch' = SLOTS.mapBy(_ => 0),
    nextEpoch' = 1,
    retiredEpoch' = 0,
    slabRefcount' = SLABS.mapBy(_ => 0),
    gpuSafe' = true,
    slotBufferClean' = true,
    orderPreserved' = true,
  }

  // 1. Admit branch with a strictly free slab (slabRefcount == 0 -> cannot alias any GPU in-flight slab).
  action admitBranch(b: BranchId, s: SlabId, pinRadix: bool): bool = {
    val nextAct = activeSlabs.set(b, Set(s))
    val nextCkpt = ckptSlabs.set(b, Set(s))
    val nextRadix = if (pinRadix) radixPinned.union(Set(s)) else radixPinned
    val nextRefs = SLABS.mapBy(x => totalHolders(nextAct, nextCkpt, nextRadix, inflightSlabs, x))
    all {
      branchState.get(b) == "idle",
      slabRefcount.get(s) == 0,
      not(anySlotUses(inflightSlabs, s)),
      branchState' = branchState.set(b, "active"),
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      radixPinned' = nextRadix,
      slabRefcount' = nextRefs,
      slotState' = slotState,
      inflightSlabs' = inflightSlabs,
      slotEpoch' = slotEpoch,
      nextEpoch' = nextEpoch,
      retiredEpoch' = retiredEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  // 2. Submit an asynchronous Metal GPU command buffer on an IDLE command slot (`slot in {0, 1}`).
  //    Retains (`c_kont_seq_retain`) all slabs referenced by the wave into `inflightSlabs[slot]`
  //    so concurrent CPU cancellation or rollback CANNOT free them until the GPU fence fires!
  action submitGpuWave(slot: SlotId, b: BranchId, newSuffixSlab: SlabId, appendNew: bool): bool = {
    val curSlabs = activeSlabs.get(b)
    val nextBranchSlabs = if (appendNew) curSlabs.union(Set(newSuffixSlab)) else curSlabs
    val nextAct = activeSlabs.set(b, nextBranchSlabs)
    val nextInflight = inflightSlabs.set(slot, nextBranchSlabs)
    val nextRefs = SLABS.mapBy(x => totalHolders(nextAct, ckptSlabs, radixPinned, nextInflight, x))
    all {
      slotState.get(slot) == "idle",
      branchState.get(b) == "active",
      (not(appendNew)) or (slabRefcount.get(newSuffixSlab) == 0 and not(anySlotUses(inflightSlabs, newSuffixSlab))),
      slotState' = slotState.set(slot, "in_flight"),
      inflightSlabs' = nextInflight,
      slotEpoch' = slotEpoch.set(slot, nextEpoch),
      nextEpoch' = nextEpoch + 1,
      activeSlabs' = nextAct,
      slabRefcount' = nextRefs,
      branchState' = branchState,
      ckptSlabs' = ckptSlabs,
      radixPinned' = radixPinned,
      retiredEpoch' = retiredEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  // 3. Concurrent CPU cancellation or SRFI-226 rollback WHILE a Metal GPU command buffer may still
  //    be `in_flight`! Releases CPU ownership only; GPU `inflightSlabs` keep refcount >= 1 until fence!
  action cancelOrRollbackBranch(b: BranchId, isCancel: bool): bool = {
    val nextAct = if (isCancel) activeSlabs.set(b, Set()) else activeSlabs.set(b, ckptSlabs.get(b))
    val nextCkpt = if (isCancel) ckptSlabs.set(b, Set()) else ckptSlabs
    val nextBState = if (isCancel) branchState.set(b, "cancelled") else branchState
    val nextRefs = SLABS.mapBy(x => totalHolders(nextAct, nextCkpt, radixPinned, inflightSlabs, x))
    all {
      branchState.get(b) == "active",
      branchState' = nextBState,
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      slabRefcount' = nextRefs,
      radixPinned' = radixPinned,
      slotState' = slotState,
      inflightSlabs' = inflightSlabs,
      slotEpoch' = slotEpoch,
      nextEpoch' = nextEpoch,
      retiredEpoch' = retiredEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  // 4. GPU Completion Fence Retirement (`completeGpuSlot`):
  //    Retires the oldest in-flight slot in strict FIFO epoch order (`slotEpoch == retiredEpoch + 1`),
  //    executing deferred slab release for all `inflightSlabs[slot]`!
  action completeGpuSlot(slot: SlotId): bool = {
    val ep = slotEpoch.get(slot)
    val nextInflight = inflightSlabs.set(slot, Set())
    val nextRefs = SLABS.mapBy(x => totalHolders(activeSlabs, ckptSlabs, radixPinned, nextInflight, x))
    all {
      slotState.get(slot) == "in_flight",
      ep == retiredEpoch + 1,
      slotState' = slotState.set(slot, "idle"),
      inflightSlabs' = nextInflight,
      slotEpoch' = slotEpoch.set(slot, 0),
      retiredEpoch' = ep,
      slabRefcount' = nextRefs,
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

  // 5. Normal branch completion (releases CPU active + checkpoint handles; GPU pins remain until fence).
  action finishBranch(b: BranchId): bool = {
    val nextAct = activeSlabs.set(b, Set())
    val nextCkpt = ckptSlabs.set(b, Set())
    val nextRefs = SLABS.mapBy(x => totalHolders(nextAct, nextCkpt, radixPinned, inflightSlabs, x))
    all {
      branchState.get(b) == "active",
      branchState' = branchState.set(b, "done"),
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      slabRefcount' = nextRefs,
      radixPinned' = radixPinned,
      slotState' = slotState,
      inflightSlabs' = inflightSlabs,
      slotEpoch' = slotEpoch,
      nextEpoch' = nextEpoch,
      retiredEpoch' = retiredEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  // 6. Clear Radix-TTL session pins (`DELETE /v1/sessions`).
  action clearRadix: bool = {
    val nextRadix = Set()
    val nextRefs = SLABS.mapBy(x => totalHolders(activeSlabs, ckptSlabs, nextRadix, inflightSlabs, x))
    all {
      radixPinned.size() > 0,
      radixPinned' = nextRadix,
      slabRefcount' = nextRefs,
      branchState' = branchState,
      activeSlabs' = activeSlabs,
      ckptSlabs' = ckptSlabs,
      slotState' = slotState,
      inflightSlabs' = inflightSlabs,
      slotEpoch' = slotEpoch,
      nextEpoch' = nextEpoch,
      retiredEpoch' = retiredEpoch,
      gpuSafe' = gpuSafe,
      slotBufferClean' = slotBufferClean,
      orderPreserved' = orderPreserved,
    }
  }

  action step = any {
    nondet b = BRANCHES.oneOf()
    nondet s = SLABS.oneOf()
    nondet pin = Set(true, false).oneOf()
    admitBranch(b, s, pin),

    nondet slot = SLOTS.oneOf()
    nondet b = BRANCHES.oneOf()
    nondet s = SLABS.oneOf()
    nondet app = Set(true, false).oneOf()
    submitGpuWave(slot, b, s, app),

    nondet b = BRANCHES.oneOf()
    nondet cancel = Set(true, false).oneOf()
    cancelOrRollbackBranch(b, cancel),

    nondet slot = SLOTS.oneOf()
    completeGpuSlot(slot),

    nondet b = BRANCHES.oneOf()
    finishBranch(b),

    clearRadix,
  }

  // ==================== SAFETY INVARIANTS ====================

  // Inv 1: Zero GPU Use-After-Free — every in-flight GPU slab MUST have refcount > 0.
  val invNoGpuUseAfterFree: bool = and {
    gpuSafe,
    SLOTS.forall(k =>
      (slotState.get(k) == "in_flight")
        implies inflightSlabs.get(k).forall(s => slabRefcount.get(s) > 0)),
  }

  // Inv 2: Double-Buffered Command Slot Exclusivity.
  val invSlotBufferExclusivity: bool = and {
    slotBufferClean,
    SLOTS.forall(k => (slotState.get(k) == "idle") implies (inflightSlabs.get(k).size() == 0)),
  }

  // Inv 3: Exact COW Slab Refcount Conservation including in-flight GPU pins.
  val invExactRefcountWithInflight: bool =
    SLABS.forall(s =>
      slabRefcount.get(s) == totalHolders(activeSlabs, ckptSlabs, radixPinned, inflightSlabs, s))

  // Inv 4: Strict FIFO GPU Fence Retirement Order (preserving 0-ULP determinism).
  val invDeterministicOrderPreserved: bool = and {
    orderPreserved,
    retiredEpoch < nextEpoch,
  }

  // Inv 5: Zero Slab Leak once branches drain, GPU fences retire, and Radix clears.
  val invZeroLeakAfterFenceDrain: bool =
    (BRANCHES.forall(b => branchState.get(b) != "active")
     and SLOTS.forall(k => slotState.get(k) == "idle")
     and radixPinned.size() == 0)
      implies SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = and {
    invNoGpuUseAfterFree,
    invSlotBufferExclusivity,
    invExactRefcountWithInflight,
    invDeterministicOrderPreserved,
    invZeroLeakAfterFenceDrain,
  }

  // ==================== ADVERSARIAL INTERLEAVING TRACE ====================

  // Adversarial Trace: Cancel B1 WHILE GPU Slot 0 is actively executing on B1's slab,
  // while simultaneously pipelining B2 on GPU Slot 1 (double-buffered overlap!).
  run adversarialCancelWhileGpuInFlightTest = {
    init
      .then(admitBranch(1, 1, true))
      .then(admitBranch(2, 2, false))
      .then(submitGpuWave(0, 1, 3, true))   // Slot 0 in_flight on slabs {1, 3}, epoch 1
      .then(submitGpuWave(1, 2, 4, true))   // Slot 1 pipelined in_flight on slabs {2, 4}, epoch 2
      .then(cancelOrRollbackBranch(1, true)) // B1 cancelled mid-flight! Slabs {1, 3} MUST remain pinned!
      .expect(
        branchState.get(1) == "cancelled"
        and slabRefcount.get(3) == 1        // Still pinned by GPU Slot 0 (no UAF!)
        and slabRefcount.get(1) == 2        // Pinned by Radix + GPU Slot 0
        and invAll
      )
      .then(completeGpuSlot(0))             // GPU Slot 0 fence fires -> deferred release frees slab 3!
      .expect(
        slabRefcount.get(3) == 0
        and slabRefcount.get(1) == 1        // Only Radix remains
        and slotState.get(0) == "idle"
        and slotState.get(1) == "in_flight"
        and invAll
      )
      .then(completeGpuSlot(1))
      .then(finishBranch(2))
      .then(clearRadix)
      .expect(invAll and SLABS.forall(s => slabRefcount.get(s) == 0))
  }
}
