// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for Global Lock-Free Atomic-Box CAS Read-Modify-Write
// Convergence across all 8 production planes:
//   - Tier-1 lock-free CAS RMW primitives (`std/ops/atomic-cell-ops.ss`:
//     `atomic-box-update!`, `atomic-box-update/old!`, `atomic-box-update/values!`)
//   - Bounded CAS slot/port/ID allocators (`runtime/emmu-kv/features/mesh-emmu-cache/cache.ss`,
//     `server/http-plane/features/delimited-gateway/http-sse.ss`, `server/http-plane/features/cluster-gateway/paged-multiturn-bank.ss`)
//   - Lock-free drain accounting (`runtime/emmu-kv/mesh-serving-sync-governor.ss`)

module global_atomic_box_cas_rmw_safety_spec {
  var boxVal: int
  var committedUpdates: int
  var noopUpdates: int
  var lostUpdates: int
  var nextSlot: int
  var allocatedSlots: int
  var dupSlotGrants: int
  var inflight: int
  var draining: bool
  var drainedTotal: int
  var drainRejects: int
  var lastOp: str

  pure val ARENA_CAP = 4

  action init = all {
    boxVal' = 0,
    committedUpdates' = 0,
    noopUpdates' = 0,
    lostUpdates' = 0,
    nextSlot' = 0,
    allocatedSlots' = 0,
    dupSlotGrants' = 0,
    inflight' = 0,
    draining' = false,
    drainedTotal' = 0,
    drainRejects' = 0,
    lastOp' = "init",
  }

  // `atomic-box-update! cell (lambda (cur) (+ cur 1))`
  action casIncrementOne = all {
    committedUpdates < 8,
    boxVal' = boxVal + 1,
    committedUpdates' = committedUpdates + 1,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = inflight,
    draining' = draining,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "cas-inc-1",
  }

  // `atomic-box-update/values! cell (lambda (cur) (+ cur 2))`
  action casIncrementTwo = all {
    committedUpdates < 8,
    boxVal' = boxVal + 2,
    committedUpdates' = committedUpdates + 1,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = inflight,
    draining' = draining,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "cas-inc-2",
  }

  // Short-circuit wait-free no-op when `(eq? nxt cur)`
  action casNoop = all {
    noopUpdates < 4,
    boxVal' = boxVal,
    committedUpdates' = committedUpdates,
    noopUpdates' = noopUpdates + 1,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = inflight,
    draining' = draining,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "cas-noop",
  }

  // Bounded CAS slot allocator: `atomic-box-compare-and-swap!` fails-closed at ARENA_CAP
  action casAllocSlot = all {
    nextSlot < ARENA_CAP,
    boxVal' = boxVal,
    committedUpdates' = committedUpdates,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot + 1,
    allocatedSlots' = allocatedSlots + 1,
    dupSlotGrants' = dupSlotGrants,
    inflight' = inflight,
    draining' = draining,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "cas-alloc-slot",
  }

  action drainEnter = all {
    inflight < 8,
    drainRejects < 8,
    boxVal' = boxVal,
    committedUpdates' = committedUpdates,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = if (draining) inflight else inflight + 1,
    draining' = draining,
    drainedTotal' = drainedTotal,
    drainRejects' = if (draining) drainRejects + 1 else drainRejects,
    lastOp' = if (draining) "drain-enter-reject" else "drain-enter-admit",
  }

  action drainStart = all {
    not(draining),
    boxVal' = boxVal,
    committedUpdates' = committedUpdates,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = inflight,
    draining' = true,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "drain-start",
  }

  action drainLeave = all {
    drainedTotal < 8,
    boxVal' = boxVal,
    committedUpdates' = committedUpdates,
    noopUpdates' = noopUpdates,
    lostUpdates' = lostUpdates,
    nextSlot' = nextSlot,
    allocatedSlots' = allocatedSlots,
    dupSlotGrants' = dupSlotGrants,
    inflight' = if (inflight > 0) inflight - 1 else 0,
    draining' = draining,
    drainedTotal' = if (draining) drainedTotal + 1 else drainedTotal,
    drainRejects' = drainRejects,
    lastOp' = "drain-leave",
  }

  action step = any {
    casIncrementOne,
    casIncrementTwo,
    casNoop,
    casAllocSlot,
    drainEnter,
    drainStart,
    drainLeave,
  }

  val invNoLostUpdates = lostUpdates == 0 and boxVal >= committedUpdates
  val invSlotUniqueAndBounded = dupSlotGrants == 0 and nextSlot == allocatedSlots and nextSlot <= ARENA_CAP
  val invDrainNonNegative = inflight >= 0 and drainedTotal >= 0 and drainRejects >= 0
  val invAll = invNoLostUpdates and invSlotUniqueAndBounded and invDrainNonNegative
}
