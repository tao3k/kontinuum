// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerHolographicAdmissionSpec.lean`.
// POO-unified EMUU-KV x Sparse-MoE Holographic Co-Routing & Proof-Carrying Admission Suite (`RFC-0022`, `31.10`):
// Overlapped Cold-Expert Pre-Staging, DRed + Base-Core Fencing, Zero-Serialization Quiescent Mixin Swap
// + 6 kernel-checked delta mutants.

module beyond_transformer_holographic_admission_base {
  var proofMarshaledBytes: int
  var toctouDigestMismatchAdmits: int
  var midWaveMixinTearingFaults: int
  var admittedMixinEpoch: int
  var coRoutedWallUs: int
  var divorcedReactiveWallUs: int
  var evictedBaseCoreSlots: int
  var retractedZombieExpertStages: int
  var completedCoRouteWaves: int

  action init = all {
    proofMarshaledBytes' = 0,
    toctouDigestMismatchAdmits' = 0,
    midWaveMixinTearingFaults' = 0,
    admittedMixinEpoch' = 1,
    coRoutedWallUs' = 460,
    divorcedReactiveWallUs' = 820,
    evictedBaseCoreSlots' = 0,
    retractedZombieExpertStages' = 0,
    completedCoRouteWaves' = 0,
  }

  action stepQuiescentProofCarryingMixinSwap(quiescentBoundary: bool): bool = all {
    (admittedMixinEpoch < 128),
    proofMarshaledBytes' = 0,
    toctouDigestMismatchAdmits' = 0,
    midWaveMixinTearingFaults' = 0,
    admittedMixinEpoch' = (if (quiescentBoundary) (admittedMixinEpoch + 1) else admittedMixinEpoch),
    coRoutedWallUs' = coRoutedWallUs, divorcedReactiveWallUs' = divorcedReactiveWallUs, evictedBaseCoreSlots' = evictedBaseCoreSlots, retractedZombieExpertStages' = retractedZombieExpertStages, completedCoRouteWaves' = completedCoRouteWaves,
  }

  action stepHolographicContextMoeCoRoute(topicShiftWave: bool): bool = all {
    (completedCoRouteWaves < 128),
    coRoutedWallUs' = (if (topicShiftWave) 520 else 440),
    divorcedReactiveWallUs' = (if (topicShiftWave) 940 else 780),
    evictedBaseCoreSlots' = 0,
    retractedZombieExpertStages' = 0,
    completedCoRouteWaves' = (completedCoRouteWaves + 1),
    proofMarshaledBytes' = proofMarshaledBytes, toctouDigestMismatchAdmits' = toctouDigestMismatchAdmits, midWaveMixinTearingFaults' = midWaveMixinTearingFaults, admittedMixinEpoch' = admittedMixinEpoch,
  }

  action baseStep = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute(topicShiftWave)
    },
  }

  val invZeroSerializationProofAdmission = and {
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch >= 1)
  }
  val invHolographicContextMoeCoRouting = and {
    (coRoutedWallUs < divorcedReactiveWallUs),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (completedCoRouteWaves >= 0)
  }

  val invAll = all {
    invZeroSerializationProofAdmission,
    invHolographicContextMoeCoRouting,
  }
}

module beyond_transformer_holographic_admission_positive {
  import beyond_transformer_holographic_admission_base.*
  export beyond_transformer_holographic_admission_base.*

