;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SmpSpecCoexecAndCudaLoopedSelectiveDescriptor)

(.def SmpSpecCoexecAndCudaLoopedSelectiveDescriptor
  model-id: 'smp-spec-coexec-and-cuda-looped-selective
  spec-file: "dev/proofs/quint/smp-spec-coexec-and-cuda-looped-selective/smp_spec_coexec_and_cuda_looped_selective.qnt"
  adversarial-file: "dev/proofs/quint/smp-spec-coexec-and-cuda-looped-selective/smp_spec_coexec_and_cuda_looped_selective_adversarial.qnt"
  invariants: '(invPreGpuUnsatZeroRows
                invBatchBudgetBounded
                invZeroLeakWhenIdle
                invCowKeepBlksCoversAccepted
                invSelectiveLogitsExactCompaction
                invArgmaxFailClosedAndGraphSafe
                invNewestFirstHistoryOrdered))
