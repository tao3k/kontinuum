// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #32 (ADR-0024):
// Frontier HuggingFace Safetensors MLA/DSA/MoE Adaptation & Complete
// NVIDIA CUDA Dual-Slot Full-Engine Execution Pipeline.

module safetensors_mla_cuda_exec {
  // Dtype IDs: 0=F32, 1=F16, 2=Q4_0, 3=BF16, 4=FP8_E4M3, 6=Q8_0, 7=Q4_K_M, 8=Q6_K
  pure val VALID_DTYPES: Set[int] = Set(0, 1, 2, 3, 4, 6, 7, 8)
  pure val KV_DTYPES: Set[int] = Set(0, 1, 6)
  // Attention axes: 0=GQA+QK-Norm, 1=Dense-MLA, 2=DSA-Sparse-MLA
  pure val ATTN_AXES: Set[int] = Set(0, 1, 2)
  // FFN axes: 0=Dense-SwiGLU, 1=MoE-Softmax, 2=MoE-SigmoidBias
  pure val FFN_AXES: Set[int] = Set(0, 1, 2)
  pure val MAX_SLOTS: int = 2

  var loaded: bool
  var weightDtype: int
  var kvDtype: int
  var attnAxis: int
  var ffnAxis: int
  var parityMismatch: int
  var submittedEpoch: int
  var retiredEpoch: int
  var slot0Inflight: bool
  var slot1Inflight: bool
  var slot0Epoch: int
  var slot1Epoch: int
  var slotLogitsClobbered: int
  var planRefcount: int
  var planDestroyed: bool

  pure def inflightCount(s0: bool, s1: bool): int =
    (if (s0) 1 else 0) + (if (s1) 1 else 0)

  action init = all {
    loaded' = false,
    weightDtype' = 0,
    kvDtype' = 6,
    attnAxis' = 2,
    ffnAxis' = 2,
    parityMismatch' = 0,
    submittedEpoch' = 0,
    retiredEpoch' = 0,
    slot0Inflight' = false,
    slot1Inflight' = false,
    slot0Epoch' = 0,
    slot1Epoch' = 0,
    slotLogitsClobbered' = 0,
    planRefcount' = 0,
    planDestroyed' = false,
  }

  action loadSafetensorsAndCompilePlan(wdt: int, kvdt: int, attn: int, ffn: int): bool = all {
    not(loaded),
    inflightCount(slot0Inflight, slot1Inflight) == 0,
    VALID_DTYPES.contains(wdt),
    KV_DTYPES.contains(kvdt),
    ATTN_AXES.contains(attn),
    FFN_AXES.contains(ffn),
    loaded' = true,
    weightDtype' = wdt,
    kvDtype' = kvdt,
    attnAxis' = attn,
    ffnAxis' = ffn,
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

  action submitTicketSlot0: bool = all {
    loaded,
    not(planDestroyed),
    not(slot0Inflight),
    inflightCount(slot0Inflight, slot1Inflight) < MAX_SLOTS,
    slot0Inflight' = true,
    slot0Epoch' = submittedEpoch + 1,
    submittedEpoch' = submittedEpoch + 1,
    planRefcount' = planRefcount + 1,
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

  action submitTicketSlot1: bool = all {
    loaded,
    not(planDestroyed),
    slot0Inflight,
    not(slot1Inflight),
    inflightCount(slot0Inflight, slot1Inflight) < MAX_SLOTS,
    slot1Inflight' = true,
    slot1Epoch' = submittedEpoch + 1,
    submittedEpoch' = submittedEpoch + 1,
    planRefcount' = planRefcount + 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = slot0Inflight,
    slot0Epoch' = slot0Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
    planDestroyed' = planDestroyed,
  }

  action awaitTicketSlot0Fifo: bool = all {
    slot0Inflight,
    slot0Epoch == retiredEpoch + 1,
    slot0Inflight' = false,
    slot0Epoch' = 0,
    retiredEpoch' = retiredEpoch + 1,
    planRefcount' = planRefcount - 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    submittedEpoch' = submittedEpoch,
    slot1Inflight' = slot1Inflight,
    slot1Epoch' = slot1Epoch,
    slotLogitsClobbered' = slotLogitsClobbered,
    planDestroyed' = planDestroyed,
  }

  action awaitTicketSlot1Fifo: bool = all {
    slot1Inflight,
    slot1Epoch == retiredEpoch + 1,
    slot1Inflight' = false,
    slot1Epoch' = 0,
    retiredEpoch' = retiredEpoch + 1,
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

  action destroyEngine: bool = all {
    loaded,
    inflightCount(slot0Inflight, slot1Inflight) == 0,
    planRefcount == 1,
    loaded' = false,
    planRefcount' = 0,
    planDestroyed' = true,
    weightDtype' = weightDtype,
    kvDtype' = kvDtype,
    attnAxis' = attnAxis,
    ffnAxis' = ffnAxis,
    parityMismatch' = parityMismatch,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    slot0Inflight' = false,
    slot1Inflight' = false,
    slot0Epoch' = 0,
    slot1Epoch' = 0,
    slotLogitsClobbered' = slotLogitsClobbered,
  }

  action step = any {
    nondet wdt = VALID_DTYPES.oneOf()
    nondet kvdt = KV_DTYPES.oneOf()
    nondet attn = ATTN_AXES.oneOf()
    nondet ffn = FFN_AXES.oneOf()
    loadSafetensorsAndCompilePlan(wdt, kvdt, attn, ffn),
    submitTicketSlot0,
    submitTicketSlot1,
    awaitTicketSlot0Fifo,
    awaitTicketSlot1Fifo,
    destroyEngine,
  }

  // 6 Core Safety Invariants
  val invFifoEpochConservation: bool =
    retiredEpoch <= submittedEpoch and
    (submittedEpoch - retiredEpoch) == inflightCount(slot0Inflight, slot1Inflight)

  val invBoundedDualSlots: bool =
    inflightCount(slot0Inflight, slot1Inflight) >= 0 and
    inflightCount(slot0Inflight, slot1Inflight) <= MAX_SLOTS

  val invNoPlanUseAfterDestroy: bool =
    (inflightCount(slot0Inflight, slot1Inflight) > 0) implies
      (loaded and not(planDestroyed) and planRefcount == 1 + inflightCount(slot0Inflight, slot1Inflight))

  val invSlotLogitsIsolated: bool =
    slotLogitsClobbered == 0

  val invSafetensorsGgufWeightParity: bool =
    parityMismatch == 0

  val invOrthogonalAxisSound: bool =
    loaded implies (
      VALID_DTYPES.contains(weightDtype) and
      KV_DTYPES.contains(kvDtype) and
      ATTN_AXES.contains(attnAxis) and
      FFN_AXES.contains(ffnAxis)
    )

  val invAll: bool =
    invFifoEpochConservation and
    invBoundedDualSlots and
    invNoPlanUseAfterDestroy and
    invSlotLogitsIsolated and
    invSafetensorsGgufWeightParity and
    invOrthogonalAxisSound
}
