// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #44 (ADR-0036):
// Declarative Scheme Graph-IR Frontier Fusion, Layer-4 Offline MLIR C-ABI Gate,
// and Cross-Backend 9-Dtype Bounded-SMEM CUDA Fusion Parity.

module declarative_fusion_cuda_parity_adversarial {
  import declarative_fusion_cuda_parity.* from "./declarative_fusion_cuda_parity"

  // Mutant 1: Happy-path cross-backend Metal/CUDA fusion + valid offline MLIR C-ABI plugin.
  run happyPathDeclarativeFusionAndCudaTest =
    init
      .then(fuseGraphAndDispatch("cuda-sm90", "hybrid-ssm-moe", 13, true))
      .expect(invAll and fusedDispatches == 7 and origDispatches == 12 and cudaSmemBytes == 5120)
      .then(fuseGraphAndDispatch("apple-metal", "gqa-dense", 32, true))
      .expect(invAll and fusedDispatches == 8 and origDispatches == 10)
      .then(evaluateExternalMlirArtifact(true, false, true, false, false))
      .expect(invAll and externalAdmitted == true)
      .then(evaluateExternalMlirArtifact(true, true, true, false, false))
      .expect(invAll and externalAdmitted == false)

  // Mutant 2: Fast-math MLIR plugin bypasses Audit0ULP gate -> invOfflineMlirAdmissionSound violated.
  run fastMathMlirBypassCaughtTest =
    init
      .then(all {
        backend' = "cuda-sm90", arch' = "gqa-dense", batchSize' = 8, audit0Ulp' = true,
        origDispatches' = 10, fusedDispatches' = 6, cudaSmemBytes' = 5120, maxUlpDrift' = 0,
        incrementalEquivCold' = true,
        externalAdmitted' = true, externalFastMath' = true, externalHasReceipt' = true,
        externalCrossesCont' = false, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = true
      })
      .expect(not(invOfflineMlirAdmissionSound) and not(invAll))

  // Mutant 3: MLIR plugin crossing continuation or COW refcount boundary -> caught.
  run continuationOrCowViolationCaughtTest =
    init
      .then(all {
        backend' = "cuda-sm90", arch' = "mla-moe", batchSize' = 8, audit0Ulp' = true,
        origDispatches' = 10, fusedDispatches' = 6, cudaSmemBytes' = 5120, maxUlpDrift' = 0,
        incrementalEquivCold' = true,
        externalAdmitted' = true, externalFastMath' = false, externalHasReceipt' = true,
        externalCrossesCont' = true, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = true
      })
      .expect(not(invOfflineMlirAdmissionSound) and not(invAll))

  // Mutant 4: CUDA fused kernel exceeding 48 KiB SMEM ceiling -> invCudaBoundedSmem violated.
  run cudaSmemOverflowCaughtTest =
    init
      .then(all {
        backend' = "cuda-sm90", arch' = "hybrid-ssm-moe", batchSize' = 13, audit0Ulp' = true,
        origDispatches' = 12, fusedDispatches' = 7, cudaSmemBytes' = 65536, maxUlpDrift' = 0,
        incrementalEquivCold' = true,
        externalAdmitted' = false, externalFastMath' = false, externalHasReceipt' = true,
        externalCrossesCont' = false, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = true
      })
      .expect(not(invCudaBoundedSmem) and not(invAll))

  // Mutant 5: Cross-batch 1-ULP drift under Audit0ULP -> invZeroUlpExact violated.
  run cudaUlpDriftCaughtTest =
    init
      .then(all {
        backend' = "cuda-sm90", arch' = "gqa-dense", batchSize' = 13, audit0Ulp' = true,
        origDispatches' = 10, fusedDispatches' = 6, cudaSmemBytes' = 5120, maxUlpDrift' = 1,
        incrementalEquivCold' = true,
        externalAdmitted' = false, externalFastMath' = false, externalHasReceipt' = true,
        externalCrossesCont' = false, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = true
      })
      .expect(not(invZeroUlpExact) and not(invAll))

  // Mutant 6: Incremental repair divergence after fusion rewrite -> invIncrementalRepairEquivCold violated.
  run incrementalRepairDivergenceCaughtTest =
    init
      .then(all {
        backend' = "apple-metal", arch' = "gqa-dense", batchSize' = 8, audit0Ulp' = true,
        origDispatches' = 10, fusedDispatches' = 6, cudaSmemBytes' = 0, maxUlpDrift' = 0,
        incrementalEquivCold' = false,
        externalAdmitted' = false, externalFastMath' = false, externalHasReceipt' = true,
        externalCrossesCont' = false, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = true
      })
      .expect(not(invIncrementalRepairEquivCold) and not(invAll))

  // Mutant 7: Heterogeneous dtype warp divergence inside a single CUDA CTA -> caught.
  run ctaWarpDivergenceCaughtTest =
    init
      .then(all {
        backend' = "cuda-sm90", arch' = "hybrid-ssm-moe", batchSize' = 13, audit0Ulp' = true,
        origDispatches' = 12, fusedDispatches' = 7, cudaSmemBytes' = 3072, maxUlpDrift' = 0,
        incrementalEquivCold' = true,
        externalAdmitted' = false, externalFastMath' = false, externalHasReceipt' = true,
        externalCrossesCont' = false, externalTouchesCow' = false, externalBackendMatches' = true,
        ctaHomogeneousDtype' = false
      })
      .expect(not(invCudaCtaZeroWarpDivergence) and not(invAll))
}
