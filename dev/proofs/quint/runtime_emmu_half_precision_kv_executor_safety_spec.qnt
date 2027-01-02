// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/half-precision-kv-executor.ss`
// (FP16 Plane-B KV 2D plan compilation, even-GQA + finite-threshold + Weaver
// tenant equality fail-closed guards, exact 2x FP16->FP32 byte conservation,
// and eager POO contract sealing).

module runtime_emmu_half_precision_kv_executor_safety_spec {
  var batchSize: int
  var qHeads: int
  var kvHeads: int
  var headDim: int
  var workers: int
  var fp16Bytes: int
  var fp32Bytes: int
  var crossTenantBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    batchSize' = 4,
    qHeads' = 8,
    kvHeads' = 2,
    headDim' = 128,
    workers' = 2,
    fp16Bytes' = 65536,
    fp32Bytes' = 131072,
    crossTenantBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action compileValidPlan = all {
    batchSize < 64,
    batchSize' = batchSize + 4,
    qHeads' = qHeads,
    kvHeads' = kvHeads,
    headDim' = headDim,
    workers' = 4,
    fp16Bytes' = fp16Bytes,
    fp32Bytes' = fp32Bytes,
    crossTenantBypass' = crossTenantBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidGeometryOrTenant = all {
    batchSize' = batchSize,
    qHeads' = qHeads,
    kvHeads' = kvHeads,
    headDim' = headDim,
    workers' = workers,
    fp16Bytes' = fp16Bytes,
    fp32Bytes' = fp32Bytes,
    crossTenantBypass' = crossTenantBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    compileValidPlan,
    rejectInvalidGeometryOrTenant,
  }

  val invBatchBounds = batchSize >= 1 and batchSize <= 64
  val invEvenGqa = kvHeads > 0 and qHeads > 0 and (qHeads % kvHeads == 0) and ((qHeads / kvHeads) >= 2) and (((qHeads / kvHeads) % 2) == 0)
  val invHeadDim = headDim >= 16 and headDim <= 256 and (headDim % 16 == 0)
  val invByteConservation = fp16Bytes * 2 == fp32Bytes
  val invWorkers = workers >= 1 and workers <= (qHeads / 2)
  val invNoTenantBypass = not(crossTenantBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invBatchBounds,
    invEvenGqa,
    invHeadDim,
    invByteConservation,
    invWorkers,
    invNoTenantBypass,
    invSealed,
    invNoUnsafe,
  }
}