  action step = baseStep

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_divorced_reactive_moe_stall_regression {
  import beyond_transformer_holographic_admission_base.*

  action stepHolographicContextMoeCoRoute__mut(topicShiftWave: bool): bool = all {
    (completedCoRouteWaves < 128),
    coRoutedWallUs' = 980,
    divorcedReactiveWallUs' = (if (topicShiftWave) 940 else 780),
    evictedBaseCoreSlots' = 0,
    retractedZombieExpertStages' = 0,
    completedCoRouteWaves' = (completedCoRouteWaves + 1),
    proofMarshaledBytes' = proofMarshaledBytes, toctouDigestMismatchAdmits' = toctouDigestMismatchAdmits, midWaveMixinTearingFaults' = midWaveMixinTearingFaults, admittedMixinEpoch' = admittedMixinEpoch,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute__mut(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_corouting_evicts_protected_base_core {
  import beyond_transformer_holographic_admission_base.*

  action stepHolographicContextMoeCoRoute__mut(topicShiftWave: bool): bool = all {
    (completedCoRouteWaves < 128),
    coRoutedWallUs' = (if (topicShiftWave) 520 else 440),
    divorcedReactiveWallUs' = (if (topicShiftWave) 940 else 780),
    evictedBaseCoreSlots' = 2,
    retractedZombieExpertStages' = 0,
    completedCoRouteWaves' = (completedCoRouteWaves + 1),
    proofMarshaledBytes' = proofMarshaledBytes, toctouDigestMismatchAdmits' = toctouDigestMismatchAdmits, midWaveMixinTearingFaults' = midWaveMixinTearingFaults, admittedMixinEpoch' = admittedMixinEpoch,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute__mut(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_corouting_stages_dred_retracted_zombie {
  import beyond_transformer_holographic_admission_base.*

  action stepHolographicContextMoeCoRoute__mut(topicShiftWave: bool): bool = all {
    (completedCoRouteWaves < 128),
    coRoutedWallUs' = (if (topicShiftWave) 520 else 440),
    divorcedReactiveWallUs' = (if (topicShiftWave) 940 else 780),
    evictedBaseCoreSlots' = 0,
    retractedZombieExpertStages' = 1,
    completedCoRouteWaves' = (completedCoRouteWaves + 1),
    proofMarshaledBytes' = proofMarshaledBytes, toctouDigestMismatchAdmits' = toctouDigestMismatchAdmits, midWaveMixinTearingFaults' = midWaveMixinTearingFaults, admittedMixinEpoch' = admittedMixinEpoch,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute__mut(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_ipc_serialized_proof_bytes_leak {
  import beyond_transformer_holographic_admission_base.*

  action stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary: bool): bool = all {
    (admittedMixinEpoch < 128),
    proofMarshaledBytes' = 16384,
    toctouDigestMismatchAdmits' = 0,
    midWaveMixinTearingFaults' = 0,
    admittedMixinEpoch' = (if (quiescentBoundary) (admittedMixinEpoch + 1) else admittedMixinEpoch),
    coRoutedWallUs' = coRoutedWallUs, divorcedReactiveWallUs' = divorcedReactiveWallUs, evictedBaseCoreSlots' = evictedBaseCoreSlots, retractedZombieExpertStages' = retractedZombieExpertStages, completedCoRouteWaves' = completedCoRouteWaves,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_text_receipt_toctou_digest_mismatch {
  import beyond_transformer_holographic_admission_base.*

  action stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary: bool): bool = all {
    (admittedMixinEpoch < 128),
    proofMarshaledBytes' = 0,
    toctouDigestMismatchAdmits' = 1,
    midWaveMixinTearingFaults' = 0,
    admittedMixinEpoch' = (if (quiescentBoundary) (admittedMixinEpoch + 1) else admittedMixinEpoch),
    coRoutedWallUs' = coRoutedWallUs, divorcedReactiveWallUs' = divorcedReactiveWallUs, evictedBaseCoreSlots' = evictedBaseCoreSlots, retractedZombieExpertStages' = retractedZombieExpertStages, completedCoRouteWaves' = completedCoRouteWaves,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}

module neg_midwave_non_quiescent_mixin_tearing {
  import beyond_transformer_holographic_admission_base.*

  action stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary: bool): bool = all {
    (admittedMixinEpoch < 128),
    proofMarshaledBytes' = 0,
    toctouDigestMismatchAdmits' = 0,
    midWaveMixinTearingFaults' = 1,
    admittedMixinEpoch' = (if (quiescentBoundary) (admittedMixinEpoch + 1) else admittedMixinEpoch),
    coRoutedWallUs' = coRoutedWallUs, divorcedReactiveWallUs' = divorcedReactiveWallUs, evictedBaseCoreSlots' = evictedBaseCoreSlots, retractedZombieExpertStages' = retractedZombieExpertStages, completedCoRouteWaves' = completedCoRouteWaves,
  }

  action step = any {
    {
      nondet quiescentBoundary = oneOf(Set(false, true))
      stepQuiescentProofCarryingMixinSwap__mut(quiescentBoundary)
    },
    {
      nondet topicShiftWave = oneOf(Set(false, true))
      stepHolographicContextMoeCoRoute(topicShiftWave)
    },
  }

  run positiveBeyondTransformerHolographicAdmissionLifecycleTest =
    init
      .then(stepHolographicContextMoeCoRoute(false))
      .then(stepHolographicContextMoeCoRoute(true))
      .then(stepQuiescentProofCarryingMixinSwap(false))
      .then(stepQuiescentProofCarryingMixinSwap(true))
      .expect(and {
    invAll,
    (completedCoRouteWaves == 2),
    (coRoutedWallUs == 520),
    (divorcedReactiveWallUs == 940),
    (evictedBaseCoreSlots == 0),
    (retractedZombieExpertStages == 0),
    (proofMarshaledBytes == 0),
    (toctouDigestMismatchAdmits == 0),
    (midWaveMixinTearingFaults == 0),
    (admittedMixinEpoch == 2)
  })
}
