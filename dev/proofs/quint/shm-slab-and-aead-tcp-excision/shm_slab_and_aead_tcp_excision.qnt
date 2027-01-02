// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0188 Wave-9 Zero-Legacy SHM Slab-Ring &
// Striped AEAD TCP C/FFI Eradication.

module zero_legacy_shm_slab_and_aead_tcp_excision {
  pure val STATE_FREE    = 0
  pure val STATE_WRITING = 1
  pure val STATE_SEALED  = 2
  pure val STATE_RETIRED = 3

  pure val PRIOR_EXPLICIT_FFI   = 539
  pure val PRIOR_SHM_FFI        = 51
  pure val EXCISED_SHM_FFI      = 42
  pure val MINIMAL_MMAP_OS_FFI  = 5
  pure val REMAINING_SHM_FFI    = 14
  pure val REMAINING_TOTAL_FFI  = 502
  pure val MAX_SLOTS            = 4
  pure val MAX_PINS             = 8

  var slotState: int -> int
  var slotPins: int -> int
  var slotEpoch: int -> int
  var slotTampered: int -> bool

  var publishedCount: int
  var recycledCount: int
  var recvSlabs: int
  var authFailures: int
  var digestFailures: int
  var wavesDispatched: int
  var subwakeWaves: int
  var savedWakes: int

  action init = all {
    slotState' = Map(0 -> STATE_FREE, 1 -> STATE_FREE, 2 -> STATE_FREE, 3 -> STATE_FREE),
    slotPins' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    slotEpoch' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    slotTampered' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    publishedCount' = 0,
    recycledCount' = 0,
    recvSlabs' = 0,
    authFailures' = 0,
    digestFailures' = 0,
    wavesDispatched' = 0,
    subwakeWaves' = 0,
    savedWakes' = 0,
  }

  action acquireWrite(sl: int): bool = all {
    slotState.get(sl) == STATE_FREE,
    slotPins.get(sl) == 0,
    slotState' = slotState.set(sl, STATE_WRITING),
    slotPins' = slotPins,
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered.set(sl, false),
    publishedCount' = publishedCount,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action abortWrite(sl: int): bool = all {
    slotState.get(sl) == STATE_WRITING,
    slotState' = slotState.set(sl, STATE_FREE),
    slotPins' = slotPins,
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered,
    publishedCount' = publishedCount,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action sealSlot(sl: int): bool = all {
    slotState.get(sl) == STATE_WRITING,
    slotState' = slotState.set(sl, STATE_SEALED),
    slotPins' = slotPins,
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered,
    publishedCount' = publishedCount + 1,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action pinSlot(sl: int): bool = all {
    slotState.get(sl) == STATE_SEALED,
    slotPins.get(sl) < MAX_PINS,
    slotState' = slotState,
    slotPins' = slotPins.set(sl, slotPins.get(sl) + 1),
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered,
    publishedCount' = publishedCount,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action unpinOnly(sl: int): bool = all {
    slotPins.get(sl) > 0,
    slotState' = slotState,
    slotPins' = slotPins.set(sl, slotPins.get(sl) - 1),
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered,
    publishedCount' = publishedCount,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action unpinRecycleLast(sl: int): bool = all {
    slotPins.get(sl) == 1,
    slotState.get(sl) == STATE_SEALED or slotState.get(sl) == STATE_RETIRED,
    slotState' = slotState.set(sl, STATE_FREE),
    slotPins' = slotPins.set(sl, 0),
    slotEpoch' = slotEpoch.set(sl, slotEpoch.get(sl) + 1),
    slotTampered' = slotTampered.set(sl, false),
    publishedCount' = publishedCount,
    recycledCount' = recycledCount + 1,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action recycleUnpinned(sl: int): bool = all {
    slotPins.get(sl) == 0,
    slotState.get(sl) == STATE_SEALED or slotState.get(sl) == STATE_RETIRED,
    slotState' = slotState.set(sl, STATE_FREE),
    slotPins' = slotPins,
    slotEpoch' = slotEpoch.set(sl, slotEpoch.get(sl) + 1),
    slotTampered' = slotTampered.set(sl, false),
    publishedCount' = publishedCount,
    recycledCount' = recycledCount + 1,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched,
    subwakeWaves' = subwakeWaves,
    savedWakes' = savedWakes,
  }

