;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CudaBoundedSmemFlashAttnDescriptor)

(.def CudaBoundedSmemFlashAttnDescriptor
  model-id: 'cuda-bounded-smem-flash-attn
  spec-file: "dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn.qnt"
  adversarial-file: "dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn_adversarial.qnt"
  invariants: '(invSmemBounded
                invZeroSeqScoreAlloc
                invOnlineSoftmaxExact
                invDsaSinkTailPinned
                invBatchInvariant
                invRegistry70Certified))
