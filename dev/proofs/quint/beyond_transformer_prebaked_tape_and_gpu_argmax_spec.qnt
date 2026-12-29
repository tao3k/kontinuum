// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerPrebakedTapeAndGpuArgmaxSpec.lean`.
// POO-unified Pre-Baked Patchable 256B Tape, Vector half4 FP16 & GPU Argmax-Top2 (`PTC-1`, `VFP-2`, `GEP-3`) + 6 mutants.

module beyond_transformer_prebaked_tape_and_gpu_argmax_positive {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_rebuild_tape_every_step {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 112,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_skip_reclaim_tape_invalidation {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 1,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_skip_scratch_slot_guard {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 1,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_vector_half4_accum_audit_violation {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 1,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_higher_index_tie_break_drift {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 1,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 0,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}

module neg_compact_epilogue_leaks_on_masked_row {
  var gepStage: int
  var vectorFp16AuditViolations: int
  var tieBreakDriftCount: int
  var maskedOrFirewallEpilogueLeaks: int
  var ptcStage: int
  var steadyWeightLookups: int
  var staleReclaimedTapeHits: int
  var staleSlotHandleHits: int

  action init = all {
    gepStage' = 0,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = 0,
    ptcStage' = 0,
    steadyWeightLookups' = 0,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
  }

  action stepVectorHalf4Fp16AndCompactArgmax: bool = all {
    (gepStage == 0),
    gepStage' = 1,
    vectorFp16AuditViolations' = 0,
    tieBreakDriftCount' = 0,
    maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepEnforceMaskedDenseAndFp64Guards: bool = all {
    (gepStage == 1),
    gepStage' = 2,
    maskedOrFirewallEpilogueLeaks' = 1,
    vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, ptcStage' = ptcStage, steadyWeightLookups' = steadyWeightLookups, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepPrebakedTapeInPlacePatch: bool = all {
    (ptcStage == 0),
    ptcStage' = 1,
    steadyWeightLookups' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, staleReclaimedTapeHits' = staleReclaimedTapeHits, staleSlotHandleHits' = staleSlotHandleHits,
  }

  action stepReclaimAndSlotReallocInvalidation: bool = all {
    (ptcStage == 1),
    ptcStage' = 2,
    staleReclaimedTapeHits' = 0,
    staleSlotHandleHits' = 0,
    gepStage' = gepStage, vectorFp16AuditViolations' = vectorFp16AuditViolations, tieBreakDriftCount' = tieBreakDriftCount, maskedOrFirewallEpilogueLeaks' = maskedOrFirewallEpilogueLeaks, steadyWeightLookups' = steadyWeightLookups,
  }

  action step = any {
    stepVectorHalf4Fp16AndCompactArgmax,
    stepEnforceMaskedDenseAndFp64Guards,
    stepPrebakedTapeInPlacePatch,
    stepReclaimAndSlotReallocInvalidation,
  }

  val invZeroVectorFp16AuditViolations = (vectorFp16AuditViolations == 0)
  val invZeroTieBreakDriftCount = (tieBreakDriftCount == 0)
  val invZeroMaskedOrFirewallEpilogueLeaks = (maskedOrFirewallEpilogueLeaks == 0)
  val invZeroSteadyWeightLookups = (steadyWeightLookups == 0)
  val invZeroStaleReclaimedTapeHits = (staleReclaimedTapeHits == 0)
  val invZeroStaleSlotHandleHits = (staleSlotHandleHits == 0)

  val invAll = all {
    invZeroVectorFp16AuditViolations,
    invZeroTieBreakDriftCount,
    invZeroMaskedOrFirewallEpilogueLeaks,
    invZeroSteadyWeightLookups,
    invZeroStaleReclaimedTapeHits,
    invZeroStaleSlotHandleHits,
  }

  run runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle =
    init
      .then(init)
      .then(stepPrebakedTapeInPlacePatch)
      .then(stepReclaimAndSlotReallocInvalidation)
      .then(stepVectorHalf4Fp16AndCompactArgmax)
      .then(stepEnforceMaskedDenseAndFp64Guards)
}
