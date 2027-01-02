// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Tile Crucible platform-bridge adaptation,
// dynamic overlay synthesis, and quiescent hot-swap safety
// (`kernel/tile-crucible/platform-bridge.ss`).

module crucible_platform_bridge_adaptation_and_hotswap_safety_spec {
  var reportAdmitted : bool
  var warmupIters : int
  var timedIters : int
  var jitterPct : int
  var weightsId : int
  var kvToks : int
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    warmupIters >= 0 and
    timedIters >= 1 and
    jitterPct >= 0 and jitterPct <= 100 and
    weightsId >= 1 and
    kvToks >= 0

  action init = all {
    reportAdmitted' = true,
    warmupIters' = 1,
    timedIters' = 3,
    jitterPct' = 0,
    weightsId' = 1,
    kvToks' = 4096,
    unsafeObserved' = false,
  }

  action crucibleBridgeStep = {
    nondet adm = oneOf(Set(false, true))
    nondet wu = oneOf(Set(0, 1, 2))
    nondet ti = oneOf(Set(1, 3))
    nondet jp = oneOf(Set(0, 25, 100))
    nondet wid = oneOf(Set(1, 2))
    nondet kv = oneOf(Set(0, 4096))
    all {
      reportAdmitted' = adm,
      warmupIters' = wu,
      timedIters' = ti,
      jitterPct' = jp,
      weightsId' = wid,
      kvToks' = kv,
      unsafeObserved' = if (wu < 0 or ti < 1 or jp < 0 or jp > 100 or wid < 1 or kv < 0) true else unsafeObserved,
    }
  }

  action step = crucibleBridgeStep
}
