// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicResidencyCoRoutingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_holographic_residency_corouting_base {
  var certAlphaQ16: int
  var resMassFloorQ16: int
  var topK: int
  var kMin: int
  var batchSize: int
  var isPrefill: int
  var origMass: int
  var survMass: int
  var keptCount: int
  var droppedCold: int
  var droppedResident: int
  var zeroWeightMaterialized: int
  var renormApplied: int
  var capPerLayer: int
  var activeWaveExperts: int
  var zeroWeightErr: int
  var exactCertDropErr: int
  var prefillPruneErr: int
  var residentDropErr: int
  var massFloorErr: int
  var kMinBreachErr: int
  var missingRenormErr: int
  var spineRowExactErr: int

  action init = all {
    certAlphaQ16' = 0,
    resMassFloorQ16' = 65536,
    topK' = 8,
    kMin' = 4,
    batchSize' = 1,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = 8,
    droppedCold' = 0,
    droppedResident' = 0,
    zeroWeightMaterialized' = 0,
    renormApplied' = 0,
    capPerLayer' = 28,
    activeWaveExperts' = 0,
    zeroWeightErr' = 0,
    exactCertDropErr' = 0,
    prefillPruneErr' = 0,
    residentDropErr' = 0,
    massFloorErr' = 0,
    kMinBreachErr' = 0,
    missingRenormErr' = 0,
    spineRowExactErr' = 0,
  }

  action morphToZeroUlpExact: bool = all {
    (zeroWeightMaterialized == 0),
    certAlphaQ16' = 0,
    resMassFloorQ16' = 65536,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = topK,
    droppedCold' = 0,
    renormApplied' = 0,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, capPerLayer' = capPerLayer,
    activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action morphToArgmaxCert: bool = all {
    (zeroWeightMaterialized == 0),
    certAlphaQ16' = 34499,
    resMassFloorQ16' = 52431,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = topK,
    droppedCold' = 0,
    renormApplied' = 0,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, capPerLayer' = capPerLayer,
    activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action morphToBoundedKlCert: bool = all {
    (zeroWeightMaterialized == 0),
    certAlphaQ16' = 16076,
    resMassFloorQ16' = 45430,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = topK,
    droppedCold' = 0,
    renormApplied' = 0,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, capPerLayer' = capPerLayer,
    activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action runExactPrefillWave: bool = all {
    (topK <= capPerLayer),
    batchSize' = 81,
    isPrefill' = 1,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = topK,
    droppedCold' = 0,
    droppedResident' = 0,
    zeroWeightMaterialized' = 0,
    renormApplied' = 0,
    activeWaveExperts' = capPerLayer,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, capPerLayer' = capPerLayer, zeroWeightErr' = zeroWeightErr,
    exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr, kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr,
    spineRowExactErr' = spineRowExactErr,
  }

  action runCoRoutedDecodeB1: bool = all {
    (resMassFloorQ16 < 65536),
    (topK <= capPerLayer),
    batchSize' = 1,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 850,
    keptCount' = 6,
    droppedCold' = 2,
    renormApplied' = 1,
    activeWaveExperts' = 6,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized,
    capPerLayer' = capPerLayer, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action runCoRoutedSpecBatchB4: bool = all {
    (resMassFloorQ16 < 65536),
    (capPerLayer >= 22),
    batchSize' = 4,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 850,
    keptCount' = 6,
    droppedCold' = 2,
    renormApplied' = 1,
    activeWaveExperts' = 20,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized,
    capPerLayer' = capPerLayer, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action failClosedHighEntropyWave: bool = all {
    (zeroWeightMaterialized == 0),
    certAlphaQ16' = 0,
    resMassFloorQ16' = 65536,
    batchSize' = 1,
    isPrefill' = 0,
    origMass' = 1000,
    survMass' = 1000,
    keptCount' = topK,
    droppedCold' = 0,
    renormApplied' = 0,
    activeWaveExperts' = topK,
    topK' = topK, kMin' = kMin, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, capPerLayer' = capPerLayer, zeroWeightErr' = zeroWeightErr,
    exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr, kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr,
    spineRowExactErr' = spineRowExactErr,
  }

  action baseStep = any {
    morphToZeroUlpExact,
    morphToArgmaxCert,
    morphToBoundedKlCert,
    runExactPrefillWave,
    runCoRoutedDecodeB1,
    runCoRoutedSpecBatchB4,
    failClosedHighEntropyWave,
  }

  val hrCoRoutingMassFloorAndSanctityInv = and {
    (resMassFloorQ16 >= 39322),
    (resMassFloorQ16 <= 65536),
    ((certAlphaQ16 == 0) implies (resMassFloorQ16 == 65536)),
    (kMin >= 1),
    (kMin <= topK),
    (keptCount >= kMin),
    (keptCount <= topK),
    (droppedResident == 0),
    (zeroWeightMaterialized == 0),
    ((isPrefill == 1) implies (droppedCold == 0)),
    ((resMassFloorQ16 == 65536) implies (droppedCold == 0)),
    ((survMass * 65536) >= (origMass * resMassFloorQ16)),
    ((droppedCold > 0) implies (renormApplied == 1)),
    (activeWaveExperts <= capPerLayer)
  }
  val zeroHrCoRoutingFaultsInv = and {
    (zeroWeightErr == 0),
    (exactCertDropErr == 0),
    (prefillPruneErr == 0),
    (residentDropErr == 0),
    (massFloorErr == 0),
    (kMinBreachErr == 0),
    (missingRenormErr == 0),
    (spineRowExactErr == 0)
  }

  val invAll = all {
    hrCoRoutingMassFloorAndSanctityInv,
    zeroHrCoRoutingFaultsInv,
  }
}

module ics_holographic_residency_corouting_spec {
  import ics_holographic_residency_corouting_base.*
  export ics_holographic_residency_corouting_base.*

  action step = baseStep

  run happyPathHolographicResidencyCoRoutingRun =
    init
      .then(runExactPrefillWave)
      .then(morphToArgmaxCert)
      .then(runCoRoutedDecodeB1)
      .then(runCoRoutedSpecBatchB4)
      .then(morphToBoundedKlCert)
      .then(runCoRoutedDecodeB1)
      .then(failClosedHighEntropyWave)
      .expect(and {
    (certAlphaQ16 == 0),
    (resMassFloorQ16 == 65536),
    (droppedCold == 0),
    (droppedResident == 0),
    (zeroWeightMaterialized == 0),
    (activeWaveExperts <= capPerLayer),
    (zeroWeightErr == 0),
    (exactCertDropErr == 0),
    (prefillPruneErr == 0),
    (residentDropErr == 0),
    (massFloorErr == 0),
    (kMinBreachErr == 0),
    (missingRenormErr == 0),
    (spineRowExactErr == 0)
  })
}

module neg1_zero_weight_expert_materialized {
  import ics_holographic_residency_corouting_base.*

  action bugMaterializeZeroWeightSlot: bool = all {
    true,
    zeroWeightMaterialized' = 1,
    zeroWeightErr' = 1,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill,
    origMass' = origMass, survMass' = survMass, keptCount' = keptCount, droppedCold' = droppedCold, droppedResident' = droppedResident, renormApplied' = renormApplied,
    capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugMaterializeZeroWeightSlot,
  }
}

module neg2_exact_cert_drops_positive_expert {
  import ics_holographic_residency_corouting_base.*

  action bugDropUnderExactCert: bool = all {
    true,
    certAlphaQ16' = 0,
    resMassFloorQ16' = 65536,
    droppedCold' = 1,
    exactCertDropErr' = 1,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill, origMass' = origMass, survMass' = survMass,
    keptCount' = keptCount, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied, capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts,
    zeroWeightErr' = zeroWeightErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr, kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr,
    spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugDropUnderExactCert,
  }
}

module neg3_prefill_wave_prunes_cold_experts {
  import ics_holographic_residency_corouting_base.*

  action bugPrunePrefillWave: bool = all {
    true,
    batchSize' = 81,
    isPrefill' = 1,
    droppedCold' = 2,
    prefillPruneErr' = 1,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, origMass' = origMass, survMass' = survMass,
    keptCount' = keptCount, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied, capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts,
    zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr, kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr,
    spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugPrunePrefillWave,
  }
}

module neg4_resident_hot_core_hit_dropped {
  import ics_holographic_residency_corouting_base.*

  action bugDropResidentHit: bool = all {
    true,
    droppedResident' = 1,
    residentDropErr' = 1,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill,
    origMass' = origMass, survMass' = survMass, keptCount' = keptCount, droppedCold' = droppedCold, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied,
    capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugDropResidentHit,
  }
}

module neg5_surviving_mass_below_cert_floor {
  import ics_holographic_residency_corouting_base.*

  action bugStopBelowMassFloor: bool = all {
    true,
    certAlphaQ16' = 34499,
    resMassFloorQ16' = 52431,
    origMass' = 1000,
    survMass' = 700,
    massFloorErr' = 1,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill, keptCount' = keptCount, droppedCold' = droppedCold,
    droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied, capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr,
    exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugStopBelowMassFloor,
  }
}

module neg6_kept_experts_below_kmin_floor {
  import ics_holographic_residency_corouting_base.*

  action bugDropBelowKMin: bool = all {
    true,
    keptCount' = 3,
    droppedCold' = 5,
    kMinBreachErr' = 1,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill,
    origMass' = origMass, survMass' = survMass, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied, capPerLayer' = capPerLayer,
    activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    missingRenormErr' = missingRenormErr, spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugDropBelowKMin,
  }
}

module neg7_missing_mass_conservation_renorm {
  import ics_holographic_residency_corouting_base.*

  action bugSkipRenormalization: bool = all {
    true,
    certAlphaQ16' = 34499,
    resMassFloorQ16' = 52431,
    origMass' = 1000,
    survMass' = 850,
    droppedCold' = 2,
    renormApplied' = 0,
    missingRenormErr' = 1,
    topK' = topK, kMin' = kMin, batchSize' = batchSize, isPrefill' = isPrefill, keptCount' = keptCount, droppedResident' = droppedResident,
    zeroWeightMaterialized' = zeroWeightMaterialized, capPerLayer' = capPerLayer, activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr,
    residentDropErr' = residentDropErr, massFloorErr' = massFloorErr, kMinBreachErr' = kMinBreachErr, spineRowExactErr' = spineRowExactErr,
  }

  action step = any {
    baseStep,
    bugSkipRenormalization,
  }
}

module neg8_spec_batch_prunes_spine_row {
  import ics_holographic_residency_corouting_base.*

  action bugPruneSpecSpineRow: bool = all {
    true,
    batchSize' = 4,
    droppedCold' = 2,
    spineRowExactErr' = 1,
    certAlphaQ16' = certAlphaQ16, resMassFloorQ16' = resMassFloorQ16, topK' = topK, kMin' = kMin, isPrefill' = isPrefill, origMass' = origMass,
    survMass' = survMass, keptCount' = keptCount, droppedResident' = droppedResident, zeroWeightMaterialized' = zeroWeightMaterialized, renormApplied' = renormApplied, capPerLayer' = capPerLayer,
    activeWaveExperts' = activeWaveExperts, zeroWeightErr' = zeroWeightErr, exactCertDropErr' = exactCertDropErr, prefillPruneErr' = prefillPruneErr, residentDropErr' = residentDropErr, massFloorErr' = massFloorErr,
    kMinBreachErr' = kMinBreachErr, missingRenormErr' = missingRenormErr,
  }

  action step = any {
    baseStep,
    bugPruneSpecSpineRow,
  }
}
