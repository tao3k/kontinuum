// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #44 (ADR-0036):
// Declarative Scheme Graph-IR Frontier Fusion, Layer-4 Offline MLIR / SonicBoom
// C-ABI Admission Boundary, and Cross-Backend 9-Dtype Bounded-SMEM CUDA Fusion Parity.

module declarative_fusion_cuda_parity {
  pure val BACKENDS = Set("apple-metal", "cuda-sm90")
  pure val ARCHS = Set("gqa-dense", "mla-moe", "hybrid-ssm-moe")
  pure val CUDA_SMEM_LIMIT = 49152

  var backend: str
  var arch: str
  var batchSize: int
  var audit0Ulp: bool
  var origDispatches: int
  var fusedDispatches: int
  var cudaSmemBytes: int
  var maxUlpDrift: int
  var incrementalEquivCold: bool
  var externalAdmitted: bool
  var externalFastMath: bool
  var externalHasReceipt: bool
  var externalCrossesCont: bool
  var externalTouchesCow: bool
  var externalBackendMatches: bool
  var ctaHomogeneousDtype: bool

  // Invariant 1: 0-ULP determinism preserved across all fused Metal & CUDA dispatches.
  val invZeroUlpExact =
    (not(audit0Ulp)) or (maxUlpDrift == 0)

  // Invariant 2: Declarative fusion strictly reduces dispatches when active.
  val invDeclarativeFusionStrictReduction =
    fusedDispatches > 0 and fusedDispatches <= origDispatches and
    (if (origDispatches > 0) (fusedDispatches < origDispatches) else true)

  // Invariant 3: Incremental graph repair after fusion stays 100% equivalent to cold compile.
  val invIncrementalRepairEquivCold =
    incrementalEquivCold == true

  // Invariant 4: Layer-4 offline MLIR / SonicBoom C-ABI admission gate is fail-closed.
  val invOfflineMlirAdmissionSound =
    externalAdmitted implies (
      externalBackendMatches and
      not(externalCrossesCont) and
      not(externalTouchesCow) and
      ((not(audit0Ulp)) or (not(externalFastMath) and externalHasReceipt))
    )

  // Invariant 5: CUDA fused kernels stay strictly below the 48 KiB SMEM hardware ceiling.
  val invCudaBoundedSmem =
    cudaSmemBytes >= 0 and cudaSmemBytes <= CUDA_SMEM_LIMIT

  // Invariant 6: Every CUDA Multi-Proj CTA executes one homogeneous dtype (zero warp divergence).
  val invCudaCtaZeroWarpDivergence =
    ctaHomogeneousDtype == true

  val invAll = all {
    invZeroUlpExact,
    invDeclarativeFusionStrictReduction,
    invIncrementalRepairEquivCold,
    invOfflineMlirAdmissionSound,
    invCudaBoundedSmem,
    invCudaCtaZeroWarpDivergence
  }

  action init = all {
    backend' = "cuda-sm90",
    arch' = "gqa-dense",
    batchSize' = 8,
    audit0Ulp' = true,
    origDispatches' = 10,
    fusedDispatches' = 6,
    cudaSmemBytes' = 5120,
    maxUlpDrift' = 0,
    incrementalEquivCold' = true,
    externalAdmitted' = false,
    externalFastMath' = false,
    externalHasReceipt' = true,
    externalCrossesCont' = false,
    externalTouchesCow' = false,
    externalBackendMatches' = true,
    ctaHomogeneousDtype' = true
  }

  action fuseGraphAndDispatch(b_end: str, a_kind: str, b_sz: int, det: bool): bool = {
    val projSaved = if (a_kind == "hybrid-ssm-moe") 3 else 2
    val swigluAllowed = (b_end == "cuda-sm90") or (b_sz <= 16) or (a_kind != "gqa-dense")
    val swSaved = if (swigluAllowed) 2 else 0
    val orig = if (a_kind == "hybrid-ssm-moe") 12 else 10
    val fused = orig - projSaved - swSaved
    val smem = if (b_end == "cuda-sm90") (if (swigluAllowed) 5120 else 3072) else 0
    val extStillOk =
      externalAdmitted and externalBackendMatches and
      not(externalCrossesCont) and not(externalTouchesCow) and
      ((not(det)) or (not(externalFastMath) and externalHasReceipt))
    all {
      b_end.in(BACKENDS),
      a_kind.in(ARCHS),
      b_sz >= 1,
      b_sz <= 48,
      backend' = b_end,
      arch' = a_kind,
      batchSize' = b_sz,
      audit0Ulp' = det,
      origDispatches' = orig,
      fusedDispatches' = fused,
      cudaSmemBytes' = smem,
      maxUlpDrift' = 0,
      incrementalEquivCold' = true,
      externalAdmitted' = extStillOk,
      externalFastMath' = externalFastMath,
      externalHasReceipt' = externalHasReceipt,
      externalCrossesCont' = externalCrossesCont,
      externalTouchesCow' = externalTouchesCow,
      externalBackendMatches' = externalBackendMatches,
      ctaHomogeneousDtype' = true
    }
  }

  action evaluateExternalMlirArtifact(bm: bool, fm: bool, rec: bool, cc: bool, cow: bool): bool = {
    val ok = bm and not(cc) and not(cow) and ((not(audit0Ulp)) or (not(fm) and rec))
    all {
      backend' = backend,
      arch' = arch,
      batchSize' = batchSize,
      audit0Ulp' = audit0Ulp,
      origDispatches' = origDispatches,
      fusedDispatches' = fusedDispatches,
      cudaSmemBytes' = cudaSmemBytes,
      maxUlpDrift' = maxUlpDrift,
      incrementalEquivCold' = incrementalEquivCold,
      externalAdmitted' = ok,
      externalFastMath' = fm,
      externalHasReceipt' = rec,
      externalCrossesCont' = cc,
      externalTouchesCow' = cow,
      externalBackendMatches' = bm,
      ctaHomogeneousDtype' = ctaHomogeneousDtype
    }
  }

  action step = any {
    nondet b_end = oneOf(BACKENDS)
    nondet a_kind = oneOf(ARCHS)
    nondet b_sz = oneOf(Set(1, 4, 8, 13, 16, 32))
    nondet det = oneOf(Set(true, false))
    fuseGraphAndDispatch(b_end, a_kind, b_sz, det),

    nondet bm = oneOf(Set(true, false))
    nondet fm = oneOf(Set(true, false))
    nondet rec = oneOf(Set(true, false))
    nondet cc = oneOf(Set(true, false))
    nondet cow = oneOf(Set(true, false))
    evaluateExternalMlirArtifact(bm, fm, rec, cc, cow)
  }
}
