// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint specification for Global POO-Slot Atomic Cell Safety,
// code-bound via ITF differential conformance directly to the live Scheme
// serving governor and POO lifecycle state cells (`mesh-serving-sync-governor.ss`,
// `packstore-daemon-lifecycle.ss`, `std/protocols/objects.ss`).

module global_poo_slot_atomic_cell_safety_spec {
  var policyVer: int
  var policyCommits: int
  var policyRejects: int
  var fdOpen: bool
  var fdReleases: int
  var draining: bool
  var inflight: int
  var drainedTotal: int
  var drainRejects: int
  var schedRunning: bool
  var schedStarts: int
  var schedStops: int
  var lastOp: str

  action init = all {
    policyVer' = 1,
    policyCommits' = 0,
    policyRejects' = 0,
    fdOpen' = true,
    fdReleases' = 0,
    draining' = false,
    inflight' = 0,
    drainedTotal' = 0,
    drainRejects' = 0,
    schedRunning' = false,
    schedStarts' = 0,
    schedStops' = 0,
    lastOp' = "init",
  }

  action policyCommit = all {
    policyVer' = policyVer + 1,
    policyCommits' = policyCommits + 1,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = "policy-commit",
  }

  action policyRejectStale = all {
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects + 1,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = "policy-reject-stale",
  }

  action fdReleaseOnce = all {
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = false,
    fdReleases' = if (fdOpen) fdReleases + 1 else fdReleases,
    draining' = draining,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = if (fdOpen) "fd-release-ok" else "fd-release-dup",
  }

  action drainEnter = all {
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = if (draining) inflight else inflight + 1,
    drainedTotal' = drainedTotal,
    drainRejects' = if (draining) drainRejects + 1 else drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = if (draining) "drain-enter-reject" else "drain-enter-ok",
  }

  action drainLeave = all {
    inflight > 0,
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = inflight - 1,
    drainedTotal' = if (draining) drainedTotal + 1 else drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = "drain-leave",
  }

  action drainBegin = all {
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = true,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = schedRunning,
    schedStarts' = schedStarts,
    schedStops' = schedStops,
    lastOp' = "drain-begin",
  }

  action schedStart = all {
    not(schedRunning),
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = true,
    schedStarts' = schedStarts + 1,
    schedStops' = schedStops,
    lastOp' = "sched-start",
  }

  action schedStop = all {
    schedRunning,
    policyVer' = policyVer,
    policyCommits' = policyCommits,
    policyRejects' = policyRejects,
    fdOpen' = fdOpen,
    fdReleases' = fdReleases,
    draining' = draining,
    inflight' = inflight,
    drainedTotal' = drainedTotal,
    drainRejects' = drainRejects,
    schedRunning' = false,
    schedStarts' = schedStarts,
    schedStops' = schedStops + 1,
    lastOp' = "sched-stop",
  }

  action step = any {
    policyCommit,
    policyRejectStale,
    fdReleaseOnce,
    drainEnter,
    drainLeave,
    drainBegin,
    schedStart,
    schedStop,
  }

  val invPolicyMonotone = policyVer == 1 + policyCommits and policyRejects >= 0
  val invFdTakeOnce = fdReleases <= 1 and (not(fdOpen) or fdReleases == 0)
  val invDrainConservation = inflight >= 0 and drainedTotal >= 0 and drainRejects >= 0
  val invSchedLifecycle =
    schedStarts >= schedStops and
    schedStarts <= schedStops + 1 and
    (not(schedRunning) or schedStarts == schedStops + 1) and
    (schedRunning or schedStarts == schedStops)

  val invAll = and {
    invPolicyMonotone,
    invFdTakeOnce,
    invDrainConservation,
    invSchedLifecycle,
  }
}
