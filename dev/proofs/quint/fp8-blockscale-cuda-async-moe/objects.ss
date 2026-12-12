;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export Fp8BlockscaleCudaAsyncMoeDescriptor)

(.def Fp8BlockscaleCudaAsyncMoeDescriptor
  model-id: 'fp8-blockscale-cuda-async-moe
  spec-file: "dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe.qnt"
  adversarial-file: "dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe_adversarial.qnt"
  invariants: '(invBlockDimsPositive
                invScaleBoundsSound
                invCsrBucketConservation
                invStreamEventBalance
                invEventBeforeRetire
                invCanonicalRankOrder))
