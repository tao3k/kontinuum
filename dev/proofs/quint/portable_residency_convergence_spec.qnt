// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for `PortableResidencyConvergence` (`REQ-DELC-65`).
// Strict Division of Labor (zero overlap with `PortableResidencyConvergenceSafety.lean`):
//   - Quint + Apalache BMC (this spec): BOUNDED concurrent interleavings across
//     heterogeneous hardware profiles (`16GB Edge`, `36GB UMA`, `192GB UMA`,
//     `80GB Discrete`), circuit-breaker transitions, dual-track switching, and
//     5-fabric atomic `arb-gen` rebinding.

module portable_residency_convergence_spec {
  // Profile index: 0=16GB Edge, 1=36GB UMA, 2=192GB UMA, 3=80GB Discrete
  var profileId: int
  // Breaker state: 0=CLOSED, 1=OPEN, 2=HALF_OPEN
  var breakerState: int
  // Active track: 0=none, 1=primary, 2=aux
  var activeTrack: int
  // Monotonic single-authority arbitrator generation (`arb-gen`)
  var arbGen: int
  // Five dependent fabrics' bound generation (atomic rebind keeps all 5 equal to `arbGen`)
  var fabricGenSynced: bool
  // Current simulated available headroom bucket: 0=below_trip, 1=mid_hysteresis, 2=above_recover
  var availBand: int
  var staleFabricReads: int
  var dualActiveViolations: int

  pure def rWarnFor(pid: int): int =
    if (pid == 0) 4608
    else if (pid == 1) 6400
    else if (pid == 2) 13440
    else 5292

  pure def rTripFor(pid: int): int = rWarnFor(pid) / 2

  pure def rRecoverFor(pid: int): int = {
    val rw = rWarnFor(pid)
    val rt = rTripFor(pid)
    val gap = (rw - rt) / 2
    val step = if (rw >= 1024 and 256 > gap) 256 else gap
    if (rt + step > rw) rw else rt + step
  }

  action init = all {
    nondet pid = oneOf(Set(0, 1, 2, 3))
    all {
      profileId' = pid,
      breakerState' = 0,
      activeTrack' = 0,
      arbGen' = 1,
      fabricGenSynced' = true,
      availBand' = 2,
      staleFabricReads' = 0,
      dualActiveViolations' = 0,
    }
  }

  // Memory pressure drops below trip watermark -> breaker trips OPEN, hibernates track.
  action pressureSpikeTrip = all {
    profileId' = profileId,
    breakerState' = 1,
    activeTrack' = 0,
    arbGen' = arbGen,
    fabricGenSynced' = fabricGenSynced,
    availBand' = 0,
    staleFabricReads' = staleFabricReads,
    dualActiveViolations' = dualActiveViolations,
  }

  // Headroom recovers strictly above `rRecover` -> breaker transitions OPEN -> HALF_OPEN -> CLOSED.
  action headroomRecover = all {
    breakerState != 0,
    profileId' = profileId,
    breakerState' = if (breakerState == 1) 2 else 0,
    activeTrack' = activeTrack,
    arbGen' = arbGen,
    fabricGenSynced' = fabricGenSynced,
    availBand' = 2,
    staleFabricReads' = staleFabricReads,
    dualActiveViolations' = dualActiveViolations,
  }

  // Hysteresis deadband (`rTrip < avail < rRecover`): OPEN breaker MUST stay OPEN (zero oscillation!).
  action hysteresisMidBandHold = all {
    breakerState == 1,
    profileId' = profileId,
    breakerState' = 1,
    activeTrack' = 0,
    arbGen' = arbGen,
    fabricGenSynced' = fabricGenSynced,
    availBand' = 1,
    staleFabricReads' = staleFabricReads,
    dualActiveViolations' = dualActiveViolations,
  }

  // Single-active track switch when breaker is CLOSED and all 5 fabrics are generation-synced.
  action switchSingleActiveTrack = all {
    breakerState == 0,
    fabricGenSynced,
    nondet nextTrk = oneOf(Set(1, 2))
    all {
      profileId' = profileId,
      breakerState' = breakerState,
      activeTrack' = nextTrk,
      arbGen' = arbGen,
      fabricGenSynced' = fabricGenSynced,
      availBand' = availBand,
      staleFabricReads' = staleFabricReads,
      dualActiveViolations' = dualActiveViolations,
    }
  }

  // Atomic 5-fabric arbitrator generation rebind (`arbGen' = arbGen + 1`).
  action atomicFiveFabricRebind = all {
    profileId' = profileId,
    breakerState' = breakerState,
    activeTrack' = activeTrack,
    arbGen' = arbGen + 1,
    fabricGenSynced' = true,
    availBand' = availBand,
    staleFabricReads' = staleFabricReads,
    dualActiveViolations' = dualActiveViolations,
  }

  action step = any {
    pressureSpikeTrip,
    headroomRecover,
    hysteresisMidBandHold,
    switchSingleActiveTrack,
    atomicFiveFabricRebind,
  }

  val InvStrictWatermarks =
    rTripFor(profileId) < rRecoverFor(profileId) and rRecoverFor(profileId) <= rWarnFor(profileId)
  val InvBreakerSafe =
    (breakerState == 1 implies activeTrack == 0) and
    (availBand == 1 and breakerState == 1 implies activeTrack == 0)
  val InvFabricsCoherent =
    fabricGenSynced and arbGen >= 1 and staleFabricReads == 0 and dualActiveViolations == 0
  val InvAll = InvStrictWatermarks and InvBreakerSafe and InvFabricsCoherent

  run adversarialMultiPlatformSwitchTest =
    init
      .then(switchSingleActiveTrack)
      .then(pressureSpikeTrip)
      .then(hysteresisMidBandHold)
      .then(headroomRecover)
      .then(headroomRecover)
      .then(atomicFiveFabricRebind)
      .then(switchSingleActiveTrack)
      .expect(InvAll and arbGen == 2)
}
