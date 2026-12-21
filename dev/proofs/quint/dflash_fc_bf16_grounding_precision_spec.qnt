// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine specification for Zero-Decode-Cost Native BF16 `w-fc`
// Context-Grounding Precision (`DF-FC-BF16`).

module dflash_fc_bf16_grounding_precision_spec {

  pure def cdiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def fc_extra_mb(h: int, fc_c: int): int =
    val b16 = h * fc_c * 2
    val bq4 = h * (fc_c / 32) * 18
    if (b16 <= bq4) 0 else cdiv(b16 - bq4, 1048576)

  pure def fc_bf16_admissible(
    real_mtap: bool, dtype_bf16: bool, pso_ok: bool,
    h: int, fc_c: int, ram_with_fr: int, ram_lim: int
  ): bool =
    and {
      real_mtap,
      dtype_bf16,
      pso_ok,
      h > 0,
      fc_c > 0,
      fc_c % 32 == 0,
      ram_with_fr + fc_extra_mb(h, fc_c) <= ram_lim,
    }

  var loaded: bool
  var fc_bf16: bool
  var fc_packed_q4: bool
  var ram_mb: int
  var ram_lim_mb: int
  var k_fr: int
  var k_fr_base: int
  var last_ground_g: int
  var last_ground_dispatches: int
  var decode_fc_dispatches: int
  var tape_max_used: int

  action init = all {
    loaded' = false,
    fc_bf16' = false,
    fc_packed_q4' = false,
    ram_mb' = 0,
    ram_lim_mb' = 448,
    k_fr' = 32768,
    k_fr_base' = 32768,
    last_ground_g' = 0,
    last_ground_dispatches' = 0,
    decode_fc_dispatches' = 0,
    tape_max_used' = 0,
  }

  action load_ckpt(
    real_mtap: bool, dtype_bf16: bool, pso_ok: bool, alloc_ok: bool,
    h: int, fc_c: int, base_with_fr: int, lim: int, base_kfr: int
  ): bool = all {
    base_with_fr <= lim,
    val adm = fc_bf16_admissible(real_mtap, dtype_bf16, pso_ok, h, fc_c, base_with_fr, lim)
    val use_bf16 = adm and alloc_ok
    val extra = if (use_bf16) fc_extra_mb(h, fc_c) else 0
    all {
      loaded' = true,
      fc_bf16' = use_bf16,
      fc_packed_q4' = (real_mtap and not(use_bf16)),
      ram_mb' = base_with_fr + extra,
      ram_lim_mb' = lim,
      k_fr' = base_kfr,
      k_fr_base' = base_kfr,
      last_ground_g' = 0,
      last_ground_dispatches' = 0,
      decode_fc_dispatches' = 0,
      tape_max_used' = 0,
    }
  }

  action ground_chunk(g: int): bool = all {
    loaded,
    g >= 1,
    g <= 64,
    val fc_disps = if (fc_bf16) cdiv(g, 8) else 2
    val total_fused = 1 + fc_disps + 1 + 15 + 70
    all {
      last_ground_g' = g,
      last_ground_dispatches' = fc_disps,
      tape_max_used' = if (total_fused > tape_max_used) total_fused else tape_max_used,
      loaded' = loaded,
      fc_bf16' = fc_bf16,
      fc_packed_q4' = fc_packed_q4,
      ram_mb' = ram_mb,
      ram_lim_mb' = ram_lim_mb,
      k_fr' = k_fr,
      k_fr_base' = k_fr_base,
      decode_fc_dispatches' = decode_fc_dispatches,
    }
  }

  action run_diffusion_step = all {
    loaded,
    // w-fc is NEVER dispatched inside the 5-layer block-diffusion loop.
    decode_fc_dispatches' = decode_fc_dispatches,
    loaded' = loaded,
    fc_bf16' = fc_bf16,
    fc_packed_q4' = fc_packed_q4,
    ram_mb' = ram_mb,
    ram_lim_mb' = ram_lim_mb,
    k_fr' = k_fr,
    k_fr_base' = k_fr_base,
    last_ground_g' = last_ground_g,
    last_ground_dispatches' = last_ground_dispatches,
    tape_max_used' = tape_max_used,
  }

  action step = any {
    nondet real_m = oneOf(Set(true, false))
    nondet dt_bf16 = oneOf(Set(true, false))
    nondet pso_ok = oneOf(Set(true, false))
    nondet alloc_ok = oneOf(Set(true, false))
    nondet lim = oneOf(Set(256, 350, 448, 512))
    nondet base_mb = oneOf(Set(180, 250, 316, 400))
    all {
      base_mb <= lim,
      load_ckpt(real_m, dt_bf16, pso_ok, alloc_ok, 2816, 16896, base_mb, lim, 32768),
    },
    nondet g = oneOf(Set(1, 2, 4, 7, 8, 9, 16, 31, 32, 64))
    ground_chunk(g),
    run_diffusion_step,
  }

  val inv_ram_within_limit = ram_mb <= ram_lim_mb
  val inv_frspec_preserved = k_fr == k_fr_base
  val inv_exclusive_mode = not(fc_bf16 and fc_packed_q4)
  val inv_tape_capacity = tape_max_used <= 160
  val inv_zero_decode_fc_cost = decode_fc_dispatches == 0
  val inv_ground_stripe_exact =
    if (last_ground_g > 0 and fc_bf16)
      last_ground_dispatches == cdiv(last_ground_g, 8) and last_ground_dispatches <= 8
    else
      true

  val inv_all = and {
    inv_ram_within_limit,
    inv_frspec_preserved,
    inv_exclusive_mode,
    inv_tape_capacity,
    inv_zero_decode_fc_cost,
    inv_ground_stripe_exact,
  }
}
