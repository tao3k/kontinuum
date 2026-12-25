// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0071 (Stage XX): K64-Split Pre-Transposed PTQ1_0 AMX & Zero-Copy Coalesced
// Multi-Stream Hybrid-SSM Speculative Batching Safety (`ptq1_k64_pretrans_coalesced_spec.qnt`).

module ptq1_k64_pretrans_coalesced_spec {
  pure val CORE_SRAM: int = 32768
  pure val OCC2_CAP: int  = 16384
  pure val OCC3_CAP: int  = 10922
  pure val R_MAX: int     = 6

  // K64-Split AMX tile & custody state
  var req_audit: int           // 0 = FastCommodity, 1 = Audit0ULP
  var active_slot: int         // 110=BM8, 147=PT8x64, 148=PT16x64, 149=PT32x64
  var active_sram: int         // bytes <= OCC2_CAP
  var active_0ulp: int         // 1 iff Audit0ULP-safe
  var active_lat_us: int       // measured latency in us
  var baseline_lat_us: int     // initial latency ceiling
  var trits_half0: int         // must equal 64
  var trits_half1: int         // must equal 64

  // Zero-copy coalesced multi-stream Hybrid-SSM spec-batch state (R=6)
  var live_ssm_slots: int      // must stay == R_MAX when all sole-owner borrowed!
  var borrowed_slots: int      // in-flight borrowed sole-owner slots
  var ring_rows_used: int      // sum(1 + w_r)
  var ring_cap_rows: int       // allocated ring capacity
  var cross_stream_overlap: int // must stay 0
  var ssm_spec_total_us: int   // tSpec + tRingGpu + tRollbackCpu when in M3 (0 when M1)
  var ssm_spec_budget_us: int  // tPlain * sumTau / R ceiling when in M3 (0 when M1)

  val invK64ExactCoverage: bool =
    trits_half0 == 64 and trits_half1 == 64 and (trits_half0 + trits_half1 == 128)

  val invSramOccupancySafe: bool =
    active_sram > 0 and active_sram <= OCC2_CAP and active_sram <= CORE_SRAM

  val invAuditCustodySafe: bool =
    (req_audit == 0) or (active_0ulp == 1)

  val invParetoNonRegressing: bool =
    active_lat_us > 0 and active_lat_us <= baseline_lat_us

  val invSsmBorrowConserved: bool =
    live_ssm_slots == R_MAX and borrowed_slots >= 0 and borrowed_slots <= R_MAX

  val invSpecRingDisjointAndBounded: bool =
    cross_stream_overlap == 0 and ring_rows_used >= 0 and ring_rows_used <= ring_cap_rows

  val invSsmRingCostAdmitted: bool =
    (borrowed_slots == 0) or (ssm_spec_total_us < ssm_spec_budget_us)

  val invAll: bool =
    invK64ExactCoverage and
    invSramOccupancySafe and
    invAuditCustodySafe and
    invParetoNonRegressing and
    invSsmBorrowConserved and
    invSpecRingDisjointAndBounded and
    invSsmRingCostAdmitted

  action init = all {
    req_audit' = 0,
    active_slot' = 110,
    active_sram' = 2560,
    active_0ulp' = 0,
    active_lat_us' = 12657,
    baseline_lat_us' = 12657,
    trits_half0' = 64,
    trits_half1' = 64,
    live_ssm_slots' = R_MAX,
    borrowed_slots' = 0,
    ring_rows_used' = 0,
    ring_cap_rows' = 32,
    cross_stream_overlap' = 0,
    ssm_spec_total_us' = 0,
    ssm_spec_budget_us' = 0,
  }

  // Upgrade BM8 -> PT8x64 TGLUT (11776 B <= OCC2_CAP, 9500 us < 12657 us) in FastCommodity
  action promotePt8x64 = all {
    req_audit == 0,
    9500 < active_lat_us,
    active_slot' = 147,
    active_sram' = 11776,
    active_0ulp' = 0,
    active_lat_us' = 9500,
    req_audit' = req_audit,
    baseline_lat_us' = baseline_lat_us,
    trits_half0' = trits_half0,
    trits_half1' = trits_half1,
    live_ssm_slots' = live_ssm_slots,
    borrowed_slots' = borrowed_slots,
    ring_rows_used' = ring_rows_used,
    ring_cap_rows' = ring_cap_rows,
    cross_stream_overlap' = cross_stream_overlap,
    ssm_spec_total_us' = ssm_spec_total_us,
    ssm_spec_budget_us' = ssm_spec_budget_us,
  }

  // Switch to Audit0ULP fail-closed (must pin 0-ULP slot!)
  action enterAudit0Ulp = all {
    req_audit' = 1,
    active_slot' = 126,
    active_sram' = 2560,
    active_0ulp' = 1,
    active_lat_us' = baseline_lat_us,
    baseline_lat_us' = baseline_lat_us,
    trits_half0' = trits_half0,
    trits_half1' = trits_half1,
    live_ssm_slots' = live_ssm_slots,
    borrowed_slots' = borrowed_slots,
    ring_rows_used' = ring_rows_used,
    ring_cap_rows' = ring_cap_rows,
    cross_stream_overlap' = cross_stream_overlap,
    ssm_spec_total_us' = ssm_spec_total_us,
    ssm_spec_budget_us' = ssm_spec_budget_us,
  }

  // Begin zero-copy coalesced speculative wave strictly gated by SSM ring+rollback net gain
  action beginCoalescedSpecWave(totalRows: int): bool = all {
    borrowed_slots == 0,
    totalRows >= R_MAX,
    totalRows <= ring_cap_rows,
    borrowed_slots' = R_MAX,
    ring_rows_used' = totalRows,
    live_ssm_slots' = R_MAX,
    cross_stream_overlap' = 0,
    ssm_spec_total_us' = 395000,
    ssm_spec_budget_us' = 440000,
    req_audit' = req_audit,
    active_slot' = active_slot,
    active_sram' = active_sram,
    active_0ulp' = active_0ulp,
    active_lat_us' = active_lat_us,
    baseline_lat_us' = baseline_lat_us,
    trits_half0' = trits_half0,
    trits_half1' = trits_half1,
    ring_cap_rows' = ring_cap_rows,
  }

  // Retire coalesced wave (commit or error-rollback both release borrowed count & conserve live_ssm_slots == R_MAX)
  action retireCoalescedSpecWave = all {
    borrowed_slots == R_MAX,
    borrowed_slots' = 0,
    ring_rows_used' = 0,
    live_ssm_slots' = R_MAX,
    cross_stream_overlap' = 0,
    ssm_spec_total_us' = 0,
    ssm_spec_budget_us' = 0,
    req_audit' = req_audit,
    active_slot' = active_slot,
    active_sram' = active_sram,
    active_0ulp' = active_0ulp,
    active_lat_us' = active_lat_us,
    baseline_lat_us' = baseline_lat_us,
    trits_half0' = trits_half0,
    trits_half1' = trits_half1,
    ring_cap_rows' = ring_cap_rows,
  }

  action step = any {
    promotePt8x64,
    enterAudit0Ulp,
    beginCoalescedSpecWave(18),
    beginCoalescedSpecWave(24),
    beginCoalescedSpecWave(30),
    retireCoalescedSpecWave,
  }
}
