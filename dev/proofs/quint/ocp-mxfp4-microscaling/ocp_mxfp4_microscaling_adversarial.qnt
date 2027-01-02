// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutation Suite for Quint Spec #39 (ADR-0031):
// 1 positive control + 6 negative-control mutants (one per invariant).

module ocp_mxfp4_microscaling_adversarial {
  import ocp_mxfp4_microscaling.* from "./ocp_mxfp4_microscaling"

  run positiveControlTest = {
    init
      .then(validateAlignedMatrix(4))
      .then(decodeE8M0Block(0))
      .then(decodeE8M0Block(255))
      .then(rejectUnalignedMatrix(48))
      .then(repackSafetensorsToCanonical)
      .then(execAndReleaseBatch(4))
      .expect(invAll)
  }

  // Mutant 1: Non-32-aligned K returns non-zero bytes instead of failing closed.
  action buggyUnalignedBypass = all {
    lastCols' = 48,
    lastRowBytes' = 25,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  run mutantUnalignedBypassTest = {
    init
      .then(buggyUnalignedBypass)
      .expect(not(invBlockBytesExact))
  }

  // Mutant 2: E8M0 exponent 0xFF propagates NaN instead of failing closed to 0.0f.
  action buggyE8M0NanLeak = all {
    e8m0NanEscapes' = 1,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  run mutantE8M0NanLeakTest = {
    init
      .then(buggyE8M0NanLeak)
      .expect(not(invE8M0NanFailClosed))
  }

  // Mutant 3: HF interleaved -> GGML split-half nibble swap breaks bijection.
  action buggyNibbleSwap = all {
    repackBijectionOk' = false,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  run mutantNibbleSwapTest = {
    init
      .then(buggyNibbleSwap)
      .expect(not(invRepackBijectionPreserved))
  }

  // Mutant 4: 9th dtype MXFP4 missing from CUDA 6-tuple registry (stuck at 58 kernels).
  action buggyMissingCudaMxfp4 = all {
    cudaKernels' = 58,
    activeDtypes' = activeDtypes,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  run mutantMissingCudaMxfp4Test = {
    init
      .then(buggyMissingCudaMxfp4)
      .expect(not(invNineDtypeTotalDispatch))
  }

  // Mutant 5: Safetensors (*.blocks+*.scales) drifts from GGUF (39) across backends.
  action buggyParityDrift = all {
    crossBackendParityOk' = false,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    liveSlabs' = liveSlabs,
  }

  run mutantParityDriftTest = {
    init
      .then(buggyParityDrift)
      .expect(not(invCrossBackendBitParity))
  }

  // Mutant 6: Slab arena leaks blocks after MXFP4 batch teardown.
  action buggySlabLeak = all {
    liveSlabs' = 2,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
  }

  run mutantSlabLeakTest = {
    init
      .then(buggySlabLeak)
      .expect(not(invZeroSlabLeak))
  }
}
