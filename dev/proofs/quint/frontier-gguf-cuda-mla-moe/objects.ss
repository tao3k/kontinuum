;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export FrontierGgufCudaMlaMoeDescriptor)

(.def FrontierGgufCudaMlaMoeDescriptor
  model-id: 'frontier-gguf-cuda-mla-moe
  spec-file: "dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe.qnt"
  adversarial-file: "dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe_adversarial.qnt"
  invariants: '(invSuperblockAligned
                inv3DStackedShapeSound
                invMergedKvBByteConserved
                invFixedWarp32TreeOrder
                invNoUnloadWhileInflight
                invBoundedInflightSlots))
