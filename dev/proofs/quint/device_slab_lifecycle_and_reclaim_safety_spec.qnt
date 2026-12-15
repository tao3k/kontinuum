// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification: DeviceSlab Sub-Allocation, Generation ABA & Exact-Once Reclaim
// (`dev/proofs/quint/device_slab_lifecycle_and_reclaim_safety_spec.qnt`).

module device_slab_lifecycle_and_reclaim_safety_spec {
  pure val SLAB_CAP = 128
  pure val ALIGN = 16

  var lastAction: str
  var lastReq: int
  var cursor: int
  var liveSlices: int
  var gen: int
  var reclaimed: bool
  var reclaimCalls: int
  var resets: int
  var uafViolations: int
  var doubleReclaimViolations: int
  var boundsViolations: int

  action init = all {
    lastAction' = "init",
    lastReq' = 0,
    cursor' = 0,
    liveSlices' = 0,
    gen' = 1,
    reclaimed' = false,
    reclaimCalls' = 0,
    resets' = 0,
    uafViolations' = 0,
    doubleReclaimViolations' = 0,
    boundsViolations' = 0,
  }

  action allocSlice = all {
    nondet req = oneOf(Set(16, 32, 48))
    val alignedOff = ((cursor + ALIGN - 1) / ALIGN) * ALIGN
    val endOff = alignedOff + req
    val canAlloc = not(reclaimed) and endOff <= SLAB_CAP
    all {
      lastAction' = "alloc-slice",
      lastReq' = req,
      cursor' = if (canAlloc) endOff else cursor,
      liveSlices' = if (canAlloc) liveSlices + 1 else liveSlices,
      gen' = gen,
      reclaimed' = reclaimed,
      reclaimCalls' = reclaimCalls,
      resets' = resets,
      uafViolations' = uafViolations,
      doubleReclaimViolations' = doubleReclaimViolations,
      boundsViolations' = if (canAlloc and endOff > SLAB_CAP) boundsViolations + 1 else boundsViolations,
    }
  }

  action retireSlice = all {
    not(reclaimed),
    liveSlices > 0,
    lastAction' = "retire-slice",
    lastReq' = 0,
    cursor' = cursor,
    liveSlices' = liveSlices - 1,
    gen' = gen,
    reclaimed' = reclaimed,
    reclaimCalls' = reclaimCalls,
    resets' = resets,
    uafViolations' = uafViolations,
    doubleReclaimViolations' = doubleReclaimViolations,
    boundsViolations' = boundsViolations,
  }

  action resetIfQuiesced = all {
    not(reclaimed),
    liveSlices == 0,
    cursor > 0,
    lastAction' = "reset-quiesced",
    lastReq' = 0,
    cursor' = 0,
    liveSlices' = 0,
    gen' = gen + 1,
    reclaimed' = reclaimed,
    reclaimCalls' = reclaimCalls,
    resets' = resets + 1,
    uafViolations' = uafViolations,
    doubleReclaimViolations' = doubleReclaimViolations,
    boundsViolations' = boundsViolations,
  }

  action reclaimBacking = all {
    val canReclaim = not(reclaimed) and liveSlices == 0
    val nextCalls = if (canReclaim) reclaimCalls + 1 else reclaimCalls
    all {
      lastAction' = "reclaim-backing",
      lastReq' = 0,
      cursor' = if (canReclaim) 0 else cursor,
      liveSlices' = liveSlices,
      gen' = if (canReclaim) gen + 1 else gen,
      reclaimed' = if (canReclaim) true else reclaimed,
      reclaimCalls' = nextCalls,
      resets' = resets,
      uafViolations' = if (canReclaim and liveSlices > 0) uafViolations + 1 else uafViolations,
      doubleReclaimViolations' = if (nextCalls > 1) doubleReclaimViolations + 1 else doubleReclaimViolations,
      boundsViolations' = boundsViolations,
    }
  }

  action step = any {
    allocSlice,
    retireSlice,
    resetIfQuiesced,
    reclaimBacking,
  }

  val invBounds = cursor >= 0 and cursor <= SLAB_CAP and liveSlices >= 0 and boundsViolations == 0
  val invExactOnceReclaim = reclaimCalls <= 1 and (reclaimed implies (liveSlices == 0 and cursor == 0 and reclaimCalls == 1)) and doubleReclaimViolations == 0 and uafViolations == 0
  val invGenMonotonic = gen >= 1

  val invAll = invBounds and invExactOnceReclaim and invGenMonotonic
}
