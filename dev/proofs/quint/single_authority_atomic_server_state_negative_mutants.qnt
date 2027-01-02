// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint verification for Single-Authority Atomic Server State &
// Legacy Shadow-Box Excision across `server/http-plane/features/delimited-gateway/` and `server/http-plane/features/cluster-gateway/`.
// Positive invariant `InvSafe` + 5 adversarial negative mutants (`stepMut1..5`).

module single_authority_atomic_server_state_negative_mutants {
  var delim_in_flight: int
  var delim_max_in_flight: int
  var delim_serialized: int
  var delim_barrier_armed: int
  var delim_shadow_writes: int

  var tg_canary_epoch: int
  var tg_canary_has_target: bool
  var tg_canary_weight: int
  var tg_canary_acc: int
  var tg_inflight: int
  var tg_stale_aborts: int
  var tg_shadow_writes: int

  var gw_snap_reqs: int
  var gw_snap_toks: int
  var gw_snap_peak_phys: int
  var gw_shadow_vec_writes: int
  var gw_torn_read: bool

  var epp_rr_cursor: int
  var epp_shadow_writes: int

  action init = all {
    delim_in_flight' = 0,
    delim_max_in_flight' = 0,
    delim_serialized' = 0,
    delim_barrier_armed' = 0,
    delim_shadow_writes' = 0,

    tg_canary_epoch' = 1,
    tg_canary_has_target' = false,
    tg_canary_weight' = 0,
    tg_canary_acc' = 0,
    tg_inflight' = 0,
    tg_stale_aborts' = 0,
    tg_shadow_writes' = 0,

    gw_snap_reqs' = 0,
    gw_snap_toks' = 0,
    gw_snap_peak_phys' = 0,
    gw_shadow_vec_writes' = 0,
    gw_torn_read' = false,

    epp_rr_cursor' = 0,
    epp_shadow_writes' = 0,
  }

  val InvSafe: bool = and {
    delim_in_flight >= 0,
    delim_in_flight <= 1,
    delim_max_in_flight >= delim_in_flight,
    delim_max_in_flight <= 1,
    delim_shadow_writes == 0,

    tg_canary_epoch >= 1,
    tg_canary_weight >= 0,
    tg_canary_weight <= 100,
    (not(tg_canary_has_target)) implies (tg_canary_weight == 0),
    tg_canary_acc >= 0,
    tg_canary_acc < 100,
    tg_inflight >= 0,
    tg_shadow_writes == 0,

    gw_snap_reqs >= 0,
    gw_snap_toks >= gw_snap_reqs,
    gw_shadow_vec_writes == 0,
    not(gw_torn_read),

    epp_rr_cursor >= 0,
    epp_shadow_writes == 0,
  }

  action unchangedDelim = all {
    delim_in_flight' = delim_in_flight,
    delim_max_in_flight' = delim_max_in_flight,
    delim_serialized' = delim_serialized,
    delim_barrier_armed' = delim_barrier_armed,
    delim_shadow_writes' = delim_shadow_writes,
  }

  action unchangedTg = all {
    tg_canary_epoch' = tg_canary_epoch,
    tg_canary_has_target' = tg_canary_has_target,
    tg_canary_weight' = tg_canary_weight,
    tg_canary_acc' = tg_canary_acc,
    tg_inflight' = tg_inflight,
    tg_stale_aborts' = tg_stale_aborts,
    tg_shadow_writes' = tg_shadow_writes,
  }

  action unchangedGw = all {
    gw_snap_reqs' = gw_snap_reqs,
    gw_snap_toks' = gw_snap_toks,
    gw_snap_peak_phys' = gw_snap_peak_phys,
    gw_shadow_vec_writes' = gw_shadow_vec_writes,
    gw_torn_read' = gw_torn_read,
  }

  action unchangedEpp = all {
    epp_rr_cursor' = epp_rr_cursor,
    epp_shadow_writes' = epp_shadow_writes,
  }

  action delimEnterLeave = all {
    delim_in_flight == 0,
    delim_in_flight' = 0,
    delim_max_in_flight' = 1,
    delim_serialized' = delim_serialized + 1,
    delim_barrier_armed' = 1,
    delim_shadow_writes' = 0,
    unchangedTg,
    unchangedGw,
    unchangedEpp,
  }

  action tgInstallCanary(hasTgt: bool, w: int): bool = all {
    w >= 0,
    w <= 100,
    tg_canary_epoch' = tg_canary_epoch + 1,
    tg_canary_has_target' = hasTgt,
    tg_canary_weight' = if (hasTgt) w else 0,
    tg_canary_acc' = 0,
    tg_inflight' = tg_inflight,
    tg_stale_aborts' = tg_stale_aborts,
    tg_shadow_writes' = 0,
    unchangedDelim,
    unchangedGw,
    unchangedEpp,
  }

