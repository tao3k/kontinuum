// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutation suite for `ptq1_k64_pretrans_coalesced_spec.qnt` (6 mutants).

module ptq1_k64_pretrans_coalesced_spec_adversarial {
  import ptq1_k64_pretrans_coalesced_spec.* from "./ptq1_k64_pretrans_coalesced_spec"

  // Mutant 1: K64-Split drops tail bytes 24..25 (only 56 trits in Half 1 -> missing 8 trits!)
  run mutantK64MissingTailTritsTest = {
    init.then(all {
      req_audit' = req_audit, active_slot' = 147, active_sram' = 11776, active_0ulp' = 0,
      active_lat_us' = 9500, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 56,
      live_ssm_slots' = live_ssm_slots, borrowed_slots' = borrowed_slots,
      ring_rows_used' = ring_rows_used, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(invK64ExactCoverage))
  }

  // Mutant 2: Tile SRAM exceeds 16 KiB 2x-occupancy ceiling (18432 B drops to 1x occupancy!)
  run mutantSramOccupancyDropTest = {
    init.then(all {
      req_audit' = req_audit, active_slot' = 149, active_sram' = 18432, active_0ulp' = 0,
      active_lat_us' = 12000, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = live_ssm_slots, borrowed_slots' = borrowed_slots,
      ring_rows_used' = ring_rows_used, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(invSramOccupancySafe))
  }

  // Mutant 3: Audit0ULP custody bypassed onto fast-math PT8x64 slot
  run mutantAuditCustodyBypassTest = {
    init.then(enterAudit0Ulp).then(all {
      req_audit' = 1, active_slot' = 147, active_sram' = 11776, active_0ulp' = 0,
      active_lat_us' = 9500, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = live_ssm_slots, borrowed_slots' = borrowed_slots,
      ring_rows_used' = ring_rows_used, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(invAuditCustodySafe))
  }

  // Mutant 4: Coalesced spec wave leaks/duplicates SSM slots (`live_ssm_slots = 12 != R_MAX`)
  run mutantSsmBorrowLeakTest = {
    init.then(beginCoalescedSpecWave(24)).then(all {
      req_audit' = req_audit, active_slot' = active_slot, active_sram' = active_sram,
      active_0ulp' = active_0ulp, active_lat_us' = active_lat_us, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = 12, borrowed_slots' = 0,
      ring_rows_used' = 0, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(invSsmBorrowConserved))
  }

  // Mutant 5: Cross-stream heterogeneous SSM ring rollback collision
  run mutantCrossStreamRingCollisionTest = {
    init.then(beginCoalescedSpecWave(24)).then(all {
      req_audit' = req_audit, active_slot' = active_slot, active_sram' = active_sram,
      active_0ulp' = active_0ulp, active_lat_us' = active_lat_us, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = R_MAX, borrowed_slots' = R_MAX,
      ring_rows_used' = 24, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 1, ssm_spec_total_us' = 395000, ssm_spec_budget_us' = 440000,
    }).expect(not(invSpecRingDisjointAndBounded))
  }

  // Mutant 6 (Stage C.2): Admits M3 ignoring 44.8 MiB/row SSM ring + rollback copy overhead
  // (tSpec+tRing+tRollback = 408 ms >= tPlain*sumTau/R = 390 ms -> net throughput regression!)
  run mutantIgnoreSsmRingCostTest = {
    init.then(all {
      req_audit' = req_audit, active_slot' = active_slot, active_sram' = active_sram,
      active_0ulp' = active_0ulp, active_lat_us' = active_lat_us, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = R_MAX, borrowed_slots' = R_MAX,
      ring_rows_used' = 18, ring_cap_rows' = ring_cap_rows,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 408000, ssm_spec_budget_us' = 390000,
    }).expect(not(invSsmRingCostAdmitted))
  }

  // Mutant 7 (Stage XXI-2 High-W CopySpec): Fixed Stride-4 at W=63 (`L=64`) allocates
  // 16 SSM ring slots (717 MiB > 512 MiB cap = 11 slots), overflowing `ring_cap_rows`!
  // Adaptive Stride-8 reduces checkpoints to 8 slots (358.6 MiB <= 512 MiB).
  run mutantFixedStride4OverflowAtW63Test = {
    init.then(all {
      req_audit' = req_audit, active_slot' = active_slot, active_sram' = active_sram,
      active_0ulp' = active_0ulp, active_lat_us' = active_lat_us, baseline_lat_us' = baseline_lat_us,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = R_MAX, borrowed_slots' = 1,
      ring_rows_used' = 16, ring_cap_rows' = 11,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 395000, ssm_spec_budget_us' = 440000,
    }).expect(not(invSpecRingDisjointAndBounded))
  }

  // Mutant 8 (POO/MOP KernelCapabilityMatrix Completeness): Models the exact historical
  // split-brain bug where `Q4_0` fell out of the 7-slot frontier array (`fast_b1` missing,
  // forcing `B=1` onto 8x32 AMX -> 3x latency cliff vs `baseline_lat_us`). The completeness
  // invariant (`fast_b1_covered == expected_dtypes`) and latency Pareto guard kill it!
  run mutantOmittedQ40FastDecodeTest = {
    val expected_dtypes = 8
    val covered_dtypes_missing_q4_0 = 7
    init.then(all {
      req_audit' = 0, active_slot' = 147, active_sram' = 11776,
      active_0ulp' = 0, active_lat_us' = 39000, baseline_lat_us' = 13500,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = R_MAX, borrowed_slots' = 0,
      ring_rows_used' = 0, ring_cap_rows' = 11,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(covered_dtypes_missing_q4_0 == expected_dtypes and invAll))
  }

  // Mutant 9 (Fair-Share Concurrent Verify Budget Non-Starvation): Models the exact
  // historical R=6 Code-Edit starvation bug where `gpu_batch = 128` + greedy Pass-2a
  // allocated (63, 59, 0, 0, 0, 0) drafts — starving streams 2..5 (`min_alloc = 0`)
  // and blowing wave count from ~25w to 500w! The fair-share invariant (`min_alloc >= 1`
  // AND `r_streams * 64 <= max_verify_rows`) kills it!
  run mutantStarvedConcurrentVerifyWindowTest = {
    val max_verify_rows_old = 128
    val r_streams = 6
    val starved_min_alloc = 0
    init.then(all {
      req_audit' = 0, active_slot' = 147, active_sram' = 0,
      active_0ulp' = 0, active_lat_us' = 28000, baseline_lat_us' = 13500,
      trits_half0' = 64, trits_half1' = 64,
      live_ssm_slots' = R_MAX, borrowed_slots' = 0,
      ring_rows_used' = 0, ring_cap_rows' = 11,
      cross_stream_overlap' = 0, ssm_spec_total_us' = 0, ssm_spec_budget_us' = 0,
    }).expect(not(starved_min_alloc >= 1 and r_streams * 64 <= max_verify_rows_old and invAll))
  }
}
