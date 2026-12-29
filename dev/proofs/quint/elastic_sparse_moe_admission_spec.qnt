// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ElasticSparseMoeAdmissionSpec.lean`.
// POO-unified Scale-Invariant Elastic Sparse-MoE Admission (`EA-1..EA-4`) + 6 mutants.

module elastic_sparse_moe_admission_positive {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_hardcoded_gib_threshold {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 1,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_burst_ordering_inverted {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 1,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_spoofed_moe_bypass_spine_floor {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 1,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_elastic_ledger_overcharges_full_file {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 1,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_elastic_admit_breaches_windowserver_floor {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 1,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 0,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}

module neg_slab_driver_inflates_floor_to_burst3 {
  var ledgerStage: int
  var ledgerOverchargeFullFile: int
  var windowServerFloorBreach: int
  var slabFloorBurstInflation: int
  var eaStage: int
  var hardcodedGibViolations: int
  var burstMonotonicityDrift: int
  var antiSpoofSpineBreach: int

  action init = all {
    ledgerStage' = 0,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = 0,
    eaStage' = 0,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    antiSpoofSpineBreach' = 0,
  }

  action stepReserveTruthfulElasticWorkingSet: bool = all {
    (ledgerStage == 0),
    ledgerStage' = 1,
    ledgerOverchargeFullFile' = 0,
    windowServerFloorBreach' = 0,
    slabFloorBurstInflation' = slabFloorBurstInflation, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepBindPreWiredSlabWithinElasticFloor: bool = all {
    (ledgerStage == 1),
    ledgerStage' = 2,
    slabFloorBurstInflation' = 1,
    ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, eaStage' = eaStage, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepComputeProportionalElasticTier: bool = all {
    (eaStage == 0),
    eaStage' = 1,
    hardcodedGibViolations' = 0,
    burstMonotonicityDrift' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, antiSpoofSpineBreach' = antiSpoofSpineBreach,
  }

  action stepVerifyAntiSpoofSpineFloor: bool = all {
    (eaStage == 1),
    eaStage' = 2,
    antiSpoofSpineBreach' = 0,
    ledgerStage' = ledgerStage, ledgerOverchargeFullFile' = ledgerOverchargeFullFile, windowServerFloorBreach' = windowServerFloorBreach, slabFloorBurstInflation' = slabFloorBurstInflation, hardcodedGibViolations' = hardcodedGibViolations, burstMonotonicityDrift' = burstMonotonicityDrift,
  }

  action step = any {
    stepReserveTruthfulElasticWorkingSet,
    stepBindPreWiredSlabWithinElasticFloor,
    stepComputeProportionalElasticTier,
    stepVerifyAntiSpoofSpineFloor,
  }

  val invZeroLedgerOverchargeFullFile = (ledgerOverchargeFullFile == 0)
  val invZeroWindowServerFloorBreach = (windowServerFloorBreach == 0)
  val invZeroSlabFloorBurstInflation = (slabFloorBurstInflation == 0)
  val invZeroHardcodedGibViolations = (hardcodedGibViolations == 0)
  val invZeroBurstMonotonicityDrift = (burstMonotonicityDrift == 0)
  val invZeroAntiSpoofSpineBreach = (antiSpoofSpineBreach == 0)

  val invAll = all {
    invZeroLedgerOverchargeFullFile,
    invZeroWindowServerFloorBreach,
    invZeroSlabFloorBurstInflation,
    invZeroHardcodedGibViolations,
    invZeroBurstMonotonicityDrift,
    invZeroAntiSpoofSpineBreach,
  }

  run runElasticSparseMoeAdmissionLifecycle =
    init
      .then(init)
      .then(stepComputeProportionalElasticTier)
      .then(stepVerifyAntiSpoofSpineFloor)
      .then(stepReserveTruthfulElasticWorkingSet)
      .then(stepBindPreWiredSlabWithinElasticFloor)
}
