;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SafetensorsMlaCudaExecDescriptor)

(.def SafetensorsMlaCudaExecDescriptor
  model-id: 'safetensors-mla-cuda-exec
  spec-file: "dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec.qnt"
  adversarial-file: "dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec_adversarial.qnt"
  invariants: '(invFifoEpochConservation
                invBoundedDualSlots
                invNoPlanUseAfterDestroy
                invSlotLogitsIsolated
                invSafetensorsGgufWeightParity
                invOrthogonalAxisSound))
