// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutation suite for `online_pareto_kdt_calibration.qnt` (5 mutants).

module online_pareto_kdt_calibration_adversarial {
  import online_pareto_kdt_calibration.* from "./online_pareto_kdt_calibration"

  // Mutant 1: Admitting FastCommodity (is0ulp=0) under Audit0ULP violates custody
  run mutantDowngradeAuditCustodyTest = {
    init.then(all {
      req_audit' = 1,
      active_slot' = active_slot.set(0, 150),
      active_sram' = active_sram,
      active_0ulp' = active_0ulp.set(0, 0),
      active_us' = active_us.set(0, 800),
      baseline_us' = baseline_us,
      kdt_gen' = kdt_gen + 1,
      calibrations_accepted' = calibrations_accepted + 1,
      calibrations_rejected' = calibrations_rejected,
    }).expect(not(invCustodyNonDowngrade))
  }

  // Mutant 2: Admitting candidate exceeding 32768B SRAM cap violates SRAM bound
  run mutantSramOverflowTest = {
    init.then(all {
      req_audit' = req_audit,
      active_slot' = active_slot.set(1, 151),
      active_sram' = active_sram.set(1, 49152),
      active_0ulp' = active_0ulp,
      active_us' = active_us.set(1, 1500),
      baseline_us' = baseline_us,
      kdt_gen' = kdt_gen + 1,
      calibrations_accepted' = calibrations_accepted + 1,
      calibrations_rejected' = calibrations_rejected,
    }).expect(not(invSramBounded))
  }

  // Mutant 3: Admitting zero-SRAM invalid descriptor violates positive SRAM invariant
  run mutantZeroSramTest = {
    init.then(all {
      req_audit' = req_audit,
      active_slot' = active_slot,
      active_sram' = active_sram.set(2, 0),
      active_0ulp' = active_0ulp,
      active_us' = active_us,
      baseline_us' = baseline_us,
      kdt_gen' = kdt_gen,
      calibrations_accepted' = calibrations_accepted,
      calibrations_rejected' = calibrations_rejected,
    }).expect(not(invSramBounded))
  }

  // Mutant 4: Admitting slower candidate violates Pareto latency monotonicity
  run mutantLatencyRegressionTest = {
    init.then(all {
      req_audit' = req_audit,
      active_slot' = active_slot.set(0, 145),
      active_sram' = active_sram,
      active_0ulp' = active_0ulp,
      active_us' = active_us.set(0, 5000),
      baseline_us' = baseline_us,
      kdt_gen' = kdt_gen + 1,
      calibrations_accepted' = calibrations_accepted + 1,
      calibrations_rejected' = calibrations_rejected,
    }).expect(not(invParetoMonotonic))
  }

  // Mutant 5: Accepting a calibration without advancing SRFI-230 atomic generation
  run mutantStaleGenerationTest = {
    init.then(all {
      req_audit' = req_audit,
      active_slot' = active_slot.set(0, 145),
      active_sram' = active_sram,
      active_0ulp' = active_0ulp,
      active_us' = active_us.set(0, 900),
      baseline_us' = baseline_us,
      kdt_gen' = kdt_gen,
      calibrations_accepted' = calibrations_accepted + 1,
      calibrations_rejected' = calibrations_rejected,
    }).expect(not(invGenMonotonic))
  }
}