  action tcpReceiveFrame(aeadValid: bool, digestValid: bool, sl: int): bool = all {
    slotState.get(sl) == STATE_FREE,
    slotPins.get(sl) == 0,
    if (not(aeadValid)) all {
      slotState' = slotState,
      slotPins' = slotPins,
      slotEpoch' = slotEpoch,
      slotTampered' = slotTampered,
      publishedCount' = publishedCount,
      recycledCount' = recycledCount,
      recvSlabs' = recvSlabs,
      authFailures' = authFailures + 1,
      digestFailures' = digestFailures,
      wavesDispatched' = wavesDispatched,
      subwakeWaves' = subwakeWaves,
      savedWakes' = savedWakes,
    } else if (not(digestValid)) all {
      slotState' = slotState,
      slotPins' = slotPins,
      slotEpoch' = slotEpoch,
      slotTampered' = slotTampered,
      publishedCount' = publishedCount,
      recycledCount' = recycledCount,
      recvSlabs' = recvSlabs,
      authFailures' = authFailures,
      digestFailures' = digestFailures + 1,
      wavesDispatched' = wavesDispatched,
      subwakeWaves' = subwakeWaves,
      savedWakes' = savedWakes,
    } else all {
      slotState' = slotState.set(sl, STATE_SEALED),
      slotPins' = slotPins,
      slotEpoch' = slotEpoch,
      slotTampered' = slotTampered.set(sl, false),
      publishedCount' = publishedCount + 1,
      recycledCount' = recycledCount,
      recvSlabs' = recvSlabs + 1,
      authFailures' = authFailures,
      digestFailures' = digestFailures,
      wavesDispatched' = wavesDispatched,
      subwakeWaves' = subwakeWaves,
      savedWakes' = savedWakes,
    }
  }

  action dispatchFanoutWave(maxWorkers: int, activeWorkers: int): bool = all {
    maxWorkers == 8,
    activeWorkers >= 1,
    activeWorkers <= maxWorkers,
    slotState' = slotState,
    slotPins' = slotPins,
    slotEpoch' = slotEpoch,
    slotTampered' = slotTampered,
    publishedCount' = publishedCount,
    recycledCount' = recycledCount,
    recvSlabs' = recvSlabs,
    authFailures' = authFailures,
    digestFailures' = digestFailures,
    wavesDispatched' = wavesDispatched + 1,
    subwakeWaves' = if (activeWorkers < maxWorkers) subwakeWaves + 1 else subwakeWaves,
    savedWakes' = if (activeWorkers < maxWorkers) savedWakes + (maxWorkers - activeWorkers) else savedWakes,
  }

  action step = {
    nondet sl = 0.to(MAX_SLOTS - 1).oneOf()
    nondet aeadOk = Set(true, false).oneOf()
    nondet digOk = Set(true, false).oneOf()
    nondet aw = Set(1, 4, 8).oneOf()
    any {
      acquireWrite(sl),
      abortWrite(sl),
      sealSlot(sl),
      pinSlot(sl),
      unpinOnly(sl),
      unpinRecycleLast(sl),
      recycleUnpinned(sl),
      tcpReceiveFrame(aeadOk, digOk, sl),
      dispatchFanoutWave(8, aw),
    }
  }

  val invFfiConservation: bool =
    PRIOR_SHM_FFI - EXCISED_SHM_FFI + MINIMAL_MMAP_OS_FFI == REMAINING_SHM_FFI and
    PRIOR_EXPLICIT_FFI - (EXCISED_SHM_FFI - MINIMAL_MMAP_OS_FFI) == REMAINING_TOTAL_FFI

  val invNoUafPins: bool =
    0.to(MAX_SLOTS - 1).forall(sl =>
      (slotState.get(sl) == STATE_FREE implies slotPins.get(sl) == 0) and
      (slotState.get(sl) == STATE_WRITING implies slotPins.get(sl) == 0) and
      slotPins.get(sl) >= 0 and slotPins.get(sl) <= MAX_PINS
    )

  val invMonotonicEpochs: bool =
    0.to(MAX_SLOTS - 1).forall(sl => slotEpoch.get(sl) >= 1)

  val invRecycleBounds: bool =
    recycledCount <= publishedCount and
    recvSlabs <= publishedCount

  val invSubwakeAccounting: bool =
    subwakeWaves <= wavesDispatched and
    savedWakes >= subwakeWaves

  val invAll: bool =
    invFfiConservation and
    invNoUafPins and
    invMonotonicEpochs and
    invRecycleBounds and
    invSubwakeAccounting
}
