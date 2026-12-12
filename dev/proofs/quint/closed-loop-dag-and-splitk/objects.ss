;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ClosedLoopDagAndSplitkDescriptor)

(.def ClosedLoopDagAndSplitkDescriptor
  model-id: 'closed-loop-dag-and-splitk
  spec-file: "dev/proofs/quint/closed-loop-dag-and-splitk/closed_loop_dag_and_splitk.qnt"
  adversarial-file: "dev/proofs/quint/closed-loop-dag-and-splitk/closed_loop_dag_and_splitk_adversarial.qnt"
  invariants: '(invNoSingleWaveFlap
                invAuditForbidsFastB1
                invSplitKExactCover
                invFanoutBitsetDisjoint
                invUnsatFailClosed
                invTier3CustodyDisjoint
                invTier3BoundedAndZeroLeak))
