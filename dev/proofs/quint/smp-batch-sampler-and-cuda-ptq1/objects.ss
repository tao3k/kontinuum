;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SmpBatchSamplerAndCudaPtq1Descriptor)

(.def SmpBatchSamplerAndCudaPtq1Descriptor
  model-id: 'smp-batch-sampler-and-cuda-ptq1
  spec-file: "dev/proofs/quint/smp-batch-sampler-and-cuda-ptq1/smp_batch_sampler_and_cuda_ptq1.qnt"
  adversarial-file: "dev/proofs/quint/smp-batch-sampler-and-cuda-ptq1/smp_batch_sampler_and_cuda_ptq1_adversarial.qnt"
  invariants: '(invNoBannedTokenSampled
                invUnsatFailClosed
                invSmpScratchDisjoint
                invPtq1AlignedAndInvariant
                invLoopedPassesBounded
                invLoopedSlotsDisjoint
                invLoopedDowngradeClean))