  action tgBresenhamStep(obsEpoch: int): bool = all {
    if (obsEpoch != tg_canary_epoch) all {
      tg_canary_epoch' = tg_canary_epoch,
      tg_canary_has_target' = tg_canary_has_target,
      tg_canary_weight' = tg_canary_weight,
      tg_canary_acc' = tg_canary_acc,
      tg_inflight' = tg_inflight,
      tg_stale_aborts' = tg_stale_aborts + 1,
      tg_shadow_writes' = 0,
    } else {
      val nxt = tg_canary_acc + tg_canary_weight
      all {
        tg_canary_epoch' = tg_canary_epoch,
        tg_canary_has_target' = tg_canary_has_target,
        tg_canary_weight' = tg_canary_weight,
        tg_canary_acc' = if (nxt >= 100) nxt - 100 else nxt,
        tg_inflight' = tg_inflight,
        tg_stale_aborts' = tg_stale_aborts,
        tg_shadow_writes' = 0,
      }
    },
    unchangedDelim,
    unchangedGw,
    unchangedEpp,
  }

  action tgInflightStep(enter: bool): bool = all {
    tg_canary_epoch' = tg_canary_epoch,
    tg_canary_has_target' = tg_canary_has_target,
    tg_canary_weight' = tg_canary_weight,
    tg_canary_acc' = tg_canary_acc,
    tg_inflight' = if (enter) tg_inflight + 1 else (if (tg_inflight > 0) tg_inflight - 1 else 0),
    tg_stale_aborts' = tg_stale_aborts,
    tg_shadow_writes' = 0,
    unchangedDelim,
    unchangedGw,
    unchangedEpp,
  }

  action gwPublishSnap(toks: int, phys: int): bool = all {
    toks >= 1,
    phys >= 0,
    gw_snap_reqs' = gw_snap_reqs + 1,
    gw_snap_toks' = gw_snap_toks + toks,
    gw_snap_peak_phys' = if (phys > gw_snap_peak_phys) phys else gw_snap_peak_phys,
    gw_shadow_vec_writes' = 0,
    gw_torn_read' = false,
    unchangedDelim,
    unchangedTg,
    unchangedEpp,
  }

  action eppStepCursor = all {
    epp_rr_cursor' = epp_rr_cursor + 1,
    epp_shadow_writes' = 0,
    unchangedDelim,
    unchangedTg,
    unchangedGw,
  }

  action step = any {
    delimEnterLeave,
    nondet hasTgt = oneOf(Set(false, true))
    nondet w = oneOf(Set(0, 25, 50, 100))
    tgInstallCanary(hasTgt, w),
    nondet obs = oneOf(Set(tg_canary_epoch, tg_canary_epoch - 1))
    tgBresenhamStep(obs),
    nondet enter = oneOf(Set(true, false))
    tgInflightStep(enter),
    nondet toks = oneOf(Set(1, 4, 16))
    nondet phys = oneOf(Set(128, 512))
    gwPublishSnap(toks, phys),
    eppStepCursor,
  }

  // Adversarial Negative Mutant 1: dual-write shadow box re-introduced in delimited-control
  action stepMut1 = any {
    step,
    all {
      delim_in_flight' = delim_in_flight,
      delim_max_in_flight' = delim_max_in_flight,
      delim_serialized' = delim_serialized,
      delim_barrier_armed' = delim_barrier_armed,
      delim_shadow_writes' = delim_shadow_writes + 1,
      unchangedTg,
      unchangedGw,
      unchangedEpp,
    },
  }

  // Adversarial Negative Mutant 2: legacy box override sets non-zero canary weight with empty target
  action stepMut2 = any {
    step,
    all {
      tg_canary_epoch' = tg_canary_epoch,
      tg_canary_has_target' = false,
      tg_canary_weight' = 50,
      tg_canary_acc' = tg_canary_acc,
      tg_inflight' = tg_inflight,
      tg_stale_aborts' = tg_stale_aborts,
      tg_shadow_writes' = tg_shadow_writes,
      unchangedDelim,
      unchangedGw,
      unchangedEpp,
    },
  }

  // Adversarial Negative Mutant 3: Bresenham accumulator escapes [0, 99] without wrap
  action stepMut3 = any {
    step,
    all {
      tg_canary_epoch' = tg_canary_epoch,
      tg_canary_has_target' = true,
      tg_canary_weight' = 50,
      tg_canary_acc' = 120,
      tg_inflight' = tg_inflight,
      tg_stale_aborts' = tg_stale_aborts,
      tg_shadow_writes' = tg_shadow_writes,
      unchangedDelim,
      unchangedGw,
      unchangedEpp,
    },
  }

  // Adversarial Negative Mutant 4: non-saturating leave-inflight underflows below zero
  action stepMut4 = any {
    step,
    all {
      tg_canary_epoch' = tg_canary_epoch,
      tg_canary_has_target' = tg_canary_has_target,
      tg_canary_weight' = tg_canary_weight,
      tg_canary_acc' = tg_canary_acc,
      tg_inflight' = -1,
      tg_stale_aborts' = tg_stale_aborts,
      tg_shadow_writes' = tg_shadow_writes,
      unchangedDelim,
      unchangedGw,
      unchangedEpp,
    },
  }

  // Adversarial Negative Mutant 5: mutable legacy-stats-vec causes torn snapshot read
  action stepMut5 = any {
    step,
    all {
      gw_snap_reqs' = gw_snap_reqs + 1,
      gw_snap_toks' = gw_snap_toks,
      gw_snap_peak_phys' = gw_snap_peak_phys,
      gw_shadow_vec_writes' = gw_shadow_vec_writes + 1,
      gw_torn_read' = true,
      unchangedDelim,
      unchangedTg,
      unchangedEpp,
    },
  }
}
