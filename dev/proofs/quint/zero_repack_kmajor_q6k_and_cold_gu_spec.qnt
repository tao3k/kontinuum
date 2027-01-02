// Quint specification for Zero-Repack K-Major Q6_K (LM-Head Shortlist/Full + Linear),
// Dense Q8_0/Q5_0 Linear, and 16-Lane Cold MoE Q4_K GU dispatch safety.
module zero_repack_kmajor_q6k_and_cold_gu_spec {
  var batch_b: int
  var vocab_v: int
  var shortlist_len: int
  var hidden_k: int
  var ff_e: int
  var extra_ram_bytes: int
  var active_sram_bytes: int
  var active_n_blks: int
  var active_cold_grid_x: int
  var active_path: str
  var pso_q6k_sl_ok: bool
  var pso_q6k_lin_ok: bool
  var pso_q8_q5_lin_ok: bool
  var pso_cold_16l_ok: bool

  pure def ceil_div(a: int, b: int): int = (a + b - 1) / b
  pure def q6k_sram(bm: int): int = (bm * 136 + 128 * 36) * 2
  pure def dense_sram(bm: int): int = (bm * 68 + 64 * 36) * 2

  action init = all {
    batch_b' = 8,
    vocab_v' = 262144,
    shortlist_len' = 88064,
    hidden_k' = 2816,
    ff_e' = 704,
    extra_ram_bytes' = 0,
    active_sram_bytes' = 0,
    active_n_blks' = 0,
    active_cold_grid_x' = ceil_div(704, 4),
    active_path' = "idle",
    pso_q6k_sl_ok' = true,
    pso_q6k_lin_ok' = true,
    pso_q8_q5_lin_ok' = true,
    pso_cold_16l_ok' = true,
  }

  action dispatch_q6k_shortlist(b: int, sl: int, k: int, pso_ok: bool): bool = all {
    b >= 1, b <= 16, sl >= 64, sl <= vocab_v, k >= 256,
    batch_b' = b,
    vocab_v' = vocab_v,
    shortlist_len' = sl,
    hidden_k' = k,
    ff_e' = ff_e,
    extra_ram_bytes' = 0,
    pso_q6k_sl_ok' = pso_ok,
    pso_q6k_lin_ok' = pso_q6k_lin_ok,
    pso_q8_q5_lin_ok' = pso_q8_q5_lin_ok,
    pso_cold_16l_ok' = pso_cold_16l_ok,
    active_cold_grid_x' = active_cold_grid_x,
    if (pso_ok and k % 256 == 0) all {
      active_sram_bytes' = q6k_sram(if (b <= 8) 8 else 16),
      active_n_blks' = ceil_div(sl, 32),
      active_path' = if (b <= 8) "q6k_sl_kmajor_m8" else "q6k_sl_kmajor_m16",
    } else all {
      active_sram_bytes' = 10880,
      active_n_blks' = ceil_div(sl, 64),
      active_path' = "q6k_sl_legacy_r1_pk",
    },
  }

  action dispatch_dense_linear(dt: str, b: int, k: int, pso_ok: bool): bool = all {
    b >= 1, b <= 16, k >= 64,
    batch_b' = b,
    vocab_v' = vocab_v,
    shortlist_len' = shortlist_len,
    hidden_k' = k,
    ff_e' = ff_e,
    extra_ram_bytes' = 0,
    pso_q6k_sl_ok' = pso_q6k_sl_ok,
    pso_q6k_lin_ok' = if (dt == "q6_k") pso_ok else pso_q6k_lin_ok,
    pso_q8_q5_lin_ok' = if (dt != "q6_k") pso_ok else pso_q8_q5_lin_ok,
    pso_cold_16l_ok' = pso_cold_16l_ok,
    active_n_blks' = 0,
    active_cold_grid_x' = active_cold_grid_x,
    if (dt == "q6_k" and pso_ok and b >= 5 and b <= 8 and k % 256 == 0) all {
      active_sram_bytes' = q6k_sram(8),
      active_path' = "q6k_lin_kmajor_m8",
    } else if ((dt == "q8_0" or dt == "q5_0") and pso_ok and b >= 5 and b <= 8 and k % 64 == 0) all {
      active_sram_bytes' = dense_sram(8),
      active_path' = "q8_q5_lin_kmajor_m8",
    } else all {
      active_sram_bytes' = 4224,
      active_path' = "dense_legacy",
    },
  }

  action dispatch_cold_gu(ffe: int, k: int, pso_ok: bool): bool = all {
    ffe >= 64, ffe <= 4096, k >= 256,
    batch_b' = batch_b,
    vocab_v' = vocab_v,
    shortlist_len' = shortlist_len,
    hidden_k' = k,
    ff_e' = ffe,
    extra_ram_bytes' = 0,
    pso_q6k_sl_ok' = pso_q6k_sl_ok,
    pso_q6k_lin_ok' = pso_q6k_lin_ok,
    pso_q8_q5_lin_ok' = pso_q8_q5_lin_ok,
    pso_cold_16l_ok' = pso_ok,
    active_n_blks' = 0,
    active_sram_bytes' = 0,
    active_cold_grid_x' = ceil_div(ffe, 4),
    active_path' = if (pso_ok and k % 256 == 0) "cold_gu_16l_64t" else "cold_gu_legacy_128t",
  }

  action step = any {
    nondet b = oneOf(Set(1, 4, 5, 8, 9, 12, 16))
    nondet sl = oneOf(Set(16384, 32768, 88064, 262144))
    nondet k = oneOf(Set(512, 2048, 2816, 2880))
    nondet ok = oneOf(Set(true, false))
    dispatch_q6k_shortlist(b, sl, k, ok),

    nondet dt = oneOf(Set("q6_k", "q8_0", "q5_0"))
    nondet b = oneOf(Set(1, 4, 5, 8, 12))
    nondet k = oneOf(Set(128, 704, 2048, 2816, 2880))
    nondet ok = oneOf(Set(true, false))
    dispatch_dense_linear(dt, b, k, ok),

    nondet ffe = oneOf(Set(512, 704, 1408, 2048))
    nondet k = oneOf(Set(256, 2816, 2880))
    nondet ok = oneOf(Set(true, false))
    dispatch_cold_gu(ffe, k, ok),
  }

  val inv_zero_extra_ram = extra_ram_bytes == 0
  val inv_sram_budget = active_sram_bytes <= 32768
  val inv_nblks_fit = active_n_blks <= ceil_div(vocab_v, 4)
  val inv_q6k_k256_safe =
    (active_path == "q6k_sl_kmajor_m8" or active_path == "q6k_sl_kmajor_m16" or
     active_path == "q6k_lin_kmajor_m8" or active_path == "cold_gu_16l_64t")
    implies (hidden_k % 256 == 0)
  val inv_q8_q5_k64_safe =
    (active_path == "q8_q5_lin_kmajor_m8") implies (hidden_k % 64 == 0 and batch_b >= 5 and batch_b <= 8)
  val inv_cold_grid_equiv = active_cold_grid_x == ceil_div(ff_e, 4)
  val inv_all = and(inv_zero_extra_ram, inv_sram_budget, inv_nblks_fit, inv_q6k_k256_safe, inv_q8_q5_k64_safe, inv_cold_grid_equiv)
}
