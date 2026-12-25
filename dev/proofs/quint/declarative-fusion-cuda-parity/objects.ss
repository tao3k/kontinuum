;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export DeclarativeFusionCudaParityDescriptor)

(.def DeclarativeFusionCudaParityDescriptor
  model-id: 'declarative-fusion-cuda-parity
  spec-file: "dev/proofs/quint/declarative-fusion-cuda-parity/declarative_fusion_cuda_parity.qnt"
  adversarial-file: "dev/proofs/quint/declarative-fusion-cuda-parity/declarative_fusion_cuda_parity_adversarial.qnt"
  invariants: '(invZeroUlpExact
                invDeclarativeFusionStrictReduction
                invIncrementalRepairEquivCold
                invOfflineMlirAdmissionSound
                invCudaBoundedSmem
                invCudaCtaZeroWarpDivergence))
