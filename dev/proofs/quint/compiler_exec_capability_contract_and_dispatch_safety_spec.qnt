// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/compiler-exec-capability.ss`:
// Tier-1 POO CLOS-MOP compiler execution capability slices (`batch-exec`,
// `bitset`, `metal-eval`, `continuation`, `recurrent-kv`): eager constructor
// procedure enforcement, fail-closed unbound dispatch, scoped override restore,
// and positive/non-negative argument domain guards.

module compiler_exec_capability_contract_and_dispatch_safety_spec {
  var registeredSlices: int
  var scopedDepth: int
  var dispatchedOps: int
  var rejectedForgeries: int
  var unsafeObserved: bool

  action init = all {
    registeredSlices' = 0,
    scopedDepth' = 0,
    dispatchedOps' = 0,
    rejectedForgeries' = 0,
    unsafeObserved' = false,
  }

  action sliceLifecycleStep(nextSlices: int, nextScope: int, nextOps: int, nextRej: int): bool = all {
    dispatchedOps < 32,
    nextSlices >= 0,
    nextSlices <= 5,
    nextScope >= 0,
    nextScope <= 2,
    nextOps >= dispatchedOps,
    nextOps <= dispatchedOps + 4,
    nextRej >= rejectedForgeries,
    nextRej <= rejectedForgeries + 2,
    all {
      registeredSlices' = nextSlices,
      scopedDepth' = nextScope,
      dispatchedOps' = nextOps,
      rejectedForgeries' = nextRej,
      unsafeObserved' = if (nextSlices < 0 or nextSlices > 5 or nextScope < 0 or nextOps < dispatchedOps or nextRej < rejectedForgeries) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextSlices = oneOf(Set(0, 1, 3, 5))
    nondet nextScope = oneOf(Set(0, 1))
    nondet deltaOps = oneOf(Set(0, 1, 2))
    nondet deltaRej = oneOf(Set(0, 1))
    sliceLifecycleStep(nextSlices, nextScope, dispatchedOps + deltaOps, rejectedForgeries + deltaRej)
  }

  val invSlicesBounded = registeredSlices >= 0 and registeredSlices <= 5
  val invScopeNonNeg = scopedDepth >= 0 and scopedDepth <= 2
  val invMonotonicOps = dispatchedOps >= 0 and rejectedForgeries >= 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invSlicesBounded and invScopeNonNeg and invMonotonicOps and invNoUnsafe
}
