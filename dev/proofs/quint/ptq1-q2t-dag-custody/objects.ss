;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export Ptq1Q2tDagCustodyDescriptor)

(.def Ptq1Q2tDagCustodyDescriptor
  model-id: 'ptq1-q2t-dag-custody
  spec-file: "dev/proofs/quint/ptq1-q2t-dag-custody/ptq1_q2t_dag_custody.qnt"
  adversarial-file: "dev/proofs/quint/ptq1-q2t-dag-custody/ptq1_q2t_dag_custody_adversarial.qnt"
  invariants: '(invAuditCustodyNonDowngrade
                invZeroDuplicateBudget
                invMemoryBudgetAdmitted
                invAmxPaddedZeroOob
                invCowSlabsBounded
                invDagGenerationPositive))
