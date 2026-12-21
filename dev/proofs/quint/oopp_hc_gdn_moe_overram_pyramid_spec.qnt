// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine specification for Over-RAM 4-Stream HC + GDN + MoE
// Per-Layer Pyramidal OOPP Prefill (`OOPP-HC-OR`).

module oopp_hc_gdn_moe_overram_pyramid_spec {

  pure def exec_path(omh: bool, rh: bool, b_hc_tmp_ok: bool): str =
    if (not(b_hc_tmp_ok)) "flat"
    else if (omh) "inram-1cb"
    else if (rh) "overram-per-layer"
    else "flat"

  var nl: int
  var warmup: int
  var cb: int
  var layer: int
  var cur_B: int
  var active_tickets: int
  var peak_tickets: int
  var layer0_B: int
  var mode_path: str
  var monotonic_ok: bool
  var done: bool

  action init = all {
    nl' = 40,
    warmup' = 1,
    cb' = 512,
    layer' = 0,
    cur_B' = 512,
    active_tickets' = 0,
    peak_tickets' = 0,
    layer0_B' = 512,
    mode_path' = "overram-per-layer",
    monotonic_ok' = true,
    done' = false,
  }

  action start_wave(omh: bool, rh: bool, tmp_ok: bool, w_cb: int, w_warm: int): bool = all {
    w_cb >= 64,
    w_warm >= 1,
    w_warm < 40,
    val mp = exec_path(omh, rh, tmp_ok)
    all {
      nl' = 40,
      warmup' = w_warm,
      cb' = w_cb,
      layer' = 0,
      cur_B' = w_cb,
      active_tickets' = 0,
      peak_tickets' = 0,
      layer0_B' = w_cb,
      mode_path' = mp,
      monotonic_ok' = true,
      done' = (mp == "flat"),
    }
  }

  action step_layer(tgt_B: int, has_router: bool): bool = all {
    not(done),
    mode_path == "overram-per-layer",
    layer < nl,
    val eff_tgt = if (layer < warmup) cb else if (tgt_B <= cur_B and tgt_B >= 64) tgt_B else cur_B
    val peak_here = active_tickets + 1 + (if (has_router) 1 else 0)
    val next_active = 1
    val next_layer = layer + 1
    all {
      cur_B' = eff_tgt,
      layer' = next_layer,
      active_tickets' = if (next_layer == nl) 0 else next_active,
      peak_tickets' = if (peak_here > peak_tickets) peak_here else peak_tickets,
      layer0_B' = if (layer == 0) eff_tgt else layer0_B,
      monotonic_ok' = (monotonic_ok and (eff_tgt <= cur_B)),
      done' = (next_layer == nl),
      nl' = nl,
      warmup' = warmup,
      cb' = cb,
      mode_path' = mode_path,
    }
  }

  action step = any {
    nondet omh = oneOf(Set(true, false))
    nondet rh = oneOf(Set(true, false))
    nondet tmp_ok = oneOf(Set(true, false))
    nondet w_cb = oneOf(Set(256, 512, 1024))
    nondet w_warm = oneOf(Set(1, 4))
    start_wave(omh, rh, tmp_ok, w_cb, w_warm),
    nondet tgt_B = oneOf(Set(64, 128, 256, 512, 1024))
    nondet hr = oneOf(Set(true, false))
    step_layer(tgt_B, hr),
  }

  val inv_peak_tickets_le_3 = peak_tickets <= 3
  val inv_active_tickets_le_1_between_layers = active_tickets <= 1
  val inv_layer0_uncompacted = layer0_B == cb
  val inv_monotonic = monotonic_ok
  val inv_cur_B_bounded = cur_B >= 64 and cur_B <= cb

  val inv_all = and {
    inv_peak_tickets_le_3,
    inv_active_tickets_le_1_between_layers,
    inv_layer0_uncompacted,
    inv_monotonic,
    inv_cur_B_bounded,
  }
}
