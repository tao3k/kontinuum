;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export Ptq1FastKernelQwen38Descriptor)

(.def Ptq1FastKernelQwen38Descriptor
  model-id: 'ptq1-fast-kernel-qwen38
  spec-file: "dev/proofs/quint/ptq1-fast-kernel-qwen38/ptq1_fast_kernel_qwen38.qnt"
  adversarial-file: "dev/proofs/quint/ptq1-fast-kernel-qwen38/ptq1_fast_kernel_qwen38_adversarial.qnt"
  invariants: '(invSsmAbUnrotatedPrimal
                invGdnGroupedBeforeSsmOutFwht
                invCkpt200LoraBAligned
                invPtq1FastKernelZeroSramAndAligned
                invMacos32GbMemorySafe
                invRuntimeSwitchExactT1))
