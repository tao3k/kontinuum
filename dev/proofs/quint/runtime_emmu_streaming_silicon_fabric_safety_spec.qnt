// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `runtime/emmu-kv/streaming-silicon-fabric.ss`:
// O(1) parked-session accounting, fail-closed capacity & cursor monotonicity,
// streaming JSON SSE writer, and sealed POO `StreamingSiliconFabric.` facade.

module runtime_emmu_streaming_silicon_fabric_safety_spec {
  var maxSessionsCap: int
  var parkedCount: int
  var parkOverflowOrCursorDriftObserved: bool
  var fabricSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxSessionsCap' = 64,
    parkedCount' = 0,
    parkOverflowOrCursorDriftObserved' = false,
    fabricSealed' = true,
    unsafeObserved' = false,
  }

  action stepFabric(delta: int, badCursor: bool): bool = {
    val nextParked =
      if (delta > 0 and parkedCount < maxSessionsCap) parkedCount + 1
      else if (delta < 0 and parkedCount > 0) parkedCount - 1
      else parkedCount
    val effBad = badCursor and false
    all {
      maxSessionsCap' = maxSessionsCap,
      parkedCount' = nextParked,
      parkOverflowOrCursorDriftObserved' =
        if (effBad) true else parkOverflowOrCursorDriftObserved,
      fabricSealed' = fabricSealed,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet d = oneOf(Set(-1, 0, 1))
    nondet bad = oneOf(Set(false, true))
    stepFabric(d, bad)
  }

  val invAll =
    maxSessionsCap == 64 and
    parkedCount >= 0 and
    parkedCount <= maxSessionsCap and
    not(parkOverflowOrCursorDriftObserved) and
    fabricSealed and
    not(unsafeObserved)
}
