// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0070 Track XIX-2: Online Auto-Pareto KDT Calibration & Dual-Custody
// Non-Downgrade Safety (`online_pareto_kdt_calibration.qnt`).

module online_pareto_kdt_calibration {
  pure val MAX_SRAM = 32768
  pure val MAX_BUCKETS = 3

  // Custody: 1 = Audit0ULP, 0 = FastCommodity
  var req_audit : int
  var active_slot : int -> int
  var active_sram : int -> int
  var active_0ulp : int -> int
  var active_us   : int -> int
  var baseline_us : int -> int
  var kdt_gen     : int
  var calibrations_accepted : int
  var calibrations_rejected : int

  action init = all {
    req_audit' = 1,
    active_slot' = Map(0 -> 141, 1 -> 143, 2 -> 144),
    active_sram' = Map(0 -> 8192, 1 -> 16384, 2 -> 24576),
    active_0ulp' = Map(0 -> 1, 1 -> 1, 2 -> 1),
    active_us'   = Map(0 -> 1200, 1 -> 2400, 2 -> 4800),
    baseline_us' = Map(0 -> 1200, 1 -> 2400, 2 -> 4800),
    kdt_gen' = 1,
    calibrations_accepted' = 0,
    calibrations_rejected' = 0,
  }

  action switchToFastCommodity = all {
    req_audit == 1,
    req_audit' = 0,
    active_slot' = active_slot,
    active_sram' = active_sram,
    active_0ulp' = active_0ulp,
    active_us'   = active_us,
    baseline_us' = baseline_us,
    kdt_gen' = kdt_gen + 1,
    calibrations_accepted' = calibrations_accepted,
    calibrations_rejected' = calibrations_rejected,
  }

  action calibrateCandidate(b: int, slot: int, sram: int, is0ulp: int, cand_us: int): bool = {
    val custody_ok = (req_audit == 0 or is0ulp == 1)
    val sram_ok    = (sram > 0 and sram <= MAX_SRAM)
    val faster     = (cand_us > 0 and cand_us < active_us.get(b))
    val admit      = (custody_ok and sram_ok and faster)
    all {
      b >= 0, b < MAX_BUCKETS,
      req_audit' = req_audit,
      baseline_us' = baseline_us,
      active_slot' = if (admit) active_slot.set(b, slot) else active_slot,
      active_sram' = if (admit) active_sram.set(b, sram) else active_sram,
      active_0ulp' = if (admit) active_0ulp.set(b, is0ulp) else active_0ulp,
      active_us'   = if (admit) active_us.set(b, cand_us) else active_us,
      kdt_gen'     = if (admit) kdt_gen + 1 else kdt_gen,
      calibrations_accepted' = if (admit) calibrations_accepted + 1 else calibrations_accepted,
      calibrations_rejected' = if (admit) calibrations_rejected else calibrations_rejected + 1,
    }
  }

  action step = any {
    switchToFastCommodity,
    {
      nondet b = 0.to(MAX_BUCKETS - 1).oneOf()
      nondet slot = Set(143, 144, 145, 146, 150, 151).oneOf()
      nondet sram = Set(0, 16384, 24576, 32768, 49152).oneOf()
      nondet is0ulp = Set(0, 1).oneOf()
      nondet us = Set(600, 1100, 2000, 5000).oneOf()
      calibrateCandidate(b, slot, sram, is0ulp, us)
    },
  }

  val invCustodyNonDowngrade =
    0.to(MAX_BUCKETS - 1).forall(b => req_audit == 0 or active_0ulp.get(b) == 1)

  val invSramBounded =
    0.to(MAX_BUCKETS - 1).forall(b => active_sram.get(b) > 0 and active_sram.get(b) <= MAX_SRAM)

  val invParetoMonotonic =
    0.to(MAX_BUCKETS - 1).forall(b => active_us.get(b) > 0 and active_us.get(b) <= baseline_us.get(b))

  val invGenMonotonic = kdt_gen >= 1 + calibrations_accepted

  val invAll =
    invCustodyNonDowngrade and invSramBounded and invParetoMonotonic and invGenMonotonic
}
