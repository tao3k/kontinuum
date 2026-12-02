;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export Ptq1RooflineStressRegimeDescriptor)

(.def Ptq1RooflineStressRegimeDescriptor
  model-id: 'ptq1-roofline-stress-regime
  spec-file: "dev/proofs/quint/ptq1-roofline-stress-regime/ptq1_roofline_stress_regime.qnt"
  adversarial-file: "dev/proofs/quint/ptq1-roofline-stress-regime/ptq1_roofline_stress_regime_adversarial.qnt"
  invariants: '(invZeroLutAndUniformWork
                invSingleReadAndSramRoofline
                invAuditNonDowngrade
                invFastPrefillDominance
                invDeltaNetThreadgroupAndZeroSpill
                invConcurrentStressMemoryCeiling))
