;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export FanoutBatchSamplerAndCudaPtq1Descriptor)

(.def FanoutBatchSamplerAndCudaPtq1Descriptor
  model-id: 'fanout-batch-sampler-and-cuda-ptq1
  spec-file: "dev/proofs/quint/fanout-batch-sampler-and-cuda-ptq1/fanout_batch_sampler_and_cuda_ptq1.qnt"
  adversarial-file: "dev/proofs/quint/fanout-batch-sampler-and-cuda-ptq1/fanout_batch_sampler_and_cuda_ptq1_adversarial.qnt"
  invariants: '(invNoBannedTokenSampled
                invUnsatFailClosed
                invFanoutScratchDisjoint
                invPtq1AlignedAndInvariant
                invLoopedPassesBounded
                invLoopedSlotsDisjoint
                invLoopedDowngradeClean))
