// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Negative-Control Mutant Suite for Quint Spec #40 (ADR-0032):
// 1 positive control + 6 negative-control mutants (each caught by its target invariant).

module cuda_bounded_smem_flash_attn_adversarial {
  import cuda_bounded_smem_flash_attn.* from "./cuda_bounded_smem_flash_attn"

  action mutateSmemOverflow: bool = all {
    activeSmemBytes' = 65536,
    seqScoreAllocBytes' = seqScoreAllocBytes,
    lastHeadDim' = 512,
    lastRkv' = lastRkv,
    lastKvLen' = lastKvLen,
    lastKvDtype' = lastKvDtype,
    lastBatchSize' = lastBatchSize,
    softmaxDriftCount' = softmaxDriftCount,
    batchDriftCount' = batchDriftCount,
    dsaActive' = dsaActive,
    sinkPinned' = sinkPinned,
    tailPinned' = tailPinned,
    topkBlocks' = topkBlocks,
    selectedBlocks' = selectedBlocks,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action mutateSeqScoreAlloc: bool = all {
    activeSmemBytes' = activeSmemBytes,
    seqScoreAllocBytes' = 16384,
    lastHeadDim' = lastHeadDim,
    lastRkv' = lastRkv,
    lastKvLen' = 4096,
    lastKvDtype' = lastKvDtype,
    lastBatchSize' = lastBatchSize,
    softmaxDriftCount' = softmaxDriftCount,
    batchDriftCount' = batchDriftCount,
    dsaActive' = dsaActive,
    sinkPinned' = sinkPinned,
    tailPinned' = tailPinned,
    topkBlocks' = topkBlocks,
    selectedBlocks' = selectedBlocks,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action mutateSoftmaxAlphaDrop: bool = all {
    activeSmemBytes' = activeSmemBytes,
    seqScoreAllocBytes' = seqScoreAllocBytes,
    lastHeadDim' = lastHeadDim,
    lastRkv' = lastRkv,
    lastKvLen' = lastKvLen,
    lastKvDtype' = lastKvDtype,
    lastBatchSize' = lastBatchSize,
    softmaxDriftCount' = 1,
    batchDriftCount' = batchDriftCount,
    dsaActive' = dsaActive,
    sinkPinned' = sinkPinned,
    tailPinned' = tailPinned,
    topkBlocks' = topkBlocks,
    selectedBlocks' = selectedBlocks,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action mutateDsaDropSink: bool = all {
    activeSmemBytes' = FLASH_MLA_SMEM,
    seqScoreAllocBytes' = 0,
    lastHeadDim' = lastHeadDim,
    lastRkv' = 640,
    lastKvLen' = 37,
    lastKvDtype' = 6,
    lastBatchSize' = 4,
    softmaxDriftCount' = 0,
    batchDriftCount' = 0,
    dsaActive' = true,
    sinkPinned' = false,
    tailPinned' = true,
    topkBlocks' = 3,
    selectedBlocks' = 3,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action mutateBatchDrift: bool = all {
    activeSmemBytes' = activeSmemBytes,
    seqScoreAllocBytes' = seqScoreAllocBytes,
    lastHeadDim' = lastHeadDim,
    lastRkv' = lastRkv,
    lastKvLen' = lastKvLen,
    lastKvDtype' = lastKvDtype,
    lastBatchSize' = 13,
    softmaxDriftCount' = softmaxDriftCount,
    batchDriftCount' = 1,
    dsaActive' = dsaActive,
    sinkPinned' = sinkPinned,
    tailPinned' = tailPinned,
    topkBlocks' = topkBlocks,
    selectedBlocks' = selectedBlocks,
    cudaKernels' = cudaKernels,
    uncertifiedDispatches' = uncertifiedDispatches,
    cudaExecLines' = cudaExecLines,
  }

  action mutateUncertifiedDispatch: bool = all {
    activeSmemBytes' = activeSmemBytes,
    seqScoreAllocBytes' = seqScoreAllocBytes,
    lastHeadDim' = lastHeadDim,
    lastRkv' = lastRkv,
    lastKvLen' = lastKvLen,
    lastKvDtype' = lastKvDtype,
    lastBatchSize' = lastBatchSize,
    softmaxDriftCount' = softmaxDriftCount,
    batchDriftCount' = batchDriftCount,
    dsaActive' = dsaActive,
    sinkPinned' = sinkPinned,
    tailPinned' = tailPinned,
    topkBlocks' = topkBlocks,
    selectedBlocks' = selectedBlocks,
    cudaKernels' = 64,
    uncertifiedDispatches' = 1,
    cudaExecLines' = 994,
  }

  run positiveControlTest = {
    init
    .then(execFlashGqa(320, 37, 6, 13))
    .expect(invAll)
    .then(execFlashMla(640, 37, 1, 4, 5, 3))
    .expect(invAll)
  }

  run mutantSmemOverflowTest = {
    init
    .then(mutateSmemOverflow)
    .expect(not(invSmemBounded))
  }

  run mutantSeqScoreAllocTest = {
    init
    .then(mutateSeqScoreAlloc)
    .expect(not(invZeroSeqScoreAlloc))
  }

  run mutantSoftmaxAlphaDropTest = {
    init
    .then(mutateSoftmaxAlphaDrop)
    .expect(not(invOnlineSoftmaxExact))
  }

  run mutantDsaDropSinkTest = {
    init
    .then(mutateDsaDropSink)
    .expect(not(invDsaSinkTailPinned))
  }

  run mutantBatchDriftTest = {
    init
    .then(mutateBatchDrift)
    .expect(not(invBatchInvariant))
  }

  run mutantUncertifiedDispatchTest = {
    init
    .then(mutateUncertifiedDispatch)
    .expect(not(invRegistry70Certified))
  }
}
