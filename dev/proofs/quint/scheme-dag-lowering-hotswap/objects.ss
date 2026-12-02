;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SchemeDagLoweringHotswapDescriptor)

(.def SchemeDagLoweringHotswapDescriptor
  model-id: 'scheme-dag-lowering-hotswap
  spec-file: "dev/proofs/quint/scheme-dag-lowering-hotswap/scheme_dag_lowering_hotswap.qnt"
  adversarial-file: "dev/proofs/quint/scheme-dag-lowering-hotswap/scheme_dag_lowering_hotswap_adversarial.qnt"
  invariants: '(invAuditNonDowngrade
                invZeroHotpathEnv
                invActivePlanPositiveRef
                invNoPlanUseAfterFree
                invSmpOverlapBounded
                invAll))
