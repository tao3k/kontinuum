// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Pure-Scheme MAP_SHARED Slab-Ring State Machine &
// Atomic Batch Engine (`std/lease/shm-slab-engine.ss`).

module shm_slab_ring_and_batch_safety_spec {
  pure val ST_FREE    = 0
  pure val ST_WRITING = 1
  pure val ST_SEALED  = 2
  pure val ST_RETIRED = 3
  pure val MAX_PINS   = 4
  pure val MAX_EPOCH  = 8

  var lastAction       : str
  var slotState        : int
  var slotPins         : int
  var slotEpoch        : int
  var publishedCount   : int
  var recycledCount    : int
  var staleClobbers    : int
  var uafRecycles      : int

  action init = all {
    lastAction'     = "init",
    slotState'      = ST_FREE,
    slotPins'       = 0,
    slotEpoch'      = 1,
    publishedCount' = 0,
    recycledCount'  = 0,
    staleClobbers'  = 0,
    uafRecycles'    = 0,
  }

  action acquireWrite = all {
    slotState == ST_FREE,
    slotPins == 0,
    lastAction'     = "acquire-write",
    slotState'      = ST_WRITING,
    slotPins'       = 0,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action abortWrite = all {
    slotState == ST_WRITING,
    slotPins == 0,
    lastAction'     = "abort-write",
    slotState'      = ST_FREE,
    slotPins'       = 0,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action sealWrite = all {
    slotState == ST_WRITING,
    slotPins == 0,
    lastAction'     = "seal-write",
    slotState'      = ST_SEALED,
    slotPins'       = 0,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount + 1,
    recycledCount'  = recycledCount,
    staleClobbers'  = if (slotState != ST_WRITING) staleClobbers + 1 else staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action tryPin = all {
    slotState == ST_SEALED,
    slotPins < MAX_PINS,
    lastAction'     = "try-pin",
    slotState'      = ST_SEALED,
    slotPins'       = slotPins + 1,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action unpinOnly = all {
    slotPins > 0,
    lastAction'     = "unpin-only",
    slotState'      = slotState,
    slotPins'       = slotPins - 1,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action unpinRetireLast = all {
    slotState == ST_SEALED,
    slotPins == 1,
    lastAction'     = "unpin-retire",
    slotState'      = ST_RETIRED,
    slotPins'       = 0,
    slotEpoch'      = slotEpoch,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action tryRecycleUnpinned = all {
    (slotState == ST_SEALED or slotState == ST_RETIRED),
    slotPins == 0,
    slotEpoch < MAX_EPOCH,
    lastAction'     = "try-recycle",
    slotState'      = ST_FREE,
    slotPins'       = 0,
    slotEpoch'      = slotEpoch + 1,
    publishedCount' = publishedCount,
    recycledCount'  = recycledCount + 1,
    staleClobbers'  = staleClobbers,
    uafRecycles'    = uafRecycles,
  }

  action step = any {
    acquireWrite,
    abortWrite,
    sealWrite,
    tryPin,
    unpinOnly,
    unpinRetireLast,
    tryRecycleUnpinned,
  }

  val invAll =
    slotState >= ST_FREE and slotState <= ST_RETIRED and
    slotPins >= 0 and slotPins <= MAX_PINS and
    slotEpoch >= 1 and slotEpoch <= MAX_EPOCH and
    ((slotState == ST_FREE or slotState == ST_WRITING) implies (slotPins == 0)) and
    slotEpoch == 1 + recycledCount and
    recycledCount <= publishedCount and
    staleClobbers == 0 and uafRecycles == 0
}
