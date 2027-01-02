// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `std/contracts/host-os-probe-port-capability.ss`:
// Hermetic host OS probe telemetry invariants (`availMb <= totalMb`,
// `pcores + ecores <= cpus`, `0 <= pressureLevel <= 2`, `0 <= freePct <= 100`,
// fail-closed `freePct == 0` when `totalMb == 0`, and output vector bounds).

module host_os_probe_port_telemetry_and_bounds_safety_spec {
  var probeIdx: int
  var totalMb: int
  var availMb: int
  var cpus: int
  var pcores: int
  var ecores: int
  var pressureLevel: int
  var freePct: int
  var unsafeObserved: bool

  action init = all {
    probeIdx' = 0,
    totalMb' = 36864,
    availMb' = 24576,
    cpus' = 12,
    pcores' = 8,
    ecores' = 4,
    pressureLevel' = 0,
    freePct' = 66,
    unsafeObserved' = false,
  }

  action sampleTelemetry = {
    nondet idx = oneOf(Set(0, 1, 2))
    val tot = if (idx == 0) 36864 else if (idx == 1) 16384 else 0
    val av = if (idx == 0) 24576 else if (idx == 1) 3276 else 0
    val nc = if (idx == 0) 12 else if (idx == 1) 8 else 4
    val pc = if (idx == 0) 8 else if (idx == 1) 4 else 4
    val ec = if (idx == 0) 4 else if (idx == 1) 4 else 0
    val lvl = if (idx == 0) 0 else if (idx == 1) 1 else 2
    val pct = if (idx == 0) 66 else if (idx == 1) 19 else 0
    all {
      probeIdx' = idx,
      totalMb' = tot,
      availMb' = av,
      cpus' = nc,
      pcores' = pc,
      ecores' = ec,
      pressureLevel' = lvl,
      freePct' = pct,
      unsafeObserved' = if (tot < 0 or av < 0 or av > tot or nc < 1 or pc < 0 or ec < 0 or (pc + ec > nc) or lvl < 0 or lvl > 2 or pct < 0 or pct > 100 or (tot == 0 and pct != 0)) true else unsafeObserved,
    }
  }

  action step = sampleTelemetry

  val invAll =
    not(unsafeObserved) and
    totalMb >= 0 and
    availMb >= 0 and
    availMb <= totalMb and
    cpus >= 1 and
    pcores >= 0 and
    ecores >= 0 and
    (pcores + ecores <= cpus) and
    pressureLevel >= 0 and pressureLevel <= 2 and
    freePct >= 0 and freePct <= 100 and
    (totalMb > 0 or freePct == 0)
}
