// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #41 (ADR-0033):
// Zero-Inflation Per-Tensor Heterogeneous Mixed-Precision Frontier Safetensors.

module mixed_precision_frontier_safetensors_adversarial {
  import mixed_precision_frontier_safetensors.* from "./mixed_precision_frontier_safetensors"

  // Mutant 1: Happy-path 3-precision frontier lifecycle (BF16 + 2D-FP8 + MXFP4 + F16).
  run happyPathThreePrecisionFrontierTest =
    init
      .then(loadValidFrontier(48, 64))
      .expect(invAll)
      .then(executeMixedStep)
      .expect(invAll)
      .then(unloadClean)
      .expect(invAll)

  // Mutant 2: Fail-closed rejection when FP8_E4M3 tensor lacks weight_scale_inv.
  run missingFp8ScaleFailClosedTest =
    init
      .then(loadInvalidFailClosed("fp8_e4m3", false))
      .expect(phase == "REJECTED" and invAll)
      .then(unloadClean)
      .expect(invAll)

  // Mutant 3: Fail-closed rejection when MXFP4 .blocks lacks paired .scales.
  run missingMxfp4ScalesFailClosedTest =
    init
      .then(loadInvalidFailClosed("mxfp4_pair", false))
      .expect(phase == "REJECTED" and invAll)
      .then(unloadClean)
      .expect(invAll)

  // Mutant 4: Adversarial injection of F32 inflation violates invZeroInflationStrict.
  run f32InflationMutantCaughtTest =
    init
      .then(all {
        phase' = "LOADED",
        slots' = [
          {
            rawKind: "bf16",
            hasScaleCompanion: false,
            isMoeStacked: false,
            rowsPerExpert: 64,
            nominalBr: 64,
            refinedBr: 64,
            nativeDtype: "F32",
            nativeBytes: 4096,
            f32Bytes: 4096
          }
        ],
        liveArenaBlocks' = 2,
        dispatchViolations' = 0,
        f32InflationOccurred' = true
      })
      .expect(not(invZeroInflationStrict) and not(invAll))

  // Mutant 5: Adversarial injection of unrefined cross-expert MoE FP8 row block
  // (rowsPerExpert=48, refinedBr=64 -> 48 % 64 != 0) violates invNoCrossExpertScaleAliasing.
  run crossExpertAliasingMutantCaughtTest =
    init
      .then(all {
        phase' = "LOADED",
        slots' = [
          {
            rawKind: "fp8_e4m3",
            hasScaleCompanion: true,
            isMoeStacked: true,
            rowsPerExpert: 48,
            nominalBr: 64,
            refinedBr: 64,
            nativeDtype: "FP8_E4M3",
            nativeBytes: 4160,
            f32Bytes: 16384
          }
        ],
        liveArenaBlocks' = 2,
        dispatchViolations' = 0,
        f32InflationOccurred' = false
      })
      .expect(not(invNoCrossExpertScaleAliasing) and not(invAll))

  // Mutant 6: Adversarial injection of FP8 without scale companion violates invFp8ScaleFailClosed.
  run unscaledFp8MutantCaughtTest =
    init
      .then(all {
        phase' = "LOADED",
        slots' = [
          {
            rawKind: "fp8_e4m3",
            hasScaleCompanion: false,
            isMoeStacked: false,
            rowsPerExpert: 64,
            nominalBr: 64,
            refinedBr: 64,
            nativeDtype: "FP8_E4M3",
            nativeBytes: 4096,
            f32Bytes: 16384
          }
        ],
        liveArenaBlocks' = 2,
        dispatchViolations' = 0,
        f32InflationOccurred' = false
      })
      .expect(not(invFp8ScaleFailClosed) and not(invAll))

  // Mutant 7: Adversarial arena block leak after unload violates invZeroLeakOnUnload.
  run unloadArenaLeakMutantCaughtTest =
    init
      .then(loadValidFrontier(64, 128))
      .expect(invAll)
      .then(all {
        phase' = "UNLOADED",
        slots' = [],
        liveArenaBlocks' = 1,
        dispatchViolations' = 0,
        f32InflationOccurred' = false
      })
      .expect(not(invZeroLeakOnUnload) and not(invAll))
}
