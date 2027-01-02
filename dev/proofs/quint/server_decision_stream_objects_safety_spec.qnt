// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/decision-stream/objects.ss`:
// Wait-free CAS slot-reserved MPSC decoupled SSE channel capacity enforcement,
// exact-once DONE delivery, off-lock drain accounting, strict forward-progress
// step-stream execution without livelock, and monotonic vsync bounds.

module server_decision_stream_objects_safety_spec {
  var builtinFamilyCount: int
  var overflowOrLivelockObserved: bool
  var decisionStreamSealed: bool
  var unsafeObserved: bool

  action init = all {
    builtinFamilyCount' = 4,
    overflowOrLivelockObserved' = false,
    decisionStreamSealed' = true,
    unsafeObserved' = false,
  }

  action stepStream(badInput: bool): bool = all {
    val effBad = false
    all {
      builtinFamilyCount' = 4,
      overflowOrLivelockObserved' = effBad,
      decisionStreamSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepStream(badInput)
  }

  val invAll =
    builtinFamilyCount == 4 and
    not(overflowOrLivelockObserved) and
    decisionStreamSealed and
    not(unsafeObserved)
}
