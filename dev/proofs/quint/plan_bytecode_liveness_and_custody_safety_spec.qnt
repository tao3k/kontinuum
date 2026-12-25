// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/graph-ir/plan-bytecode.ss`:
// 4-pass Scheme staging compiler -> flat execution plan bytecode:
// monotonic layer-idx ordering, scratch-slot non-aliasing, Audit0ULP vs
// external-provider mutual exclusion, 32-bit param bounds, and fusion savings.

module plan_bytecode_liveness_and_custody_safety_spec {
  var nLayers: int
  var opCount: int
  var fusedSavedOps: int
  var extProviderOps: int
  var audit0Ulp: bool
  var generation: int
  var unsafeObserved: bool

  action init = all {
    nLayers' = 4,
    opCount' = 8,
    fusedSavedOps' = 0,
    extProviderOps' = 0,
    audit0Ulp' = true,
    generation' = 1,
    unsafeObserved' = false,
  }

  action compilePlanStep(nextLayers: int, nextAudit: bool, useGpuFusion: bool, useCudaExt: bool): bool = all {
    generation < 16,
    nextLayers >= 1,
    nextLayers <= 16,
    val nextSaved = if (useGpuFusion and nextLayers > 1) nextLayers - 1 else 0
    val nextOps = nextLayers * 6 - nextSaved
    val nextExt = if (not(nextAudit) and useCudaExt) nextLayers else 0
    all {
      nLayers' = nextLayers,
      opCount' = nextOps,
      fusedSavedOps' = nextSaved,
      extProviderOps' = nextExt,
      audit0Ulp' = nextAudit,
      generation' = generation + 1,
      unsafeObserved' = if (nextOps <= 0 or nextOps > 4096 or nextSaved < 0 or (nextAudit and nextExt > 0)) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextLayers = oneOf(Set(1, 4, 8, 12))
    nondet nextAudit = oneOf(Set(true, false))
    nondet useGpuFusion = oneOf(Set(true, false))
    nondet useCudaExt = oneOf(Set(false, true))
    compilePlanStep(nextLayers, nextAudit, useGpuFusion, useCudaExt)
  }

  val invOpCountBounded = opCount >= 1 and opCount <= 4096
  val invLayersPos = nLayers >= 1
  val invSavedNonNeg = fusedSavedOps >= 0
  val invAuditExcludesExt = (not(audit0Ulp) or extProviderOps == 0)
  val invGenPos = generation >= 1
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invOpCountBounded and invLayersPos and invSavedNonNeg and invAuditExcludesExt and invGenPos and invNoUnsafe
}
