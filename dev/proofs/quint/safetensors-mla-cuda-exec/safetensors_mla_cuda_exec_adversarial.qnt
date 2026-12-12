// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #32 (ADR-0024):
// 1 positive control + 6 negative-control mutants proving every invariant catches its fault.

module safetensors_mla_cuda_exec_adversarial {
  import safetensors_mla_cuda_exec.* from "./safetensors_mla_cuda_exec"

  // Mutant A: out-of-order await retires slot1 before slot0, breaking FIFO epoch conservation
  action mutantAOutOfOrderAwait: bool = all {
    slot0Inflight,
    slot1Inflight,
    slot1Inflight' = false,
    slot1Epoch' = 0,
    retiredEpoch' = slot1Epoch,
    planRefcount' = planRefcount - 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    submittedEpoch' = submittedEpoch,
    slot0Inflight' = slot0Inflight,
    slot0Epoch' = slot0Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
    planDestroyed' = planDestroyed,
  }

  // Mutant B: destroy active execution plan while tickets are still in-flight
  action mutantBDestroyPlanWhileInflight: bool = all {
    loaded,
    inflightCount(slot0Inflight, slot1Inflight) > 0,
    planDestroyed' = true,
    planRefcount' = 0,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = slot0Inflight,
    slot1Inflight' = slot1Inflight,
    slot0Epoch' = slot0Epoch,
    slot1Epoch' = slot1Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
  }

  // Mutant C: overlapping slot1 submit clobbers shared last_logits before slot0 awaits
  action mutantCClobberSlotLogits: bool = all {
    slot0Inflight,
    slot1Inflight,
    slotLogitsClobbered' = slotLogitsClobbered + 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = slot0Inflight,
    slot1Inflight' = slot1Inflight,
    slot0Epoch' = slot0Epoch,
    slot1Epoch' = slot1Epoch,
    planRefcount' = planRefcount,
    planDestroyed' = planDestroyed,
  }

  // Mutant D: Safetensors per-expert stacking diverges from GGUF canonical weights
  action mutantDSafetensorsGgufDivergence: bool = all {
    loaded,
    parityMismatch' = 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = slot0Inflight,
    slot1Inflight' = slot1Inflight,
    slot0Epoch' = slot0Epoch,
    slot1Epoch' = slot1Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
    planRefcount' = planRefcount,
    planDestroyed' = planDestroyed,
  }

  // Mutant E: load model with uncertified KV dtype outside {F32, F16, Q8_0}
  action mutantEUncertifiedKvDtype: bool = all {
    not(loaded),
    loaded' = true,
    weightDtype' = 7,
    kvDtype' = 99,
    attnAxis' = 2,
    ffnAxis' = 2,
    parityMismatch' = 0,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = false,
    slot1Inflight' = false,
    slot0Epoch' = 0,
    slot1Epoch' = 0,
    slotLogitsClobbered' = 0,
    planRefcount' = 1,
    planDestroyed' = false,
  }

  // Mutant F: leak plan refcount on ticket submit (omits retain)
  action mutantFPlanRefcountLeak: bool = all {
    loaded,
    not(slot0Inflight),
    slot0Inflight' = true,
    slot0Epoch' = submittedEpoch + 1,
    submittedEpoch' = submittedEpoch + 1,
    planRefcount' = planRefcount,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    retiredEpoch' = retiredEpoch,
    slot1Inflight' = slot1Inflight,
    slot1Epoch' = slot1Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
    planDestroyed' = planDestroyed,
  }

  run positiveControlDualSlotLifecycleTest =
    init
      .then(loadSafetensorsAndCompilePlan(7, 6, 2, 2))
      .then(submitTicketSlot0)
      .then(submitTicketSlot1)
      .then(awaitTicketSlot0Fifo)
      .then(awaitTicketSlot1Fifo)
      .then(destroyEngine)
      .expect(invAll)

  run mutantAOutOfOrderAwaitCaughtTest =
    init
      .then(loadSafetensorsAndCompilePlan(7, 6, 2, 2))
      .then(submitTicketSlot0)
      .then(submitTicketSlot1)
      .then(mutantAOutOfOrderAwait)
      .expect(not(invFifoEpochConservation))

  run mutantBDestroyPlanWhileInflightCaughtTest =
    init
      .then(loadSafetensorsAndCompilePlan(3, 6, 0, 2))
      .then(submitTicketSlot0)
      .then(mutantBDestroyPlanWhileInflight)
      .expect(not(invNoPlanUseAfterDestroy))

  run mutantCClobberSlotLogitsCaughtTest =
    init
      .then(loadSafetensorsAndCompilePlan(7, 6, 2, 2))
      .then(submitTicketSlot0)
      .then(submitTicketSlot1)
      .then(mutantCClobberSlotLogits)
      .expect(not(invSlotLogitsIsolated))

  run mutantDSafetensorsGgufDivergenceCaughtTest =
    init
      .then(loadSafetensorsAndCompilePlan(8, 1, 2, 1))
      .then(mutantDSafetensorsGgufDivergence)
      .expect(not(invSafetensorsGgufWeightParity))

  run mutantEUncertifiedKvDtypeCaughtTest =
    init
      .then(mutantEUncertifiedKvDtype)
      .expect(not(invOrthogonalAxisSound))

  run mutantFPlanRefcountLeakCaughtTest =
    init
      .then(loadSafetensorsAndCompilePlan(4, 6, 1, 2))
      .then(mutantFPlanRefcountLeak)
      .expect(not(invNoPlanUseAfterDestroy))
}
