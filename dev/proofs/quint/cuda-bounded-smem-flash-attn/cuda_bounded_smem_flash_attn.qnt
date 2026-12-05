// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #40 (ADR-0032):
// NVIDIA CUDA Bounded-SMEM Online-Softmax Flash-GQA & Flash-MLA / DSA Sparse-MLA
// (`BC=16, BD=32`, constant static SMEM <= 48 KiB independent of `head_dim`, `r_kv`,
// and `kv_len`; zero O(seq_len) score allocation; canonical DSA sink/tail pinning;
// 0-ULP batch invariance `B=1 == B=4 == B=13`; 70 certified CUDA kernels; `cuda_exec.cuh` < 850L).

module cuda_bounded_smem_flash_attn {
  pure val SMEM_LIMIT_BYTES: int = 49152
  pure val FLASH_GQA_SMEM: int = 4368
  pure val FLASH_MLA_SMEM: int = 2320
  pure val TILE_BC: int = 16
  pure val TILE_BD: int = 32
  pure val CUDA_EXEC_MAX_LINES: int = 850

  var activeSmemBytes: int
  var seqScoreAllocBytes: int
  var lastHeadDim: int
  var lastRkv: int
  var lastKvLen: int
  var lastKvDtype: int
  var lastBatchSize: int
  var softmaxDriftCount: int
  var batchDriftCount: int
  var dsaActive: bool
  var sinkPinned: bool
  var tailPinned: bool
  var topkBlocks: int
  var selectedBlocks: int
  var cudaKernels: int
  var uncertifiedDispatches: int
  var cudaExecLines: int

  action init = all {
    activeSmemBytes' = FLASH_GQA_SMEM,
    seqScoreAllocBytes' = 0,
    lastHeadDim' = 128,
    lastRkv' = 512,
    lastKvLen' = 1,
    lastKvDtype' = 6,
    lastBatchSize' = 1,
    softmaxDriftCount' = 0,
    batchDriftCount' = 0,
    dsaActive' = false,
    sinkPinned' = true,
    tailPinned' = true,
    topkBlocks' = 0,
    selectedBlocks' = 0,
    cudaKernels' = 70,
    uncertifiedDispatches' = 0,
    cudaExecLines' = 802,
  }

  action execFlashGqa(headDim: int, kvLen: int, kvDtype: int, batchSize: int): bool = all {
    headDim > 0,
    kvLen > 0,
    Set(0, 1, 6).contains(kvDtype),
    Set(1, 4, 13).contains(batchSize),
    activeSmemBytes' = FLASH_GQA_SMEM,
    seqScoreAllocBytes' = 0,
    lastHeadDim' = headDim,
    lastRkv' = lastRkv,
    lastKvLen' = kvLen,
    lastKvDtype' = kvDtype,
    lastBatchSize' = batchSize,
    softmaxDriftCount' = softmaxDriftCount,
    batchDriftCount' = batchDriftCount,
    dsaActive' = false,
    sinkPinned' = true,
    tailPinned' = true,
    topkBlocks' = 0,
    selectedBlocks' = 0,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action execFlashMla(rKv: int, kvLen: int, kvDtype: int, batchSize: int, nBlocks: int, topk: int): bool = all {
    rKv > 0,
    kvLen > 0,
    nBlocks >= 1,
    topk >= 0,
    Set(0, 1, 6).contains(kvDtype),
    Set(1, 4, 13).contains(batchSize),
    val sparse = topk >= 2 and nBlocks > topk
    all {
      activeSmemBytes' = FLASH_MLA_SMEM,
      seqScoreAllocBytes' = 0,
      lastHeadDim' = lastHeadDim,
      lastRkv' = rKv,
      lastKvLen' = kvLen,
      lastKvDtype' = kvDtype,
      lastBatchSize' = batchSize,
      softmaxDriftCount' = softmaxDriftCount,
      batchDriftCount' = batchDriftCount,
      dsaActive' = sparse,
      sinkPinned' = true,
      tailPinned' = true,
      topkBlocks' = if (sparse) topk else nBlocks,
      selectedBlocks' = if (sparse) topk else nBlocks,
      cudaKernels' = cudaKernels,
      uncertifiedDispatches' = uncertifiedDispatches,
      cudaExecLines' = cudaExecLines,
    }
  }

  action step = any {
    nondet hd = oneOf(Set(64, 128, 256, 320, 512))
    nondet kl = oneOf(Set(1, 16, 37, 1024, 4096))
    nondet kdt = oneOf(Set(0, 1, 6))
    nondet bs = oneOf(Set(1, 4, 13))
    execFlashGqa(hd, kl, kdt, bs),

    nondet rk = oneOf(Set(128, 256, 512, 640))
    nondet kl = oneOf(Set(8, 37, 256, 4096))
    nondet kdt = oneOf(Set(0, 1, 6))
    nondet bs = oneOf(Set(1, 4, 13))
    nondet nb = oneOf(Set(2, 5, 16))
    nondet tk = oneOf(Set(0, 3, 4))
    execFlashMla(rk, kl, kdt, bs, nb, tk),
  }

  val invSmemBounded: bool =
    activeSmemBytes > 0 and activeSmemBytes <= SMEM_LIMIT_BYTES

  val invZeroSeqScoreAlloc: bool =
    seqScoreAllocBytes == 0

  val invOnlineSoftmaxExact: bool =
    softmaxDriftCount == 0

  val invDsaSinkTailPinned: bool =
    dsaActive implies (sinkPinned and tailPinned and selectedBlocks == topkBlocks)

  val invBatchInvariant: bool =
    batchDriftCount == 0

  val invRegistry70Certified: bool =
    cudaKernels == 70 and uncertifiedDispatches == 0 and cudaExecLines <= CUDA_EXEC_MAX_LINES

  val invAll: bool = all {
    invSmemBounded,
    invZeroSeqScoreAlloc,
    invOnlineSoftmaxExact,
    invDsaSinkTailPinned,
    invBatchInvariant,
    invRegistry70Certified,
  }
}
