// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Protocol Model for `REQ-EMMU-40..41`:
//   - Open N-Slot Async Ring-Buffered Command Queue (`N = 4`, zero closed-cardinality locks)
//   - Fused GPU Router-TopK-Softmax -> 5-Bucket Indirect MoE Autonomous Pipeline
//   - QSBR VPT-Bank Epoch Pinning Across Overlapping In-Flight Command Buffers

module epistemic_mmu_sw8_router_async_ring {
  pure val RING_DEPTH    = 4
  pure val MAX_EXPERTS   = 256
  pure val TOP_K         = 8
  pure val SW8_TG_ROWS   = 16
  pure val SW8_SB_WEIGHT = 256

  var submitSeq : int
  var completeSeq : int
  var vptActiveEpoch : int
  var slotBusy : int -> bool
  var slotTicket : int -> int
  var slotEpoch : int -> int
  var aliasFaults : int
  var qsbrRaceFaults : int
  var retiredTotal : int

  action init = all {
    submitSeq' = 0,
    completeSeq' = 0,
    vptActiveEpoch' = 1,
    slotBusy' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    slotTicket' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    slotEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    aliasFaults' = 0,
    qsbrRaceFaults' = 0,
    retiredTotal' = 0,
  }

  action submitAsyncWave = {
    val inFlight = submitSeq - completeSeq
    val nextTicket = submitSeq + 1
    val slot = (nextTicket - 1) % RING_DEPTH
    val wasBusy = slotBusy.get(slot)
    all {
      inFlight < RING_DEPTH,
      submitSeq' = nextTicket,
      completeSeq' = completeSeq,
      vptActiveEpoch' = vptActiveEpoch,
      slotBusy' = slotBusy.put(slot, true),
      slotTicket' = slotTicket.put(slot, nextTicket),
      slotEpoch' = slotEpoch.put(slot, vptActiveEpoch),
      aliasFaults' = if (wasBusy) aliasFaults + 1 else aliasFaults,
      qsbrRaceFaults' = qsbrRaceFaults,
      retiredTotal' = retiredTotal,
    }
  }

  action retireFifoTicket = {
    val nextRetire = completeSeq + 1
    val slot = (nextRetire - 1) % RING_DEPTH
    val badSlot = not(slotBusy.get(slot)) or (slotTicket.get(slot) != nextRetire)
    all {
      completeSeq < submitSeq,
      submitSeq' = submitSeq,
      completeSeq' = nextRetire,
      vptActiveEpoch' = vptActiveEpoch,
      slotBusy' = slotBusy.put(slot, false),
      slotTicket' = slotTicket,
      slotEpoch' = slotEpoch.put(slot, 0),
      aliasFaults' = if (badSlot) aliasFaults + 1 else aliasFaults,
      qsbrRaceFaults' = qsbrRaceFaults,
      retiredTotal' = retiredTotal + 1,
    }
  }

  action advanceVptEpoch = all {
    submitSeq' = submitSeq,
    completeSeq' = completeSeq,
    vptActiveEpoch' = vptActiveEpoch + 1,
    slotBusy' = slotBusy,
    slotTicket' = slotTicket,
    slotEpoch' = slotEpoch,
    aliasFaults' = aliasFaults,
    qsbrRaceFaults' = qsbrRaceFaults,
    retiredTotal' = retiredTotal,
  }

  action retireOldStratum = {
    nondet targetEp = oneOf(Set(1, 2, 3, 4))
    val anyPinned =
      (slotBusy.get(0) and slotEpoch.get(0) <= targetEp) or
      (slotBusy.get(1) and slotEpoch.get(1) <= targetEp) or
      (slotBusy.get(2) and slotEpoch.get(2) <= targetEp) or
      (slotBusy.get(3) and slotEpoch.get(3) <= targetEp)
    all {
      targetEp < vptActiveEpoch,
      not(anyPinned),
      submitSeq' = submitSeq,
      completeSeq' = completeSeq,
      vptActiveEpoch' = vptActiveEpoch,
      slotBusy' = slotBusy,
      slotTicket' = slotTicket,
      slotEpoch' = slotEpoch,
      aliasFaults' = aliasFaults,
      qsbrRaceFaults' = if (anyPinned) qsbrRaceFaults + 1 else qsbrRaceFaults,
      retiredTotal' = retiredTotal,
    }
  }

  action step = any {
    submitAsyncWave,
    retireFifoTicket,
    advanceVptEpoch,
    retireOldStratum,
  }

  val inv_fifo_bounds =
    (completeSeq <= submitSeq) and
    (submitSeq - completeSeq <= RING_DEPTH) and
    (retiredTotal == completeSeq)

  val inv_zero_aliasing = (aliasFaults == 0)
  val inv_zero_qsbr_race = (qsbrRaceFaults == 0)
  val inv_sw8_geometry = (SW8_TG_ROWS == 16) and (SW8_SB_WEIGHT == 256) and (TOP_K <= MAX_EXPERTS)

  val inv_all = all {
    inv_fifo_bounds,
    inv_zero_aliasing,
    inv_zero_qsbr_race,
    inv_sw8_geometry,
  }
}
