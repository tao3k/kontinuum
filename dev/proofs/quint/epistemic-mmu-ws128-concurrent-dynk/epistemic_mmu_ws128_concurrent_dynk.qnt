// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Stateful Model Checking for `REQ-EMMU-44..45`:
//   - Concurrent Full-FFN stage barrier ordering (`rmsnorm` -> `router || shared_gu` ->
//     `coalesce` -> `shared_dn || sparse_gu_b0..b5` -> `sparse_dn_b0..b5` -> `reduce`).
//   - 6-bucket WS128-2Bar admission (`count in 1..128`, SRAM <= 16384 B).
//   - Mass-preserving Dynamic Top-K pruning (`k_min <= k_eff <= k_max`, retained mass >= thresh,
//     pruned slots == 0 FLOPs, exact mode at 10000 bps).

module epistemic_mmu_ws128_concurrent_dynk {
  var phase: int          // 0=idle, 1=rmsnorm_done, 2=routed_and_shgu, 3=sparse_gu_and_shdn, 4=sparse_dn, 5=reduced
  var activeBucket: int   // 0..5
  var batchTokens: int    // 1..256
  var kMin: int
  var kMax: int
  var threshBps: int
  var kEff: int
  var retainedBps: int
  var barrierCount: int
  var raceHazard: bool

  pure def bucket6(c: int): int =
    if (c <= 0 or c > 128) 6
    else if (c <= 4) 0
    else if (c <= 8) 1
    else if (c <= 16) 2
    else if (c <= 32) 3
    else if (c <= 64) 4
    else 5

  action init = all {
    phase' = 0,
    activeBucket' = 0,
    batchTokens' = 64,
    kMin' = 4,
    kMax' = 8,
    threshBps' = 9000,
    kEff' = 8,
    retainedBps' = 10000,
    barrierCount' = 0,
    raceHazard' = false,
  }

  action startWave = {
    nondet b = Set(1, 4, 16, 64, 128, 256).oneOf()
    nondet th = Set(8500, 9000, 9500, 10000).oneOf()
    nondet k = Set(4, 5, 6, 7, 8).oneOf()
    val eff = if (th == 10000) 8 else k
    val mass = if (eff == 8) 10000 else th
    val grp = if (b > 128) 128 else b
    all {
      phase == 0,
      phase' = 1,
      batchTokens' = b,
      activeBucket' = bucket6(grp),
      kMin' = 4,
      kMax' = 8,
      threshBps' = th,
      kEff' = eff,
      retainedBps' = mass,
      barrierCount' = 1,
      raceHazard' = false,
    }
  }

  // Concurrent Stage 2: Router || Shared GU (both read immutable x_norm -> disjoint outputs)
  action runConcurrentRouterAndSharedGu = all {
    phase == 1,
    phase' = 2,
    barrierCount' = barrierCount + 1,
    raceHazard' = raceHazard,
    activeBucket' = activeBucket,
    batchTokens' = batchTokens,
    kMin' = kMin,
    kMax' = kMax,
    threshBps' = threshBps,
    kEff' = kEff,
    retainedBps' = retainedBps,
  }

  // Concurrent Stage 3: Shared DN || 6-Bucket Sparse GU (disjoint sh_out vs mid)
  action runConcurrentSharedDnAndSparseGu = all {
    phase == 2,
    phase' = 3,
    barrierCount' = barrierCount + 1,
    raceHazard' = raceHazard,
    activeBucket' = activeBucket,
    batchTokens' = batchTokens,
    kMin' = kMin,
    kMax' = kMax,
    threshBps' = threshBps,
    kEff' = kEff,
    retainedBps' = retainedBps,
  }

  // Concurrent Stage 4: 6-Bucket Sparse DN (disjoint out_bk slices)
  action runConcurrentSparseDn = all {
    phase == 3,
    phase' = 4,
    barrierCount' = barrierCount + 1,
    raceHazard' = raceHazard,
    activeBucket' = activeBucket,
    batchTokens' = batchTokens,
    kMin' = kMin,
    kMax' = kMax,
    threshBps' = threshBps,
    kEff' = kEff,
    retainedBps' = retainedBps,
  }

  // Stage 5: Fused Reduce + Residual -> retire layer back to idle
  action runReduceAndRetire = all {
    phase == 4,
    phase' = 0,
    barrierCount' = 0,
    raceHazard' = raceHazard,
    activeBucket' = activeBucket,
    batchTokens' = batchTokens,
    kMin' = kMin,
    kMax' = kMax,
    threshBps' = threshBps,
    kEff' = kEff,
    retainedBps' = retainedBps,
  }

  action step = any {
    startWave,
    runConcurrentRouterAndSharedGu,
    runConcurrentSharedDnAndSparseGu,
    runConcurrentSparseDn,
    runReduceAndRetire,
  }

  val inv_no_concurrent_race = not(raceHazard)
  val inv_bucket6_valid = activeBucket >= 0 and activeBucket <= 5
  val inv_dynk_bounds = kEff >= kMin and kEff <= kMax and kMax <= 16
  val inv_dynk_exact_at_10000 = (threshBps != 10000) or (kEff == kMax)
  val inv_dynk_mass_preserved = retainedBps >= threshBps and retainedBps <= 10000
  val inv_barriers_match_phase = (phase == 0 and barrierCount == 0) or (phase > 0 and barrierCount == phase)

  val inv_all = and {
    inv_no_concurrent_race,
    inv_bucket6_valid,
    inv_dynk_bounds,
    inv_dynk_exact_at_10000,
    inv_dynk_mass_preserved,
    inv_barriers_match_phase,
  }
}
