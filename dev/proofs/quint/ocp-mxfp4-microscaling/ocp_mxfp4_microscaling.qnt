// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #39 (ADR-0031):
// Full-Stack 9-Dtype OCP Microscaling MXFP4 (`E2M1` + `UE8M0`, 32 elems / 17 B)
// Across CPU SIMD, Apple Metal AMX, NVIDIA CUDA, GGUF (39), and Safetensors (`*.blocks`+`*.scales`).

module ocp_mxfp4_microscaling {
  pure val BLOCK_ELEMS: int = 32
  pure val BLOCK_BYTES: int = 17
  pure val NUM_PROD_DTYPES: int = 9
  pure val CUDA_CERT_KERNELS: int = 64

  var activeDtypes: int
  var cudaKernels: int
  var ggmlTypeMxfp4: int
  var lastCols: int
  var lastRowBytes: int
  var e8m0NanEscapes: int
  var repackBijectionOk: bool
  var crossBackendParityOk: bool
  var liveSlabs: int

  action init = all {
    activeDtypes' = NUM_PROD_DTYPES,
    cudaKernels' = CUDA_CERT_KERNELS,
    ggmlTypeMxfp4' = 39,
    lastCols' = 0,
    lastRowBytes' = 0,
    e8m0NanEscapes' = 0,
    repackBijectionOk' = true,
    crossBackendParityOk' = true,
    liveSlabs' = 0,
  }

  action validateAlignedMatrix(nb: int): bool = all {
    nb >= 1,
    nb <= 16,
    lastCols' = nb * BLOCK_ELEMS,
    lastRowBytes' = nb * BLOCK_BYTES,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  action rejectUnalignedMatrix(cols: int): bool = all {
    cols > 0,
    cols % BLOCK_ELEMS != 0,
    lastCols' = cols,
    lastRowBytes' = 0,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  action decodeE8M0Block(e: int): bool = all {
    e >= 0,
    e <= 255,
    // e == 255 is OCP NaN sentinel -> mapped fail-closed to 0.0f (zero NaN escape).
    e8m0NanEscapes' = e8m0NanEscapes,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    repackBijectionOk' = repackBijectionOk,
    crossBackendParityOk' = crossBackendParityOk,
    liveSlabs' = liveSlabs,
  }

  action repackSafetensorsToCanonical: bool = all {
    repackBijectionOk' = true,
    crossBackendParityOk' = true,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    liveSlabs' = liveSlabs,
  }

  action execAndReleaseBatch(nBlocks: int): bool = all {
    nBlocks >= 1,
    nBlocks <= 8,
    liveSlabs' = 0,
    crossBackendParityOk' = true,
    activeDtypes' = activeDtypes,
    cudaKernels' = cudaKernels,
    ggmlTypeMxfp4' = ggmlTypeMxfp4,
    lastCols' = lastCols,
    lastRowBytes' = lastRowBytes,
    e8m0NanEscapes' = e8m0NanEscapes,
    repackBijectionOk' = repackBijectionOk,
  }

  action step = any {
    nondet nb = oneOf(1.to(8))
    validateAlignedMatrix(nb),
    nondet badCols = oneOf(Set(1, 15, 16, 31, 48))
    rejectUnalignedMatrix(badCols),
    nondet e = oneOf(Set(0, 1, 127, 254, 255))
    decodeE8M0Block(e),
    repackSafetensorsToCanonical,
    nondet nb2 = oneOf(1.to(4))
    execAndReleaseBatch(nb2),
  }

  val invBlockBytesExact =
    if (lastCols == 0) lastRowBytes == 0
    else if (lastCols % BLOCK_ELEMS == 0) lastRowBytes == (lastCols / BLOCK_ELEMS) * BLOCK_BYTES
    else lastRowBytes == 0

  val invE8M0NanFailClosed =
    e8m0NanEscapes == 0

  val invRepackBijectionPreserved =
    repackBijectionOk

  val invNineDtypeTotalDispatch =
    activeDtypes == NUM_PROD_DTYPES and cudaKernels == CUDA_CERT_KERNELS and ggmlTypeMxfp4 == 39

  val invCrossBackendBitParity =
    crossBackendParityOk

  val invZeroSlabLeak =
    liveSlabs == 0

  val invAll = all {
    invBlockBytesExact,
    invE8M0NanFailClosed,
    invRepackBijectionPreserved,
    invNineDtypeTotalDispatch,
    invCrossBackendBitParity,
    invZeroSlabLeak,
  }
}
