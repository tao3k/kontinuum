// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Asymmetric Root-Exact + Speculative Wave-Union Decode
// coupled with `EntropyCertificateBridge.` dynamic margin-snap governance.

module asymmetric_root_exact_wave_union_spec {
  pure val Q16_ONE: int = 65536
  pure val Q16_ARGMAX: int = 52429
  pure val Q16_BKL: int = 39322
  pure val MAX_BATCH: int = 16

  // cert_rank: 0 = BoundedKl, 1 = ArgmaxInvariant, 2 = ZeroUlpExact
  var inram_strided: bool
  var dflash_active: bool
  var coal_ready: bool
  var caller_floor_rank: int
  var protected_span: bool
  var margin_snap: bool
  var active_cert_rank: int
  var batch_b: int
  var fl_root: int
  var fl_spec: int
  var wave_union: bool

  pure def asymmetric_floor_rank(inram: bool, df: bool, coal: bool, caller_rk: int, base_rk: int): int =
    if (caller_rk >= 2) 2
    else if (inram and df and coal) 0
    else if (inram and df) 2
    else base_rk

  pure def effective_cert_rank(floor_rk: int, prot: bool, snap: bool): int =
    if (prot or snap) 2 else floor_rk

  pure def compute_fl_root(inram: bool, cert_rk: int, b: int): int =
    if (cert_rk >= 2 or inram or b > MAX_BATCH) Q16_ONE
    else if (cert_rk == 1) Q16_ARGMAX
    else Q16_BKL

  pure def compute_fl_spec(inram: bool, cert_rk: int, b: int): int =
    if (cert_rk >= 2 or b <= 1 or b > MAX_BATCH) Q16_ONE
    else if (cert_rk == 1) Q16_ARGMAX
    else Q16_BKL

  action init = all {
    inram_strided' = true,
    dflash_active' = true,
    coal_ready' = true,
    caller_floor_rank' = 0,
    protected_span' = false,
    margin_snap' = false,
    active_cert_rank' = 0,
    batch_b' = 1,
    fl_root' = Q16_ONE,
    fl_spec' = Q16_ONE,
    wave_union' = false,
  }

  action dispatchWave(inram: bool, df: bool, coal: bool, caller_rk: int, prot: bool, snap: bool, b: int): bool = all {
    val fl_rk = asymmetric_floor_rank(inram, df, coal, caller_rk, 1)
    val eff_rk = effective_cert_rank(fl_rk, prot, snap)
    val fr = compute_fl_root(inram, eff_rk, b)
    val fs = compute_fl_spec(inram, eff_rk, b)
    val wu = (fs < Q16_ARGMAX) and (b >= 2) and (b <= MAX_BATCH)
    all {
      inram_strided' = inram,
      dflash_active' = df,
      coal_ready' = coal,
      caller_floor_rank' = caller_rk,
      protected_span' = prot,
      margin_snap' = snap,
      active_cert_rank' = eff_rk,
      batch_b' = b,
      fl_root' = fr,
      fl_spec' = fs,
      wave_union' = wu,
    }
  }

  action step = any {
    // In-RAM DFlash calm B=1 (exact!)
    dispatchWave(true, true, true, 0, false, false, 1),
    // In-RAM DFlash calm B=6 / B=8 (Asymmetric Root-Exact + Speculative Wave-Union!)
    dispatchWave(true, true, true, 0, false, false, 6),
    dispatchWave(true, true, true, 0, false, false, 8),
    // In-RAM DFlash margin snap -> full ZeroUlpExact
    dispatchWave(true, true, true, 0, false, true, 6),
    // In-RAM DFlash protected span (code fence) -> full ZeroUlpExact
    dispatchWave(true, true, true, 0, true, false, 8),
    // Explicit caller ZeroUlpExact floor -> full ZeroUlpExact
    dispatchWave(true, true, true, 2, false, false, 6),
    // Non-coalesced In-RAM DFlash -> full ZeroUlpExact
    dispatchWave(true, true, false, 0, false, false, 6),
    // Prefill B=128 -> full ZeroUlpExact
    dispatchWave(true, true, true, 0, false, false, 128),
    // Over-RAM Qwen4-35B -> preserves ArgmaxInvariant (rank 1)
    dispatchWave(false, false, false, 0, false, false, 4),
  }

  // Invariant 1: In-RAM B=1 and Row 0 of every batch are ALWAYS 0-ULP exact (65536)
  val invInramRootAlwaysExact: bool =
    inram_strided implies (fl_root == Q16_ONE)

  // Invariant 2: Protected spans, margin snaps, and explicit caller ZeroUlpExact force BOTH rows exact
  val invExactOverridesBothRows: bool =
    (protected_span or margin_snap or caller_floor_rank >= 2) implies
      (active_cert_rank == 2 and fl_root == Q16_ONE and fl_spec == Q16_ONE and not(wave_union))

  // Invariant 3: B=1 and Prefill (B > 16) NEVER run Wave-Union and keep fl_spec exact
  val invB1AndPrefillExact: bool =
    (batch_b <= 1 or batch_b > MAX_BATCH) implies (fl_spec == Q16_ONE and not(wave_union))

  // Invariant 4: Wave-Union activates ONLY when cert_rank == 0 and B in 2..16
  val invWaveUnionOnlyUnderBoundedKlSpec: bool =
    wave_union implies (active_cert_rank == 0 and batch_b >= 2 and batch_b <= MAX_BATCH and fl_spec == Q16_BKL)

  // Invariant 5: Non-coalesced In-RAM + DFlash stays exact
  val invNonCoalescedStaysExact: bool =
    (inram_strided and dflash_active and not(coal_ready)) implies
      (active_cert_rank == 2 and not(wave_union))

  val invAllSafe: bool =
    invInramRootAlwaysExact and
    invExactOverridesBothRows and
    invB1AndPrefillExact and
    invWaveUnionOnlyUnderBoundedKlSpec and
    invNonCoalescedStaysExact
}
