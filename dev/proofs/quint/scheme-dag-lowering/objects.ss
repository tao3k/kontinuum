;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SchemeDagLoweringDescriptor)

(.def SchemeDagLoweringDescriptor
  model-id: 'scheme-dag-lowering
  spec-file: "dev/proofs/quint/scheme-dag-lowering/scheme_dag_lowering.qnt"
  adversarial-file: "dev/proofs/quint/scheme-dag-lowering/scheme_dag_lowering_adversarial.qnt"
  invariants: '(invDagCustodyNonDowngrade
                invHotLoopZeroEnvScans
                invDagRefcountConserved
                invNoDagUseAfterDestroy
                invFailClosedInvalidThreshold
                invIncrementalRepairEqualsCold
                invCrossBackendDagApplied))
